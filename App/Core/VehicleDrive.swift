import Foundation
import simd

// Client-side vehicle driving (each phone drives its own vehicle, like walking).
// Scooter: stick.y = throttle, steers toward where you look, leans, may ride escalators (on purpose).
// Cart: arcade car (stick.y throttle / brake / reverse, stick.x steer), two collision circles, L1 only.
// Patrol car: a dynamic bicycle model (stepCar): gas / brake / reverse, speed-sensitive steering, tire side-slip with
// a grip limit (understeer / oversteer), handbrake slides, sub-stepped at >= 120 Hz; parking lot only (MallCar), two
// body circles against the lot's solids. The host runs the same code for bot drivers (Vehicles.botDrive).

struct VehicleState {
    var kind: VehKind
    var pos: V3
    var yaw: Float
    var speed: Float = 0        // signed, m/s
    var steer: Float = 0        // -1...1 (positive = turning right)
    var level: Int
    var esc: Int = -1           // scooters may ride escalators
    var grounded: Bool = true
    var vy: Float = 0           // vertical speed (falls)
    // patrol car (bicycle model state)
    var lat: Float = 0          // lateral (side-slip) speed at the CG, m/s, + = sliding to the right
    var yawRate: Float = 0      // rad/s, + = turning right (yaw decreasing)
    var slip: Float = 0         // tire side-slip speed (m/s, the larger axle): > Tune.carSkidSlip = sliding
    var skid: Bool = false      // sliding this frame (screech + tire marks)
    var bump: Float = 0         // last wall impact speed (m/s), decays
}

/// Patrol car pedals + wheel (0...1 pedals, steer -1...1 = full right).
struct CarInput: Equatable {
    var gas: Float = 0
    var brake: Float = 0
    var steer: Float = 0
    var handbrake: Bool = false
    var park: Bool = false      // parked / nobody driving: brake to a stop, never reverse
}

enum VehicleDrive {
    static let scooterRadius: Float = 0.45
    static let cartRadius: Float = 0.62

    /// stick.y = throttle (-1...1), stick.x = steer. Scooters steer toward `lookYaw`; carts steer with stick.x.
    static func step(_ v: inout VehicleState, stick: V2, lookYaw: Float, dt: Float, mall: Mall, escStopped: UInt8) {
        guard dt > 0 else { return }
        if v.kind == .patrolCar {
            // the driver's phone parks its full input (pedals + handbrake) in pendingCar right before this call
            // (Net/VehNet.swift VehInput); without it the stick is throttle / brake + steer
            let inp = pendingCar ?? CarInput(gas: max(0, stick.y), brake: max(0, -stick.y), steer: stick.x)
            pendingCar = nil
            stepCar(&v, input: inp, dt: dt, mall: mall)
            return
        }
        let throttle = clampf(stick.y, -1, 1)
        let onEsc = v.esc >= 0
        if v.kind == .scooter {
            // speed: push to go, coast to a stop, brake hard when pulling back while rolling forward
            var target = throttle >= 0 ? throttle * Tune.scooterSpeed : throttle * 2.5
            if onEsc { target = clampf(target, -1.5, 2.5) }
            let braking = (v.speed > 0.5 && throttle < -0.1) || (v.speed < -0.5 && throttle > 0.1)
            let rate: Float = abs(target) < 0.05 ? 5 : (braking ? 16 : 9)
            v.speed = approach(v.speed, target, rate * dt)
            // steering toward the look direction; on an escalator the lane decides
            var desired = lookYaw
            if onEsc, v.esc < mall.escalators.count {
                let e = mall.escalators[v.esc]
                desired = yawOf(V2(e.dirX * (v.speed >= -0.1 ? 1 : -1), 0))
            }
            let diff = wrapAngle(desired - v.yaw)
            let rate2 = onEsc ? 7 : lerpf(1.3, 3.2, saturate(abs(v.speed) / 4))
            v.yaw = turnToward(v.yaw, desired, rate2 * dt)
            v.steer = approach(v.steer, clampf(-diff * 1.6, -1, 1), 6 * dt)
        } else {
            let fwdSpeed = v.speed
            var target: Float
            var rate: Float
            if throttle > 0.05 {
                target = throttle * Tune.cartSpeed
                rate = fwdSpeed < -0.5 ? 14 : 6.5
            } else if throttle < -0.05 {
                if fwdSpeed > 0.5 { target = 0; rate = 16 } else { target = throttle * 3.8; rate = 7 }
            } else {
                target = 0; rate = 3.2
            }
            v.speed = approach(v.speed, target, rate * dt)
            v.steer = approach(v.steer, clampf(stick.x, -1, 1), 5.5 * dt)
            let grip = saturate(abs(v.speed) / 2.5)
            let sign: Float = v.speed >= 0 ? 1 : -1
            v.yaw = wrapAngle(v.yaw - v.steer * Tune.cartTurn * grip * sign * dt)
        }
        move(&v, dt: dt, mall: mall, escStopped: escStopped)
    }

    /// Host side: coasting / bot-driven vehicles keep rolling with no input (decel m/s², 0 = hold speed).
    static func coast(_ v: inout VehicleState, decel: Float, dt: Float, mall: Mall, escStopped: UInt8) {
        guard dt > 0 else { return }
        if v.kind == .patrolCar {
            stepCar(&v, input: CarInput(park: decel > 0), dt: dt, mall: mall)
            return
        }
        v.speed = approach(v.speed, 0, decel * dt)
        move(&v, dt: dt, mall: mall, escStopped: escStopped)
    }

    // MARK: - movement + collisions

    private static func move(_ v: inout VehicleState, dt: Float, mall: Mall, escStopped: UInt8) {
        let isCart = v.kind == .cart
        let f = fwd2(v.yaw)
        var m = Mover(pos: v.pos, vel: V3(f.x * v.speed, v.vy, f.y * v.speed), level: v.level, esc: v.esc, grounded: v.grounded)
        m.radius = isCart ? cartRadius : scooterRadius
        m.height = isCart ? 1.5 : 1.2
        // very high accel: the velocity follows speed*heading exactly; Locomotion handles floors, falls, escalators
        Locomotion.step(&m, wish: V2(f.x * v.speed, f.y * v.speed), jump: false, dt: dt, mall: mall,
                        accel: 400, escStopped: escStopped, allowEscalators: !isCart)
        if isCart && m.grounded {
            // two circles (front + back): push the whole cart out of anything either one touches
            var c = V2(m.pos.x, m.pos.z)
            for off: Float in [0.8, -0.8] {
                var p = V2(c.x + f.x * off, c.y + f.y * off)
                let q = p
                mall.pushOut(&p, level: m.level, y: m.pos.y, height: 1.2, radius: 0.55)
                c += p - q
            }
            if mall.hasFloor(m.level, c) { m.pos.x = c.x; m.pos.z = c.y }
        }
        // bumping into things scrubs speed (head-on = stop, glancing = keep most of it)
        let moved = V2(m.pos.x - v.pos.x, m.pos.z - v.pos.z) / dt
        let along = moved.x * f.x + moved.y * f.y
        if abs(v.speed) > 0.5 && abs(along) < abs(v.speed) * 0.85 {
            v.speed = lerpf(v.speed, along, 0.6)
        }
        v.pos = m.pos
        v.level = m.level
        v.esc = m.esc
        v.grounded = m.grounded
        v.vy = m.vel.y
        if !v.pos.x.isFinite || !v.pos.z.isFinite { v.pos = V3(0, 0, 0); v.speed = 0 }
    }
}
