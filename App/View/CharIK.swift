import SceneKit
import simd

// Two-bone arm IK on the mesh body's bone nodes (world space, after the clip pose is written): the driver's hands on
// the patrol car's steering wheel (VehSeats.wheelGrip, turning with the steer input).

extension CharacterNode {
    /// Driver hands on the wheel. Needs VehSeats.wheelGrip (nil = the drive clip's own hands stay).
    func applyWheelGrip(_ s: CharSnap, _ ms: CharMeshState, steer: Float) {
        guard s.pose == .ride, s.act == .drive || s.act == .honk, s.veh != 0, let vk = vehicleKind(s.veh),
              let grip = VehSeats.wheelGrip(vk, steer: steer), let vn = vehicleNode(s.veh) else { return }
        let m = vn.simdWorldTransform
        func w(_ p: V3) -> V3 { let r = m * SIMD4<Float>(p.x, p.y, p.z, 1); return V3(r.x, r.y, r.z) }
        let B = CharModel.B.self
        if s.act != .honk { CharIK.twoBone(ms.rig.bone(B.lArm), ms.rig.bone(B.lFore), ms.rig.bone(B.lHand), target: w(grip.left)) }
        CharIK.twoBone(ms.rig.bone(B.rArm), ms.rig.bone(B.rFore), ms.rig.bone(B.rHand), target: w(grip.right))
    }

    /// The VehicleNode of a vehicle id among my siblings (scan cached by vehicleKind's id cache).
    func vehicleNode(_ id: VehID) -> SCNNode? {
        guard let p = parent else { return nil }
        for c in p.childNodes { if let v = c as? VehicleNode, v.vehId == id { return v } }
        return nil
    }
}

enum CharIK {
    /// Bends upper -> fore -> hand so the hand reaches `target` (world), keeping the current bend plane.
    static func twoBone(_ upper: SCNNode?, _ fore: SCNNode?, _ hand: SCNNode?, target: V3) {
        guard let u = upper, let f = fore, let h = hand else { return }
        let a = u.simdWorldPosition, b = f.simdWorldPosition, c = h.simdWorldPosition
        let l1 = simd_length(b - a), l2 = simd_length(c - b)
        guard l1 > 1e-3, l2 > 1e-3 else { return }
        let d = min(max(simd_length(target - a), abs(l1 - l2) + 1e-3), l1 + l2 - 1e-3)
        // elbow: current vs wanted interior angle, about the bend-plane normal
        var n = simd_cross(b - a, c - b)
        if simd_length(n) < 1e-5 { n = simd_cross(b - a, V3(0, 1, 0)) }
        if simd_length(n) < 1e-5 { return }
        n = simd_normalize(n)
        let cur = acos(clampf(simd_dot(simd_normalize(a - b), simd_normalize(c - b)), -1, 1))
        let want = acos(clampf((l1 * l1 + l2 * l2 - d * d) / (2 * l1 * l2), -1, 1))
        let qe = simd_quatf(angle: cur - want, axis: n)
        f.simdWorldOrientation = simd_normalize(qe * f.simdWorldOrientation)
        // shoulder: swing the whole chain so the hand lands on the target
        let c2 = h.simdWorldPosition
        let from = c2 - a, to = target - a
        guard simd_length(from) > 1e-4, simd_length(to) > 1e-4 else { return }
        let fn = simd_normalize(from), tn = simd_normalize(to)
        if simd_dot(fn, tn) > 0.99999 { return }
        let qs = simd_quatf(from: fn, to: tn)
        u.simdWorldOrientation = simd_normalize(qs * u.simdWorldOrientation)
    }
}
