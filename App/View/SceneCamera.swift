import SceneKit
import UIKit
import simd

// The camera rig: first person at eye height (head bob tied to speed, subtle sway, landing dip, sprint FOV kick,
// screen shake on hits and tasing, vehicle seats) that glides into a 3rd-person chase cam behind your own
// character while you are knocked down / held / tased, and back.

struct SceneCameraRig {
    // outputs
    var position = V3.zero
    var orientation = simd_quatf(angle: 0, axis: V3(0, 1, 0))
    var fov: Float = 66
    var thirdBlend: Float = 0     // 0 = first person, 1 = chase cam
    /// Base vertical FOV (the FIELD OF VIEW setting, set by the renderer every frame); sprint / vehicle / chase-cam
    /// FOVs are relative to it. (Fear / scare FOV offsets go on top of the result.)
    var baseFov: Float = 66

    private var bobPhase: Float = 0
    private var bobAmp: Float = 0
    private var landDip: Float = 0
    private var landVel: Float = 0
    private var lastY: Float = 0
    private var airVy: Float = 0
    private var wasGrounded = true
    private var seat = V3(0, Tune.eyeHeight, 0)
    private var shake: Float = 0
    private var tpPos = V3.zero
    private var focus = V3.zero
    private var started = false
    var veh = VehCamState()           // seat / chase cam state, see View/VehSeats.swift
    var head = CharHeadCamState()     // head-bone first person on my skinned body (CharHeadCam.swift)

    mutating func addShake(_ s: Float) { shake = min(1.2, max(shake, s)) }

    static func quat(yaw: Float, pitch: Float, roll: Float = 0) -> simd_quatf {
        simd_quatf(angle: yaw, axis: V3(0, 1, 0)) * simd_quatf(angle: pitch, axis: V3(1, 0, 0)) * simd_quatf(angle: roll, axis: V3(0, 0, 1))
    }

    mutating func update(local: LocalView, snap: WorldSnapshot, mall: Mall, dt: Float, time: Float, target: CharacterNode?) {
        let dt = max(dt, 0.0001)
        let riding = local.pose == .ride && local.veh != 0
        // my mesh body follows the local prediction + starts combat moves at the press (before the eye is read)
        target?.driveLocal(local, dt: dt)
        // --- seat / eye offset (smoothed so entering a vehicle glides)
        var wantSeat = V3(0, Tune.eyeHeight, 0)
        var fovTarget: Float = baseFov
        var vehKind: VehKind? = nil
        if riding, let v = snap.veh(local.veh), let seatEye = VehSeats.eye(v, seat: local.seat, local: local) {
            // vehicles that define their own seats (patrol car: driver / passenger / back seats)
            vehKind = v.kind
            wantSeat = seatEye.offset
            fovTarget = seatEye.fov * baseFov / 78
        } else if riding {
            let vs = snap.veh(local.veh)
            vehKind = vs?.kind
            let vyaw = vs?.yaw ?? local.yaw
            if vehKind == .cart {
                let isDriver = vs?.driver == local.charId
                var idx = 0
                if let r = vs?.riders, let i = r.firstIndex(of: local.charId) { idx = i }
                let sx: Float = isDriver ? -0.3 : (idx == 0 ? -0.3 : (idx == 1 ? 0 : 0.3))
                let sz: Float = isDriver ? -0.1 : 0.95
                let off = right2(vyaw) * sx - fwd2(vyaw) * sz
                wantSeat = V3(off.x, 1.3, off.y)
                fovTarget = baseFov + 4 + 6 * saturate(abs(local.speed) / Tune.cartSpeed)
            } else {
                wantSeat = V3(0, Tune.eyeHeight + 0.18, 0)
                fovTarget = baseFov + 4 + 8 * saturate(abs(local.speed) / Tune.scooterSpeed)
            }
        } else {
            fovTarget = baseFov + 7 * saturate((local.speed - Tune.walkSpeed * 1.1) / (Tune.sprintSpeed - Tune.walkSpeed * 1.1))
        }
        if !started { seat = wantSeat; fov = fovTarget }
        seat += (wantSeat - seat) * min(1, 9 * dt)

        // --- vertical velocity + landing dip
        if !started || abs(local.pos.y - lastY) > 2 { airVy = 0 } else { airVy = (local.pos.y - lastY) / dt }
        lastY = local.pos.y
        if local.grounded && !wasGrounded && !riding {
            let impact = clampf(-airVy, 0, 14)
            if impact > 2.5 { landVel = -impact * 0.07 }
        }
        wasGrounded = local.grounded
        landVel += (-150 * landDip - 15 * landVel) * dt
        landDip += landVel * dt
        landDip = clampf(landDip, -0.3, 0.1)

        // --- head bob
        let moving = !riding && local.grounded
        let ratio = clampf(local.speed / Tune.walkSpeed, 0, 1.7)
        let ampTarget: Float = moving ? ratio : 0
        bobAmp += (ampTarget - bobAmp) * min(1, 8 * dt)
        if moving { bobPhase += local.speed * 3.1 * dt }
        var bob = V3.zero
        var roll: Float = 0
        var swayYaw: Float = 0
        var swayPitch: Float = 0
        let a = min(bobAmp, 1.5)
        bob.y = sin(bobPhase) * 0.03 * a
        bob.x = sin(bobPhase * 0.5) * 0.02 * a
        roll = sin(bobPhase * 0.5) * 0.006 * a
        // idle breathing + sway
        bob.y += sin(time * 1.4) * 0.004
        swayYaw = sin(time * 0.8) * 0.0015
        swayPitch = sin(time * 1.1 + 1) * 0.0015
        if riding {
            let k = saturate(abs(local.speed) / (vehKind == .cart ? Tune.cartSpeed : Tune.scooterSpeed))
            bob.y += sin(time * (vehKind == .cart ? 22 : 40)) * 0.004 * k
            roll += sin(time * 1.7) * 0.01 * k - (vehKind == .cart ? 0 : 0.01) * k * sin(time * 0.9)
        }

        // --- shake decay (+ tased)
        if local.shake > shake { shake = min(1.2, local.shake) }
        if local.pose == .tased { shake = max(shake, 0.45) }
        let sk = shake
        shake = max(0, shake - dt * 2.4)
        let shx = (sin(time * 61) + sin(time * 37.3 + 1.3)) * 0.5 * sk
        let shy = (sin(time * 53 + 2) + sin(time * 29.1)) * 0.5 * sk
        let shr = sin(time * 47 + 0.5) * sk

        // --- first-person pose
        let eye = local.pos + seat + V3(0, bob.y + landDip, 0) + right2Vec(local.yaw) * bob.x
        let shakeOff = V3(shx * 0.035, shy * 0.035, 0)
        var fpPos = eye + shakeOff
        var fpQ = SceneCameraRig.quat(yaw: local.yaw + swayYaw + shx * 0.012, pitch: local.pitch + swayPitch + shy * 0.012, roll: roll + shr * 0.03)
        // realistic first person: the eye rides the (stabilized) head bone of my own visible body
        if let h = head.update(target: target, local: local, riding: riding, fpPos: fpPos, fpQ: fpQ, shake: shakeOff, dt: dt) {
            fpPos = h.pos
            fpQ = h.q
        }

        // --- chase cam
        // the head camera keeps first person in the top grapple positions (CharHeadCam.handles)
        let headGround = CharHeadCam.enabled && target?.mesh != nil && CharHeadCam.handles(local.pose)
        let want: Float = (local.firstPerson || headGround) ? 0 : 1
        let rate: Float = want > thirdBlend ? 4.2 : 3.4
        thirdBlend = approach(thirdBlend, want, rate * dt)
        let pelvis = target?.pelvisPosition ?? (local.pos + V3(0, 0.95, 0))
        if thirdBlend <= 0.001 || !started {
            tpPos = fpPos
            focus = pelvis
        }
        if thirdBlend > 0.001 {
            focus += (pelvis - focus) * min(1, 12 * dt)
            let back = -fwd(local.yaw)
            let wantPos = focus + back * 2.8 * cos(0.35) + V3(0, 1.1 + 2.8 * sin(0.35), 0)
            tpPos += (wantPos - tpPos) * min(1, 7 * dt)
            // keep the camera inside the building: pull in along the line from the focus
            let level = Mall.levelOf(y: focus.y)
            var cp = tpPos
            if !mall.segmentClear(level, xz(focus), xz(cp), skipA: 0.3) {
                var lo: Float = 0, hi: Float = 1
                for _ in 0..<5 {
                    let mid = (lo + hi) * 0.5
                    let p = xz(focus) + (xz(cp) - xz(focus)) * mid
                    if mall.segmentClear(level, xz(focus), p, skipA: 0.3) { lo = mid } else { hi = mid }
                }
                let t = max(0.12, lo * 0.9)
                cp = focus + (cp - focus) * t
            }
            let fy = Mall.floorY[level]
            cp.y = clampf(cp.y, fy + 0.35, fy + 5.4)
            tpPos = cp
        }
        started = true
        let s = smooth01(thirdBlend)
        if s <= 0.0005 {
            position = fpPos
            orientation = fpQ
            fov += (fovTarget - fov) * min(1, 6 * dt)
            // vehicle chase cam (CAM toggle) replaces the seat view while riding
            if riding, let v = snap.veh(local.veh), let cc = VehSeats.chase(v, local: local, state: &veh, mall: mall, dt: dt) {
                position = cc.pos
                orientation = cc.rot
                fov += (cc.fov - fov) * min(1, 6 * dt)
            }
            return
        }
        let look = (focus + V3(0, 0.15, 0)) - tpPos
        let ll = max(0.001, simd_length(look))
        let tYaw = atan2(-look.x, -look.z)
        let tPitch = asin(clampf(look.y / ll, -1, 1))
        let tpQ = SceneCameraRig.quat(yaw: tYaw, pitch: tPitch, roll: shr * 0.015)
        let tpShaken = tpPos + V3(shx * 0.02, shy * 0.02, 0)
        position = fpPos + (tpShaken - fpPos) * s
        orientation = simd_slerp(fpQ, tpQ, s)
        fov += (lerpf(fovTarget, baseFov - 4, s) - fov) * min(1, 6 * dt)
    }

    private func right2Vec(_ yaw: Float) -> V3 { V3(cos(yaw), 0, -sin(yaw)) }
}
