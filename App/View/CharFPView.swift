import SceneKit
import simd

// My own arms in first person. The mocap puts the fists right in front of the face (boxing guard,
// blocks, grabs); seen from the eye they filled a third of the screen as huge pale blobs with no arm behind them. After
// the head camera is placed, this pulls each raised hand out to a natural viewmodel distance (forward, into the lower
// third of the view, a little out; two-bone IK on the real arm bones), so the forearm shows behind the fist.
// Lowered hands (walking), strikes that already reach out, grapples and the hands on the steering wheel are left
// alone.

enum CharFPView {
    /// Forward distance (m, camera space) a raised hand is kept at, the height band it is held in (below the eye: the
    /// fists sit in the lower third of the view, never cut off by its edge, never in front of the face) and the spread.
    static let minForward: Float = 0.44
    static let lowY: Float = -0.22
    static let highY: Float = -0.09
    static let spread: Float = 0.03
    static let enabled = !DevArgs.has("-nofparms")
}

extension CharacterNode {
    /// Called by the renderer after the camera moved (my first-person mesh body only).
    func fpArmView(camPos: V3, camQ: simd_quatf, local: LocalView) {
        guard CharFPView.enabled, let ms = mesh, ms.fpBody, !ms.inRag, local.pose == .stand else { return }
        let B = CharModel.B.self
        let inv = camQ.inverse
        for side in 0..<2 {
            let (ua, fa, ha) = side == 0 ? (B.lArm, B.lFore, B.lHand) : (B.rArm, B.rFore, B.rHand)
            guard let u = ms.rig.bone(ua), let f = ms.rig.bone(fa), let h = ms.rig.bone(ha) else { continue }
            let p = inv.act(h.simdWorldPosition - camPos)        // camera space: x right, y up, -z forward
            let fwdD = -p.z
            // only hands raised into the view (above the chest) and closer than the viewmodel distance
            let raised = smooth01((p.y + 0.5) / 0.22)
            let close = smooth01((CharFPView.minForward + 0.08 - fwdD) / 0.2)
            let w = raised * close
            if w < 0.01 { continue }
            var t = p
            t.z = -max(fwdD, fwdD + (CharFPView.minForward - fwdD) * w)
            t.y += (min(max(t.y, CharFPView.lowY), CharFPView.highY) - t.y) * w
            t.x += (side == 0 ? -1 : 1) * CharFPView.spread * w
            CharIK.twoBone(u, f, h, target: camPos + camQ.act(t))
        }
    }
}
