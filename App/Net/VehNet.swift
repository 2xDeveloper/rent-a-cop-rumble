import Foundation
import simd

// Vehicle hooks in the game loop (GameSession calls these):
//   VehInput.drive  -> one local driving step while THIS phone drives (patrol car: GAS / BRAKE / HANDBRAKE pedals +
//                      steering slider or left stick x; the driver's view turns with the car and eases back to
//                      straight ahead; scooter / cart: the joystick)
//   VehInput.stick  -> the stick VehicleDrive.step gets (also parks the full CarInput in VehicleDrive.pendingCar)
//   VehFollow.carry -> while driving: my own body sits in the driver seat and my passengers ride along with my
//                      locally predicted car (the snapshot car lags ~100-200 ms = meters at speed)
//   VehFollow.apply -> smooths / extrapolates this phone's ride while it is a PASSENGER (follow mode), so riders
//                      don't stutter at 20 Hz snapshots (late packets, uneven driver inputs on the host)

enum VehInput {
    /// Joystick throttle dead zone in the patrol car (steering with the stick shouldn't creep or reverse the car).
    static let throttleDead: Float = 0.3
    private static var lookIdle: Float = 0

    static func stick(kind: VehKind, frame: InputFrame) -> V2 {
        var s = frame.move
        if let st = frame.steer { s.x = st }
        if kind == .patrolCar {
            let c = car(frame)
            VehicleDrive.pendingCar = c
            return V2(c.steer, c.gas - c.brake)
        }
        return s
    }

    /// The patrol car's controls from this frame's input: pedals (hold buttons) or the stick's y, steering slider or
    /// the stick's x (softer around the center), handbrake button.
    static func car(_ f: InputFrame) -> CarInput {
        var c = CarInput()
        let mx = clampf(f.steer ?? f.move.x, -1, 1)
        c.steer = clampf(mx * (0.45 + 0.55 * abs(mx)), -1, 1)
        var y = clampf(f.move.y, -1, 1)
        y = abs(y) < throttleDead ? 0 : (y - (y > 0 ? throttleDead : -throttleDead)) / (1 - throttleDead)
        c.gas = f.held.contains(.gas) ? 1 : max(0, y)
        c.brake = f.held.contains(.brake) ? 1 : max(0, -y)
        c.handbrake = f.held.contains(.handbrake)
        return c
    }

    /// One local driving step (GameSession's drive mode). `yaw` = this phone's look yaw: in the patrol car it turns
    /// with the car (the look pad adds an offset that eases back to the road after a moment).
    static func drive(_ v: inout VehicleState, yaw: inout Float, frame: InputFrame, dt: Float, mall: Mall, escStopped: UInt8) {
        let before = v.yaw
        VehicleDrive.step(&v, stick: stick(kind: v.kind, frame: frame), lookYaw: yaw, dt: dt, mall: mall, escStopped: escStopped)
        guard v.kind == .patrolCar, dt > 0 else { return }
        yaw = wrapAngle(yaw + wrapAngle(v.yaw - before))
        if simd_length_squared(frame.look) > 1e-6 { lookIdle = 0 } else { lookIdle += dt }
        if lookIdle > 1.2 && abs(v.speed) > 2 {
            let off = wrapAngle(yaw - v.yaw)
            yaw = wrapAngle(v.yaw + approach(off, 0, 1.6 * dt))
        }
    }
}
