import SceneKit
import simd

// Realistic first person: the camera rides the head bone of my own skinned body (CharacterNode mesh mode), with my
// body visible below the camera (head + hair submesh hidden) and the arms / weapons from the mocap clips. The eye is
// stabilized (low-passed in the body frame: the mocap head bob is kept small, never any head roll) so it reads like a
// real body without nausea. The FirstPersonArms viewmodel stays as the fallback (no mesh, -floatingarms).
// Top grapple positions (clinch, takedown, side / mount / back top, armbar) keep first person from the head bone;
// bottoms, ragdoll, held and tased stay in the chase cam.

enum CharHeadCam {
    /// Head-bone first person allowed (`-floatingarms` = floating arms + fixed eye height).
    static let enabled = !DevArgs.has("-floatingarms")
    /// How far the eye moves back (over my shoulders) in the top grapple positions.
    static let grapplePull: Float = 0.22
    /// True while my mesh body is shown in first person this frame (FirstPersonArms hide themselves).
    static var bodyActive = false
    /// My guard has a mesh body: the head camera can keep first person in the top grapple positions.
    static var handlesGround: Bool { enabled && bodyReady }
    /// Setting it also tells the first-person rule in Core/NetFirstPerson.swift that the head camera handles the top
    /// ground positions, so LocalView.firstPerson agrees with this camera.
    static var bodyReady = false { didSet { if bodyReady != oldValue { CharCam.headCameraHandlesGround = handlesGround } } }

    /// Poses the head camera keeps in first person although the snapshot owns the body (host-placed grapples).
    static func handles(_ p: Pose) -> Bool {
        switch p {
        case .clinch, .takedown, .sideTop, .mountTop, .backTop, .pinning: return true
        default: return false
        }
    }
}

/// Footstep hook for the audio: called for the step_l / step_r events of the locomotion clips of characters
/// closer than ~14 m (world position of the foot, left foot?, character id, archetype). Nil = no calls.
enum CharSteps {
    static var handler: ((V3, Bool, CharID, Archetype) -> Void)? = nil
}

/// Stabilizer state for the head camera (lives in SceneCameraRig).
struct CharHeadCamState {
    var rel = V3.zero                 // smoothed eye offset in the body frame (stand / ride)
    var world = V3.zero               // smoothed world eye (host-placed poses)
    var q = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    var have = false
    var mode = 0                      // 0 off, 1 body frame, 2 head-bone world (grapples)
    var blend: Float = 1              // 0...1 after a mode switch
    var fromPos = V3.zero
    var fromQ = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    var lastPos = V3.zero
    var lastQ = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

    /// Eye for the current frame or nil (use the fixed eye). `fpPos` / `fpQ` = the fixed first-person pose (with shake,
    /// sway); `shake` = the shake offset already in fpPos (re-applied on top of the head eye).
    mutating func update(target: CharacterNode?, local: LocalView, riding: Bool, fpPos: V3, fpQ: simd_quatf, shake: V3,
                         dt: Float) -> (pos: V3, q: simd_quatf)? {
        guard CharHeadCam.enabled, let tg = target, let ms = tg.mesh else {
            CharHeadCam.bodyReady = false
            return off(fpPos, fpQ)
        }
        CharHeadCam.bodyReady = true
        guard ms.fpBody, !ms.inRag else { return off(fpPos, fpQ) }
        let grapple = CharHeadCam.handles(local.pose)
        if riding {
            // the vehicle owns the eye: move my body so its eyes sit at the seat eye (no see-through)
            if let e = tg.fpEye() {
                let d = (fpPos - shake) - e
                if simd_length(d) < 1.5 { tg.simdPosition += d }
            }
            let r = off(fpPos, fpQ)
            CharHeadCam.bodyActive = true
            return r
        }
        guard let eye = tg.fpEye() else { return off(fpPos, fpQ) }
        let k = 1 - exp(-dt * 14)
        var pos: V3
        var q: simd_quatf
        if grapple {
            if mode != 2 { switchMode(2); world = eye; q = fpQ; self.q = headForwardQ(tg, ms) ?? fpQ }
            world += (eye - world) * (1 - exp(-dt * 10))
            if simd_length(eye - world) > 0.6 { world = eye }
            let hq = headForwardQ(tg, ms) ?? fpQ
            self.q = simd_slerp(self.q, hq, 1 - exp(-dt * 5))
            q = self.q
            // in a clinch / on top the faces are 20-30 cm apart, so the eye sat inside the partner's
            // shoulder; pull it back over my own shoulders (head hidden) and a little up: their head and shoulders read
            // in front, my sleeves frame the bottom corners
            let back = q.act(V3(0, 0, 1))
            pos = world + shake + V3(back.x, 0, back.z) * CharHeadCam.grapplePull + V3(0, 0.07, 0)
        } else {
            let base = tg.simdPosition
            let yaw = tg.eulerAngles.y
            let ry = simd_quatf(angle: yaw, axis: V3(0, 1, 0))
            let r = ry.inverse.act(eye - base)
            if mode != 1 { switchMode(1); rel = r }
            if simd_length(r - rel) > 0.5 { rel = r }
            // vertical follows quickly (crouch, get-up), the side-to-side mocap sway is damped harder
            rel.y += (r.y - rel.y) * k
            let kx = 1 - exp(-dt * 6)
            rel.x += (r.x - rel.x) * kx
            rel.z += (r.z - rel.z) * kx
            pos = base + ry.act(rel) + shake
            q = fpQ
        }
        if blend < 1 {
            blend = min(1, blend + dt / 0.3)
            let w = smooth01(blend)
            pos = fromPos + (pos - fromPos) * w
            q = simd_slerp(fromQ, q, w)
        }
        lastPos = pos; lastQ = q
        CharHeadCam.bodyActive = true
        return (pos, q)
    }

    private mutating func off(_ p: V3, _ q: simd_quatf) -> (pos: V3, q: simd_quatf)? {
        CharHeadCam.bodyActive = false
        if mode != 0 { switchMode(0) }
        if blend < 1 {
            blend = min(1, blend + 1 / 18)
            let w = smooth01(blend)
            let out = (fromPos + (p - fromPos) * w, simd_slerp(fromQ, q, w))
            lastPos = out.0; lastQ = out.1
            return out
        }
        lastPos = p; lastQ = q
        return nil
    }

    private mutating func switchMode(_ m: Int) {
        if have { fromPos = lastPos; fromQ = lastQ; blend = 0 } else { blend = 1 }
        have = true
        mode = m
    }

    /// The head's facing (yaw + pitch, no roll) from the head bone.
    private func headForwardQ(_ tg: CharacterNode, _ ms: CharMeshState) -> simd_quatf? {
        guard let h = ms.rig.bone(CharModel.B.head) else { return nil }
        let hi = ms.model.local[CharModel.B.head]
        let wq = h.simdWorldOrientation * ms.model.restWorldQ[hi].inverse
        var f = wq.act(V3(0, 0, -1))
        // look a bit more level than the head itself (the opponent is below / in front)
        f.y = clampf(f.y, -0.85, 0.5)
        let l = simd_length(f)
        if l < 1e-4 { return nil }
        f /= l
        let yaw = atan2(-f.x, -f.z)
        let pitch = asin(clampf(f.y, -1, 1))
        return SceneCameraRig.quat(yaw: yaw, pitch: pitch)
    }
}
