import Foundation
import simd

// Patrol car driving model (dynamic bicycle model) + snapshot smoothing for passengers. Platform-free (Core):
// the driver's phone runs stepCar every frame (Net/VehNet.swift), the host runs it for bot drivers and parked cars
// (Sim/VehiclesCar.swift), HeadlessCar tests it.

extension VehicleDrive {
    /// The driver phone's full patrol car input for the next `step` call (pedals + handbrake don't fit in the V2
    /// stick). Set by VehInput.stick right before GameSession calls step; consumed (cleared) there. Game-loop thread only.
    static var pendingCar: CarInput? = nil

    /// One patrol car step (client: the driver's phone every frame; host: bot drivers + parked cars).
    /// `mall` nil = open ground, no collisions (HeadlessCar's dynamics tests).
    static func stepCar(_ v: inout VehicleState, input: CarInput, dt: Float, mall: Mall?) {
        guard dt > 0 else { return }
        if !v.pos.x.isFinite || !v.pos.z.isFinite || !v.yaw.isFinite || !v.speed.isFinite || !v.lat.isFinite || !v.yawRate.isFinite {
            v.speed = 0; v.lat = 0; v.yawRate = 0
            if !v.pos.x.isFinite || !v.pos.z.isFinite { v.pos = V3(0, 0, 0) }
            if !v.yaw.isFinite { v.yaw = 0 }
        }
        let n = max(1, min(12, Int((dt * 120).rounded(.up))))
        let h = dt / Float(n)
        var slip: Float = 0
        for _ in 0..<n { slip = max(slip, integrate(&v, input, h)) }
        if let m = mall { collideCar(&v, mall: m) }
        v.pos.y = Mall.floorY[0]
        v.level = 0; v.esc = -1; v.grounded = true; v.vy = 0
        v.slip = slip
        v.skid = slip > Tune.carSkidSlip || (input.handbrake && abs(v.speed) > 3.5)
        v.bump = max(0, v.bump - dt * 10)
    }

    /// Front wheel angle (rad, + = right) for a steering input at a speed (less lock when fast).
    @inline(__always) static func wheelAngle(steer: Float, speed: Float) -> Float {
        steer * Tune.carMaxSteer * lerpf(1, Tune.carHighSpeedSteer, saturate(abs(speed) / Tune.carTopSpeed))
    }

    /// Integrates one sub-step; returns the tire side-slip speed (m/s).
    private static func integrate(_ v: inout VehicleState, _ inp: CarInput, _ h: Float) -> Float {
        let L = Tune.carWheelBase, a = Tune.carCGFront, b = L - a
        v.steer = approach(v.steer, clampf(inp.steer, -1, 1), Tune.carSteerRate * h)
        var u = v.speed
        let gas = saturate(inp.gas), brake = saturate(inp.brake)
        // --- longitudinal
        if inp.park {
            u = approach(u, 0, Tune.carBrake * 0.6 * h)
        } else if gas > 0.01 && u > -0.3 {
            let x = saturate(u / Tune.carTopSpeed)
            u += Tune.carAccel * gas * (1 - 0.55 * x * x) * h
            if brake > 0.01 { u = approach(u, 0, Tune.carBrake * brake * h) }
        } else if gas > 0.01 {
            u = approach(u, 0, Tune.carBrake * gas * h)                      // gas while rolling back = brake first
        } else if brake > 0.01 {
            if u > 0.3 { u = approach(u, 0, Tune.carBrake * brake * h) }      // braking
            else { u = max(-Tune.carReverseSpeed, u - Tune.carReverseAccel * brake * h) }   // stopped: reverse
        } else {
            u = approach(u, 0, Tune.carCoast * h)
        }
        u -= Tune.carDrag * u * abs(u) * h
        if inp.handbrake { u = approach(u, 0, Tune.carHandbrakeDecel * h) }
        u = clampf(u, -Tune.carReverseSpeed - 0.5, Tune.carTopSpeed)
        // --- lateral: kinematic at low speed / in reverse, dynamic tires when rolling forward
        let delta = wheelAngle(steer: v.steer, speed: u)
        let rKin = u * tan(delta) / L
        let latKin = rKin * b
        var vy = v.lat, r = v.yawRate
        let k = u > 0 ? saturate((u - 1.5) / 2.0) : 0
        var slip: Float = 0
        if k > 0 {
            let uu = max(u, 1)
            let g: Float = 9.81
            let muF = Tune.carGrip / g
            let muR = muF * (inp.handbrake ? Tune.carHandbrakeGrip : 1) * (brake > 0.5 && u > 8 ? 0.85 : 1)
            let nF = Tune.carMass * g * b / L, nR = Tune.carMass * g * a / L
            let alphaF = atan2(vy + a * r, uu) - delta
            let alphaR = atan2(vy - b * r, uu)
            let fF = clampf(-Tune.carCornerStiff * alphaF, -muF * nF, muF * nF)
            let fR = clampf(-Tune.carCornerStiff * alphaR, -muR * nR, muR * nR)
            let cd = cos(delta)
            vy += ((fF * cd + fR) / Tune.carMass - uu * r) * h
            r += ((a * fF * cd - b * fR) / Tune.carYawInertia) * h
            // stability assist: pulls a spin back toward the steering line (not while the handbrake is up)
            if !inp.handbrake && abs(r) > abs(rKin) + 0.15 { r += (rKin - r) * min(1, Tune.carAssist * h) }
            slip = max(abs(vy + a * r - uu * tan(delta)), abs(vy - b * r)) * k
        }
        vy = lerpf(latKin, vy, k)
        r = lerpf(rKin, r, k)
        if !vy.isFinite || !r.isFinite { vy = 0; r = 0 }
        // --- move (right turn = yaw decreasing)
        let f = fwd2(v.yaw), rt = right2(v.yaw)
        let vel = f * u + rt * vy
        v.pos.x += vel.x * h
        v.pos.z += vel.y * h
        v.yaw = wrapAngle(v.yaw - r * h)
        v.speed = u; v.lat = vy; v.yawRate = r
        return slip
    }

    /// Two body circles vs the lot: solids (parked cars, lamps, columns, walls), the building footprint, the site edge.
    /// (The host also uses it for cars someone else moves directly: Sim/VehiclesCar.swift externalStep.)
    static func collideCar(_ v: inout VehicleState, mall: Mall) {
        let R = Tune.carRadius, off = Tune.carCircleOffset
        for _ in 0..<3 {
            let (cF, cR) = MallCar.circles(V2(v.pos.x, v.pos.z), yaw: v.yaw)
            var pF = cF, pR = cR
            mall.pushOut(&pF, level: 0, y: Mall.floorY[0] + 0.25, height: 1.3, radius: R)
            mall.pushOut(&pR, level: 0, y: Mall.floorY[0] + 0.25, height: 1.3, radius: R)
            MallCar.blockOut(mall, &pF, radius: R)
            MallCar.blockOut(mall, &pR, radius: R)
            let dF = pF - cF, dR = pR - cR
            if simd_length_squared(dF) < 1e-8 && simd_length_squared(dR) < 1e-8 { break }
            let mid = (dF + dR) * 0.5
            v.pos.x += mid.x; v.pos.z += mid.y
            // one end pushed sideways more than the other turns the body
            let turn = simd_dot(dF - dR, right2(v.yaw)) / (2 * off)
            v.yaw = wrapAngle(v.yaw - atan(turn) * 0.7)
            // velocity: kill the part going into the obstacle (+ a small bounce), scrub the rest
            let push = dF + dR
            let pl = simd_length(push)
            if pl > 1e-5 {
                let nrm = push / pl
                let f = fwd2(v.yaw), rt = right2(v.yaw)
                var vel = f * v.speed + rt * v.lat
                let vn = simd_dot(vel, nrm)
                if vn < 0 {
                    vel -= nrm * vn * (1 + Tune.carBounce)
                    vel *= 0.9
                    v.bump = max(v.bump, -vn)
                    v.yawRate *= 0.6
                }
                v.speed = simd_dot(vel, f)
                v.lat = simd_dot(vel, rt)
            }
        }
    }
}

/// Smooths a vehicle seen through 20 Hz snapshots (passengers' own ride, VehFollow): dead-reckons through late or
/// missing samples along the vehicle's heading, then converges on the (extrapolated) target. Platform-free so
/// HeadlessCar can test it.
struct VehSmooth {
    var pos = V3.zero
    var yaw: Float = 0
    var started = false
    private var lastPos = V3.zero
    private var lastYaw: Float = 0
    private var stale: Float = 0

    mutating func reset() { started = false; stale = 0 }

    /// One frame: `target` = the interpolated snapshot pose. Returns the smoothed pose.
    @discardableResult
    mutating func step(target: V3, yaw ty: Float, speed: Float, dt: Float) -> (pos: V3, yaw: Float) {
        guard target.x.isFinite, target.z.isFinite, ty.isFinite, dt > 0 else { return (pos, yaw) }
        if !started || simd_length(target - pos) > 6 {
            started = true; pos = target; yaw = ty; lastPos = target; lastYaw = ty; stale = 0
            return (pos, yaw)
        }
        if simd_length_squared(target - lastPos) < 1e-6 && abs(wrapAngle(ty - lastYaw)) < 1e-4 {
            stale = min(stale + dt, 0.3)            // no new sample this frame: extrapolate the target
        } else {
            stale = 0; lastPos = target; lastYaw = ty
        }
        let sp = speed.isFinite ? speed : 0
        let goal = target + fwd(ty) * sp * stale
        // advance along our own heading at the target speed, then converge (no lag in steady motion)
        pos += fwd(yaw) * sp * dt
        pos += (goal - pos) * (1 - exp(-9 * dt))
        pos.y = target.y
        yaw = wrapAngle(yaw + wrapAngle(ty - yaw) * (1 - exp(-12 * dt)))
        return (pos, yaw)
    }
}
