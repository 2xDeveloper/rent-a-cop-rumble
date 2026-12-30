import Foundation
import simd

// Passenger smoothing + drive-mode carry for the patrol car. Lives in Core (not App/Net) so the
// headless tests (Tests/HeadlessCar) can check it; GameSession calls it from App/Net (see VehNet.swift).

struct VehFollow {
    private var smooth = VehSmooth()
    private var vehId: VehID = 0

    /// Called every frame in follow mode with the interpolated snapshot (edit `disp` in place): my ride is smoothed /
    /// extrapolated and everyone on board moves with it.
    mutating func apply(_ disp: inout WorldSnapshot, myId: CharID, dt: Float) {
        guard myId != 0, let ci = disp.chars.firstIndex(where: { $0.id == myId }) else { reset(); return }
        let vid = disp.chars[ci].veh
        guard vid != 0, disp.chars[ci].pose == .ride, let vi = disp.vehs.firstIndex(where: { $0.id == vid }) else { reset(); return }
        if vid != vehId { smooth.reset(); vehId = vid }
        let v = disp.vehs[vi]
        let s = smooth.step(target: v.pos, yaw: v.yaw, speed: v.speed, dt: dt)
        VehFollow.move(&disp, vi: vi, to: s.pos, yaw: s.yaw, myId: 0)
    }

    mutating func reset() { smooth.reset(); vehId = 0 }

    /// Drive mode: my car is at its locally predicted pose (`pos`, `yaw`) while the snapshot still has it where the host
    /// saw it. Moves everyone on board with it; in the patrol car my own body goes to the driver seat (GameSession put
    /// it at the car center) facing the road. Call BEFORE GameSession writes the predicted pose into disp.vehs[j].
    static func carry(_ disp: inout WorldSnapshot, j: Int, to pos: V3, yaw: Float, myId: CharID) {
        guard j >= 0, j < disp.vehs.count, pos.x.isFinite, pos.z.isFinite, yaw.isFinite else { return }
        move(&disp, vi: j, to: pos, yaw: yaw, myId: myId)
    }

    /// Moves vehicle `vi` to (`pos`, `yaw`) and its riders rigidly with it (patrol car: exactly onto their seats).
    /// `myId` (driver, drive mode) is placed in the driver seat instead of being moved.
    private static func move(_ disp: inout WorldSnapshot, vi: Int, to pos: V3, yaw: Float, myId: CharID) {
        let v = disp.vehs[vi]
        let dYaw = wrapAngle(yaw - v.yaw)
        let cs = cos(dYaw), sn = sin(dYaw)
        let fv = fwd(yaw)
        for i in disp.chars.indices where disp.chars[i].veh == v.id && disp.chars[i].pose == .ride {
            let id = disp.chars[i].id
            if v.kind == .patrolCar {
                var seat = -1
                if v.driver == id { seat = 0 } else if let k = v.riders.firstIndex(of: id) { seat = k + 1 }
                if seat >= 0 {
                    disp.chars[i].pos = MallCar.seatWorld(pos, yaw: yaw, seat: seat)
                    disp.chars[i].yaw = yaw
                    disp.chars[i].vel = fv * v.speed
                    continue
                }
            }
            if id == myId { continue }
            let rel = disp.chars[i].pos - v.pos
            let rx = rel.x * cs + rel.z * sn, rz = -rel.x * sn + rel.z * cs
            disp.chars[i].pos = V3(pos.x + rx, pos.y + rel.y, pos.z + rz)
            disp.chars[i].yaw = wrapAngle(disp.chars[i].yaw + dYaw)
        }
        disp.vehs[vi].pos = pos
        disp.vehs[vi].yaw = yaw
    }
}
