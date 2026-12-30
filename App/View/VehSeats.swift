import SceneKit
import simd

// Vehicle camera seats (SceneCameraRig asks here first): eye offsets per seat (patrol car: driver, front
// passenger, 2 back seats), the chase cam behind the car (CAM toggle, LocalView.chaseCam; `-chase` starts with it on),
// and where the driver's hands grip the steering wheel (first-person arm IK reads `wheelGrip`).
// Scooters + carts return nil = the fixed seats, no chase cam.
//
// Seat geometry: Core/MallCar.swift (seatHips / seatEye / wheelCenter); the pivots of a loaded
// car model (PropModels.pivot) override them. Car local space: forward -z, right +x, origin on the ground midway
// between the axles. CharSnap.pos of a patrol car rider = the ground point under its seat's hips (MallCar.seatWorld).

/// Per-rig state for smoothing the chase cam (lives in SceneCameraRig.veh).
struct VehCamState {
    var pos = V3.zero
    var started = false
    var yaw: Float = 0          // smoothed camera heading (lags the car a little in turns)
    var look = V3.zero          // smoothed look-at point
    var dist: Float = 6.5       // current boom length (pulled in near walls)
}

enum VehSeats {
    private static let chaseFlag = DevArgs.has("-chase")

    // MARK: - seats

    /// First-person eye of a patrol car seat in car-local space (0 driver, 1 front passenger, 2 rear left, 3 rear right).
    static func seatEye(_ seat: Int) -> V3 {
        let s = max(0, min(3, seat))
        if let p = pivots.hips[s] { return p + (MallCar.seatEye[s] - MallCar.seatHips[s]) }
        return MallCar.seatEye[s]
    }

    /// Car-local point -> world for a vehicle snapshot.
    @inline(__always) static func world(_ v: VehSnap, _ l: V3) -> V3 {
        let p = MallCar.toWorld(V2(v.pos.x, v.pos.z), yaw: v.yaw, local: V2(l.x, l.z))
        return V3(p.x, v.pos.y + l.y, p.y)
    }

    /// Eye offset from the vehicle's floor position (world space, already rotated by the vehicle yaw) + FOV, or nil to
    /// use the fixed seats. The offset is relative to `local.pos` (the car center for the driver's phone, the seat's
    /// ground point for passengers) so the eye lands exactly on the seat either way.
    static func eye(_ v: VehSnap, seat: Int, local: LocalView) -> (offset: V3, fov: Float)? {
        guard v.kind == .patrolCar else { return nil }
        let e = world(v, seatEye(seat < 0 ? 1 : seat))
        let k = saturate(abs(v.speed) / Tune.carTopSpeed)
        var off = e - local.pos
        if !off.x.isFinite || simd_length(off) > 4 { off = V3(0, MallCar.seatEye[0].y, 0) }
        return (off, 72 + 12 * k)
    }

    // MARK: - chase cam

    /// True while the chase cam replaces the seat view (the renderer should hide the first-person arms and may show
    /// the local body). Needs the vehicle kind: only the patrol car has a chase cam.
    static func chaseOn(_ local: LocalView, kind: VehKind?) -> Bool {
        kind == .patrolCar && local.pose == .ride && local.veh != 0 && local.chaseCam != chaseFlag
    }

    /// Chase cam pose while riding with LocalView.chaseCam on, or nil (first person).
    static func chase(_ v: VehSnap, local: LocalView, state: inout VehCamState, mall: Mall, dt: Float) -> (pos: V3, rot: simd_quatf, fov: Float)? {
        guard v.kind == .patrolCar, local.chaseCam != chaseFlag, v.pos.x.isFinite, v.yaw.isFinite else {
            state.started = false
            return nil
        }
        let k = saturate(abs(v.speed) / Tune.carTopSpeed)
        // the driver can orbit with the look pad (their yaw turns with the car); passengers get the plain chase view
        // (a small dead zone hides the tick-vs-blend yaw difference of a bot driver's snapshot yaw)
        let raw: Float = local.seat == 0 ? wrapAngle(local.yaw - v.yaw) : 0
        let orbit: Float = abs(raw) < 0.2 ? 0 : clampf(raw - (raw > 0 ? 0.2 : -0.2), -2.6, 2.6)
        let wantYaw = wrapAngle(v.yaw + orbit)
        let focus = v.pos + V3(0, 1.25, 0)
        var want: Float = 6.6 + 2.4 * k
        if !state.started {
            state.started = true
            state.yaw = wantYaw
            state.look = focus + fwd(v.yaw) * 2
            state.dist = want
        }
        state.yaw = wrapAngle(state.yaw + wrapAngle(wantYaw - state.yaw) * min(1, (orbit != 0 ? 7 : 3.2) * dt))
        // keep the boom out of the building / big solids: shorten it along the line from the focus
        let back = -fwd(state.yaw)
        let tip = V2(focus.x + back.x * want, focus.z + back.z * want)
        if !mall.segmentClear(0, V2(focus.x, focus.z), tip, skipA: 2.6) {
            var lo: Float = 0, hi: Float = 1
            for _ in 0..<5 {
                let mid = (lo + hi) * 0.5
                let p = V2(focus.x, focus.z) + (tip - V2(focus.x, focus.z)) * mid
                if mall.segmentClear(0, V2(focus.x, focus.z), p, skipA: 2.6) { lo = mid } else { hi = mid }
            }
            want = max(2.2, want * lo * 0.92)
        }
        state.dist += (want - state.dist) * min(1, (want < state.dist ? 10 : 2.5) * dt)
        let height: Float = 2.1 + 0.5 * k + (state.dist < 4 ? 0.6 : 0)
        let goal = focus + back * state.dist + V3(0, height, 0)
        state.pos = goal                    // the boom is rigid (smoothing lives in yaw + dist), no lag at 22 m/s
        state.pos.y = max(state.pos.y, v.pos.y + 0.6)
        let lookGoal = focus + fwd(v.yaw) * (2.5 + 4 * k)
        state.look += (lookGoal - state.look) * min(1, 8 * dt)
        let d = state.look - state.pos
        let l = max(0.001, simd_length(d))
        let rot = SceneCameraRig.quat(yaw: atan2(-d.x, -d.z), pitch: asin(clampf(d.y / l, -1, 1)))
        return (state.pos, rot, 66 + 16 * k)
    }

    // MARK: - steering wheel

    /// Steering wheel grip points for the driver's hands (vehicle local space: forward -z), nil = no wheel.
    /// 10 and 2 o'clock on the rim, turning with the wheel (`steer` -1...1, + = right).
    static func wheelGrip(_ kind: VehKind, steer: Float) -> (left: V3, right: V3)? {
        guard kind == .patrolCar else { return nil }
        let a = wheelAngle(steer: steer)
        let r = MallCar.wheelRadius
        let s60: Float = 0.866, c60: Float = 0.5
        return (wheelPoint(V3(-r * s60, 0, -r * c60), angle: a), wheelPoint(V3(r * s60, 0, -r * c60), angle: a))
    }

    /// Steering wheel rotation (rad about its column, + = counter-clockwise as the driver sees it) for a steer input.
    @inline(__always) static func wheelAngle(steer: Float) -> Float { -clampf(steer, -1, 1) * MallCar.wheelTurns }

    /// The steering wheel's center in car-local space (the car model's pivot when loaded).
    static var wheelCenter: V3 { pivots.wheel ?? MallCar.wheelCenter }

    /// A point in the wheel's ring space (x = right, -z = the top of the rim, y = along the column) -> car local.
    static func wheelPoint(_ p: V3, angle: Float) -> V3 {
        let ca = cos(angle), sa = sin(angle)
        let q = V3(p.x * ca + p.z * sa, p.y, -p.x * sa + p.z * ca)          // spin about the column
        let t = MallCar.wheelTilt
        let ct = cos(t), st = sin(t)
        let tilted = V3(q.x, q.y * ct - q.z * st, q.y * st + q.z * ct)       // tilt: the rim top leans to the dash
        return wheelCenter + tilted
    }

    // MARK: - car model pivots (props.json via PropModels; nil while the car model isn't loaded)

    private struct Pivots {
        var hips: [V3?] = [nil, nil, nil, nil]
        var wheel: V3? = nil
    }
    private static let pivots: Pivots = {
        var p = Pivots()
        let names = ["seat_driver", "seat_passenger", "seat_rearLeft", "seat_rearRight"]
        for (i, n) in names.enumerated() {
            if let v = PropModels.pivot("prop_patrol_car", n), v.x.isFinite { p.hips[i] = v }
        }
        if let w = PropModels.pivot("prop_patrol_car", "steeringWheel"), w.x.isFinite { p.wheel = w }
        return p
    }()
}
