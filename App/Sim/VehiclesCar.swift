import Foundation
import simd

// Patrol car on the host: siren + light bar toggle, VehFlags from the driver's held keys (brake / reverse / skid /
// horn / headlights), 4 seats (driver + 3 passengers, stable seat indices), lot-only validation of the driver's
// reported position (MallCar.fits), run-overs with the car's real shape (knockdown + complaint; the monster gets
// shoved back), enter/exit with door events + acts, tire mark decals, bot drivers (botDrive orders; the -drive demo
// cruises a loop around the building; a bot car whose v.speed / v.yaw some other code writes directly moves at that
// speed; otherwise it parks).
// Human drivers drive on their own phone (Core/VehCarDrive.swift) and arrive through Players.applyInputs; bots and
// parked cars run the same model here.

/// Per-car host state (Vehicle.car).
struct CarHost {
    var lat: Float = 0                  // side-slip speed (bot / parked integration)
    var yawRate: Float = 0
    var lastGood = V3.zero              // last validated lot position (human drivers)
    var lastGoodYaw: Float = 0
    var haveGood = false
    var lastPos = V3.zero               // side-slip estimate from a human driver's reported motion
    var sinceMove: Float = 0
    var latEst: Float = 0
    var botTarget = V3.zero             // Vehicles.botDrive order (valid while botT > 0)
    var botT: Float = 0
    var botWay = -1                     // cruise loop waypoint
    var botDrift: Float = 0             // handbrake held (demo drifts at corners)
    var driftCD: Float = 0
    var botHorn: Float = 0
    var hornCD: Float = 0
    var stuckT: Float = 0
    var reverseT: Float = 0
    var demo = false                    // -drive: the bot driver cruises with the lights on and drifts the corners
    var wasSkid = false
    var wasHorn = false
    var skidRun: Float = 0              // meters slid since the last tire mark decal
    var marks: [UInt16] = []            // host tire mark decal ids, oldest first
    var doors: [CarDoor] = []           // doors to close / acts to end after Tune.carDoorTime
    var lastDriver: CharID = 0          // a new driver resets the validation / extrapolation state
    var repPos = V3.zero                // last pose a human driver's phone reported (Players.applyInputs)
    var repYaw: Float = 0
    var repAge: Float = 0               // seconds since that report changed (inputs arrive ~30 Hz, unevenly)
    var outSpeed: Float = 0             // what the host left in v.speed / v.yaw / v.steer after the last bot tick:
    var outYaw: Float = 0               // a difference next tick = some other code (GuardBots) drives the car directly
    var outSteer: Float = 0
    var extT: Float = 0                 // > 0 while that outside driver is active
}

struct CarDoor {
    var who: CharID
    var seat: Int
    var t: Float = 0
}

extension Vehicles {
    // MARK: - siren (ActionKind.siren)

    static func siren(_ w: World, _ c: Char, _ a: PlayerAction) {
        _ = a
        guard c.pose == .ride, let v = w.vehicle(c.veh), v.driver == c.id, v.kind == .patrolCar else { return }
        setSiren(w, v, on: !v.flags.contains(.siren), by: c)
    }

    static func setSiren(_ w: World, _ v: Vehicle, on: Bool, by c: Char?) {
        if on { v.flags.insert(.siren); v.flags.insert(.lights) } else { v.flags.remove(.siren); v.flags.remove(.lights) }
        w.emit(.siren, a: c?.id ?? 0, pos: v.pos, vec: V3(on ? 1 : 0, 0, 0), value: Int32(v.id))
    }

    // MARK: - bots

    /// GuardBots (monster escape...): drive this car toward `to` (call every tick while it matters; the order lapses
    /// after 0.5 s, then the car stops). The car must have a bot driver. Returns true once it is within 5 m.
    @discardableResult
    static func botDrive(_ w: World, _ v: Vehicle, to: V3, dt: Float) -> Bool {
        _ = dt
        guard v.kind == .patrolCar || v.kind == .cart else { return false }
        v.car.botTarget = to
        v.car.botT = 0.5
        return dist2(v.pos, to) < 5
    }

    /// GuardBots: true while this bot should stay in its car (the -drive demo car, or a car with a live botDrive order).
    static func botStays(_ w: World, _ c: Char) -> Bool {
        guard let v = w.vehicle(c.veh), v.kind == .patrolCar else { return false }
        return v.car.demo || v.car.botT > 0
    }

    /// The patrol car of this map (nil if the map has none).
    static func patrolCar(_ w: World) -> Vehicle? { w.vehicles.first { $0.kind == .patrolCar } }

    // MARK: - seats

    /// Seat of `c` in a patrol car: 0 driver, 1...3 passengers, -1 not in it.
    static func seat(_ v: Vehicle, _ c: CharID) -> Int {
        if c == 0 { return -1 }
        if v.driver == c { return 0 }
        if let i = v.riders.firstIndex(of: c) { return i + 1 }
        return -1
    }

    /// Free passenger seats (1...3) of a patrol car.
    static func freeSeats(_ v: Vehicle) -> [Int] {
        (1...3).filter { s in s - 1 >= v.riders.count || v.riders[s - 1] == 0 }
    }

    static func enterCar(_ w: World, _ c: Char, _ v: Vehicle) {
        var seat = -1
        if v.driver == 0 {
            seat = 0                                    // the driver seat first (you slide over)
        } else {
            let local = MallCar.toLocal(V2(v.pos.x, v.pos.z), yaw: v.yaw, world: V2(c.pos.x, c.pos.z))
            var best = Float.greatestFiniteMagnitude
            for s in freeSeats(v) {
                let d = simd_length(MallCar.doors[s] - local)
                if d < best { best = d; seat = s }
            }
        }
        guard seat >= 0 else { return }
        Combat.releaseGrips(w, c)
        if c.cb.cuffTarget != 0 { Combat.cancelCuff(w, c) }
        c.veh = v.id
        if seat == 0 {
            v.driver = c.id
        } else {
            while v.riders.count < seat { v.riders.append(0) }
            v.riders[seat - 1] = c.id
        }
        c.setPose(.ride)
        c.setAct(.enterCar)
        c.vel = .zero
        c.esc = -1
        c.level = 0
        c.grounded = true
        c.pos = MallCar.seatWorld(v.pos, yaw: v.yaw, seat: seat)
        c.yaw = v.yaw
        w.emit(.vehEnter, a: c.id, pos: v.pos, value: Int32(v.id))
        w.emit(.carDoor, a: c.id, pos: c.pos, vec: V3(Float(seat), 1, 0), value: Int32(v.id))
        v.car.doors.append(CarDoor(who: c.id, seat: seat))
    }

    static func exitCar(_ w: World, _ c: Char, _ v: Vehicle) {
        let seat = Vehicles.seat(v, c.id)
        if v.driver == c.id { v.driver = 0 }
        for i in v.riders.indices where v.riders[i] == c.id { v.riders[i] = 0 }
        trimRiders(v)
        let p = V2(v.pos.x, v.pos.z)
        let s = max(0, seat)
        // the seat's door first, then the other side, behind, in front
        let d = MallCar.doors[s]
        let tries: [V2] = [d, V2(-d.x, d.y), V2(d.x * 0.2, Tune.carHalfLength + 0.6), V2(d.x * 0.2, -Tune.carHalfLength - 0.6),
                           V2(d.x * 1.6, d.y)]
        var best = MallCar.toWorld(p, yaw: v.yaw, local: tries[0])
        for t in tries {
            var q = MallCar.toWorld(p, yaw: v.yaw, local: t)
            let q0 = q
            w.mall.pushOut(&q, level: 0, y: v.pos.y, radius: Tune.bodyRadius)
            if simd_length(q - q0) < 0.05 && w.mall.hasFloor(0, q) && !w.mall.building.contains(q) { best = q; break }
        }
        c.pos = V3(best.x, v.pos.y, best.y)
        c.vel = .zero
        c.level = 0
        c.grounded = true
        c.esc = -1
        c.veh = 0
        c.yaw = yawOf(best - p)
        if c.pose == .ride { c.setPose(.stand); c.setAct(.exitCar) } else if c.act == .drive || c.act == .honk { c.setAct(.none) }
        w.emit(.vehExit, a: c.id, pos: c.pos, value: Int32(v.id))
        w.emit(.carDoor, a: c.id, pos: c.pos, vec: V3(Float(s), 1, 0), value: Int32(v.id))
        v.car.doors.append(CarDoor(who: c.id, seat: s))
    }

    /// Drops trailing empty seats (zeros keep the seat index of the people behind them).
    static func trimRiders(_ v: Vehicle) {
        while let l = v.riders.last, l == 0 { v.riders.removeLast() }
    }

    // MARK: - tick

    static func carTick(_ w: World, _ v: Vehicle, dt: Float) {
        // stale seats
        if v.driver != 0 {
            if let d = w.char(v.driver), d.veh == v.id, !d.remove { } else { v.driver = 0 }
        }
        for i in v.riders.indices where v.riders[i] != 0 {
            if let r = w.char(v.riders[i]), r.veh == v.id, !r.remove { } else { v.riders[i] = 0 }
        }
        trimRiders(v)
        v.level = 0
        v.car.driftCD = max(0, v.car.driftCD - dt)
        v.car.hornCD = max(0, v.car.hornCD - dt)

        var skid = false, braking = false, horn = false
        let driver = w.char(v.driver)
        if v.driver != v.car.lastDriver {
            v.car.lastDriver = v.driver
            v.car.haveGood = false; v.car.repPos = v.pos; v.car.repYaw = v.yaw; v.car.repAge = 0
            v.car.lastPos = v.pos; v.car.sinceMove = 0; v.car.latEst = 0; v.car.botWay = -1; v.car.stuckT = 0
            v.car.outSpeed = v.speed; v.car.outYaw = v.yaw; v.car.outSteer = v.steer; v.car.extT = 0
        }
        if let d = driver {
            if d.isGuard && w.isHuman(slot: d.slot) {
                extrapolate(v, dt: dt)
                validate(w, v, dt: dt)
                let held = d.held
                let L = Tune.carWheelBase
                let demand = v.speed * v.speed * abs(tan(VehicleDrive.wheelAngle(steer: v.steer, speed: v.speed))) / L
                skid = abs(v.car.latEst) > Tune.carSkidSlip + 0.5 || (v.speed > 4 && demand > Tune.carGrip * 1.08)
                    || (held.contains(.handbrake) && abs(v.speed) > 3.5)
                braking = (held.contains(.brake) && v.speed > 0.3) || (held.contains(.gas) && v.speed < -0.3)
                horn = held.contains(.horn)
            } else if v.car.botT <= 0 && !v.car.demo && externalDriver(v, dt: dt) {
                // the bot's own code (GuardBots) set v.speed / v.yaw / v.steer this tick; move it at
                // that speed, inside the lot and around the solids
                let before = v.car.outSpeed
                externalStep(w, v, dt: dt)
                braking = abs(v.speed) + 0.01 < abs(before) || (d.held.contains(.brake) && v.speed > 0.3)
                horn = d.held.contains(.horn)
            } else {
                let inp = botInput(w, v, d, dt: dt)
                var st = state(v)
                VehicleDrive.stepCar(&st, input: inp, dt: dt, mall: w.mall)
                apply(st, to: v)
                skid = st.skid
                braking = inp.brake > 0.1 && st.speed > 0.3
                horn = v.car.botHorn > 0 || d.held.contains(.horn)
            }
            v.car.outSpeed = v.speed; v.car.outYaw = v.yaw; v.car.outSteer = v.steer
        } else {
            if abs(v.speed) > 0.05 || abs(v.car.lat) > 0.05 {
                var st = state(v)
                VehicleDrive.stepCar(&st, input: CarInput(park: true), dt: dt, mall: w.mall)
                apply(st, to: v)
                skid = st.skid
            } else {
                v.speed = 0; v.car.lat = 0; v.car.yawRate = 0
            }
            v.steer = approach(v.steer, 0, 4 * dt)
        }

        // seat everyone (driver + passengers) at their seat
        let f = fwd(v.yaw)
        if let d = driver { seatChar(d, v, seat: 0, f: f) }
        for (i, id) in v.riders.enumerated() where id != 0 {
            if let r = w.char(id) { seatChar(r, v, seat: i + 1, f: f) }
        }

        // flags
        var fl = v.flags.intersection([.siren, .lights])
        if braking { fl.insert(.brake) }
        if v.speed < -0.3 { fl.insert(.reverse) }
        if skid { fl.insert(.skid) }
        if horn { fl.insert(.horn) }
        if driver != nil && (w.team.clock >= Tune.carHeadlightsAt || w.team.phase == .lockup || (w.lights & 0x80) != 0) {
            fl.insert(.headlights)
        }
        v.flags = fl

        // events: screech start, honk start, tire marks
        let rear = v.pos - f * (Tune.carWheelBase - Tune.carCGFront)
        if skid && !v.car.wasSkid {
            w.emit(.skid, a: v.driver, pos: rear, value: Int32(v.id))
            tireMark(w, v, at: rear)
            v.car.skidRun = 0
        } else if skid {
            v.car.skidRun += (abs(v.speed) + abs(v.car.latEst)) * dt
            if v.car.skidRun > Tune.carTireMarkEvery { v.car.skidRun = 0; tireMark(w, v, at: rear) }
        }
        v.car.wasSkid = skid
        if horn && !v.car.wasHorn, let d = driver { w.emit(.horn, a: d.id, pos: v.pos, value: Int32(v.id)) }
        v.car.wasHorn = horn

        // acts + doors
        if let d = driver {
            if d.act == .enterCar { if d.actT >= Tune.carDoorTime { d.setAct(horn ? .honk : .drive) } }
            else if horn { d.setAct(.honk) }
            else if d.act != .drive && !isWeaponAct(d.act) { d.setAct(.drive) }
        }
        for id in v.riders where id != 0 {
            if let r = w.char(id), r.act == .enterCar, r.actT >= Tune.carDoorTime { r.setAct(.none) }
        }
        if !v.car.doors.isEmpty {
            var keep: [CarDoor] = []
            for var door in v.car.doors {
                door.t += dt
                if door.t >= Tune.carDoorTime {
                    w.emit(.carDoor, a: door.who, pos: v.pos, vec: V3(Float(door.seat), 0, 0), value: Int32(v.id))
                    if let c = w.char(door.who), c.act == .exitCar { c.setAct(.none) }
                } else {
                    keep.append(door)
                }
            }
            v.car.doors = keep
        }

        if v.driver != 0 || abs(v.speed) > Tune.carRunOverSpeed { carRunOvers(w, v) }
        carBlock(w, v)
        // hard stops make a crash event
        let idx = Int(v.id)
        if idx < w.combat.vehLastSpeed.count {
            let last = w.combat.vehLastSpeed[idx]
            if v.driver != 0 && abs(last) > 5 && abs(last) - abs(v.speed) > 4.5 {
                w.emit(.crash, pos: v.pos, vec: V3(abs(last), 0, 0), value: Int32(v.id))
            }
            w.combat.vehLastSpeed[idx] = v.speed
        }
    }

    private static func isWeaponAct(_ a: Act) -> Bool {
        switch a {
        case .taser, .draw, .holster, .shoot, .reload, .fumble, .driveStun, .radioCall: return true
        default: return false
        }
    }

    private static func seatChar(_ c: Char, _ v: Vehicle, seat: Int, f: V3) {
        c.pos = MallCar.seatWorld(v.pos, yaw: v.yaw, seat: seat)
        c.yaw = v.yaw
        c.vel = f * v.speed
        c.level = 0
        c.speed = abs(v.speed)
        c.grounded = true
        c.esc = -1
    }

    private static func state(_ v: Vehicle) -> VehicleState {
        var st = VehicleState(kind: .patrolCar, pos: v.pos, yaw: v.yaw, speed: v.speed, steer: v.steer, level: 0)
        st.lat = v.car.lat
        st.yawRate = v.car.yawRate
        return st
    }

    private static func apply(_ st: VehicleState, to v: Vehicle) {
        v.pos = st.pos; v.yaw = st.yaw; v.speed = st.speed; v.steer = st.steer; v.level = 0
        v.car.lat = st.lat; v.car.yawRate = st.yawRate; v.car.latEst = st.lat
    }

    /// Did some other host code (GuardBots: v.speed / v.yaw / v.steer written directly) drive this bot's car
    /// since the last tick? Stays true for a moment so a steady straight line doesn't flicker back to parking.
    private static func externalDriver(_ v: Vehicle, dt: Float) -> Bool {
        if v.speed != v.car.outSpeed || v.yaw != v.car.outYaw || v.steer != v.car.outSteer { v.car.extT = 0.4 }
        else { v.car.extT = max(0, v.car.extT - dt) }
        return v.car.extT > 0
    }

    /// Moves a directly-driven car at v.speed along v.yaw, kept in the lot and out of the solids (no tire model).
    private static func externalStep(_ w: World, _ v: Vehicle, dt: Float) {
        if !v.speed.isFinite { v.speed = 0 }
        if !v.yaw.isFinite { v.yaw = v.home.yaw }
        if !v.steer.isFinite { v.steer = 0 }
        v.speed = clampf(v.speed, -Tune.carReverseSpeed, Tune.carTopSpeed)
        v.steer = clampf(v.steer, -1, 1)
        var st = state(v)
        st.lat = 0; st.yawRate = 0
        let f = fwd2(v.yaw)
        st.pos.x += f.x * v.speed * dt
        st.pos.z += f.y * v.speed * dt
        VehicleDrive.collideCar(&st, mall: w.mall)
        if !st.pos.x.isFinite || !st.pos.z.isFinite { st.pos = v.home.pos; st.speed = 0 }
        st.pos.y = Mall.floorY[0]
        apply(st, to: v)
    }

    /// Players.applyInputs re-applies the latest input every tick, so a late phone packet would freeze the car for a tick
    /// and jump it the next (passengers + everyone watching see a stutter). Dead-reckon from the last report instead.
    private static func extrapolate(_ v: Vehicle, dt: Float) {
        if v.pos != v.car.repPos || v.yaw != v.car.repYaw {
            v.car.repPos = v.pos; v.car.repYaw = v.yaw; v.car.repAge = 0
            return
        }
        v.car.repAge += dt
        guard v.car.repAge < 0.25, v.speed.isFinite, abs(v.speed) > 0.05 else { return }
        let f = fwd(v.yaw), r = right2(v.yaw)
        let lat = v.car.latEst.isFinite ? v.car.latEst : 0
        v.pos = v.car.repPos + f * (v.speed * v.car.repAge) + V3(r.x, 0, r.y) * (lat * v.car.repAge)
    }

    /// A human driver's phone reported this pose (Players.applyInputs): keep the car in the lot, sane and finite.
    private static func validate(_ w: World, _ v: Vehicle, dt: Float) {
        let m = w.mall
        var p = v.pos
        let finite = p.x.isFinite && p.z.isFinite && v.yaw.isFinite
        if !finite || (v.car.haveGood && dist2(p, v.car.lastGood) > 30) {
            p = v.car.haveGood ? v.car.lastGood : v.home.pos
            v.yaw = v.car.haveGood ? v.car.lastGoodYaw : v.home.yaw
            v.speed = 0
        }
        p.y = Mall.floorY[0]
        if !v.speed.isFinite { v.speed = 0 }
        if !v.steer.isFinite { v.steer = 0 }
        v.speed = clampf(v.speed, -Tune.carReverseSpeed - 1, Tune.carTopSpeed + 1)
        v.steer = clampf(v.steer, -1, 1)
        var c = V2(p.x, p.z)
        if !MallCar.fits(m, c, yaw: v.yaw) {
            let (a, b) = MallCar.circles(c, yaw: v.yaw)
            var pa = a, pb = b
            let da = MallCar.blockOut(m, &pa, radius: Tune.carRadius)
            let db = MallCar.blockOut(m, &pb, radius: Tune.carRadius)
            c += (da + db) * 0.5
            if !MallCar.fits(m, c, yaw: v.yaw) {
                if v.car.haveGood { c = V2(v.car.lastGood.x, v.car.lastGood.z); v.yaw = v.car.lastGoodYaw }
                else { c = V2(v.home.pos.x, v.home.pos.z); v.yaw = v.home.yaw }
                v.speed = 0
            }
            p = V3(c.x, p.y, c.y)
        }
        v.pos = p
        if MallCar.fits(m, c, yaw: v.yaw) { v.car.lastGood = p; v.car.lastGoodYaw = v.yaw; v.car.haveGood = true }
        // side-slip estimate from the reported motion (inputs arrive ~30 Hz, sometimes 0 or 2 per tick)
        v.car.sinceMove += dt
        let moved = V2(p.x - v.car.lastPos.x, p.z - v.car.lastPos.z)
        if simd_length_squared(moved) > 1e-8 {
            if simd_length(moved) < 8 {
                let vel = moved / max(dt, v.car.sinceMove)
                let lat = simd_dot(vel, right2(v.yaw))
                v.car.latEst += (lat - v.car.latEst) * 0.5
            }
            v.car.sinceMove = 0
            v.car.lastPos = p
        } else if v.car.sinceMove > 0.3 {
            v.car.latEst = 0
        }
    }

    private static func tireMark(_ w: World, _ v: Vehicle, at p: V3) {
        let d = w.newDecal(.tireMark, at: V3(p.x, Mall.floorY[0], p.z), normal: V3(0, 1, 0), size: 1.5, amount: 0.75, level: 0)
        v.car.marks.append(d.id)
        while v.car.marks.count > Tune.carTireMarksMax {
            let old = v.car.marks.removeFirst()
            w.decals.removeAll { $0.id == old }
        }
    }

    // MARK: - people walk around the car, not through it

    /// NPCs + bot guards (+ the monster) standing in the car's body are pushed out the nearest side. Human guards move
    /// on their own phone, so they're left alone (their phone would put them back anyway).
    private static func carBlock(_ w: World, _ v: Vehicle) {
        let p = V2(v.pos.x, v.pos.z)
        for c in w.chars where !c.remove && c.veh == 0 && c.level == 0 {
            switch c.pose {
            case .stand, .stagger, .getUp, .cuffed, .crouch, .sit: break
            default: continue
            }
            let dx = c.pos.x - p.x, dz = c.pos.z - p.y
            if dx * dx + dz * dz > 12 || abs(c.pos.y - v.pos.y) > 1.5 { continue }
            if c.isGuard && w.isHuman(slot: c.slot) { continue }
            let r: Float = c.arch.isMonster ? 0.55 : (c.arch == .kid ? 0.22 : Tune.bodyRadius)
            var l = MallCar.toLocal(p, yaw: v.yaw, world: V2(c.pos.x, c.pos.z))
            let px = Tune.carHalfWidth + r - abs(l.x), pz = Tune.carHalfLength + r - abs(l.y)
            guard px > 0, pz > 0 else { continue }
            if px < pz { l.x = (l.x >= 0 ? 1 : -1) * (Tune.carHalfWidth + r) } else { l.y = (l.y >= 0 ? 1 : -1) * (Tune.carHalfLength + r) }
            let q = MallCar.toWorld(p, yaw: v.yaw, local: l)
            if q.x.isFinite && q.y.isFinite { c.pos.x = q.x; c.pos.z = q.y }
        }
    }

    // MARK: - run-overs (the car's real shape)

    private static func carRunOvers(_ w: World, _ v: Vehicle) {
        let sp = abs(v.speed)
        guard sp > Tune.carRunOverSpeed else { return }
        let driver = w.char(v.driver)
        let p = V2(v.pos.x, v.pos.z)
        let dirSign: Float = v.speed >= 0 ? 1 : -1
        let f = fwd(v.yaw) * dirSign
        let rt = right2(v.yaw)
        for c in w.chars where !c.remove && c !== driver {
            if c.veh != 0 || c.cb.runOverCD > 0 { continue }
            let dx = c.pos.x - p.x, dz = c.pos.z - p.y
            if dx * dx + dz * dz > 12 { continue }
            if abs(c.pos.y - v.pos.y) > 1.5 { continue }
            switch c.pose {
            case .stand, .stagger, .sit, .cuffed, .swim, .tased, .getUp, .clinch, .clinched, .crouch: break
            default: continue
            }
            let rr: Float = c.arch == .kid ? 0.26 : Tune.bodyRadius
            let l = MallCar.toLocal(p, yaw: v.yaw, world: V2(c.pos.x, c.pos.z))
            if abs(l.x) > Tune.carHalfWidth + rr || abs(l.y) > Tune.carHalfLength + rr { continue }
            c.cb.runOverCD = 1.2
            let side: Float = l.x >= 0 ? 1 : -1
            let sideV = V3(rt.x, 0, rt.y) * side
            if c.arch.isMonster {
                // the monster gets shoved back and staggers; the car eats most of its speed
                Combat.stagger(w, c, by: driver)
                c.vel += f * Tune.carMonsterPush + V3(0, 1.5, 0)
                v.speed *= 0.3
                v.car.lat *= 0.3
                w.emit(.monsterHit, a: c.id, b: driver?.id ?? 0, pos: c.pos + V3(0, 1.2, 0), value: 2)
                w.emit(.crash, pos: v.pos, vec: V3(sp, 0, 0), value: Int32(v.id))
                w.popup("pop.carMonster", at: c.pos)
                continue
            }
            if c.arch.isChild {
                // kids get bumped aside, not flattened
                Combat.stagger(w, c, by: driver)
                c.vel += sideV * 2 + f * 1.5
                continue
            }
            let imp = f * (sp * 0.85 + 3) + sideV * (2 + sp * 0.25) + V3(0, 4.5, 0)
            Combat.knockCore(w, c, by: driver, impulse: imp, time: Tune.knockTime + Tune.carRunOverKnock, stat: true)
            if let d = driver {
                w.emit(.runOver, a: c.id, b: d.id, pos: c.pos + V3(0, 1, 0), vec: imp)
                Combat.bumpStat(w, d, \.runOvers)
                Combat.harm(w, d, c)
                if w.rng.range(0, 1) < 0.5 { w.popup(c.isGuard ? "pop.carCoworker" : "pop.carHit", at: c.pos) }
            }
            if !c.isGuard && w.rng.range(0, 1) < 0.45 { w.bark(c, "bark.carHit") }
            v.speed *= 0.93
        }
    }

    // MARK: - bot driving (botDrive orders, else the cruise loop around the building)

    private static func botInput(_ w: World, _ v: Vehicle, _ d: Char, dt: Float) -> CarInput {
        let m = w.mall
        let p = V2(v.pos.x, v.pos.z)
        var target: V2
        var cruise = false
        if v.car.botT > 0 {
            v.car.botT -= dt
            target = V2(v.car.botTarget.x, v.car.botTarget.z)
            if !v.flags.contains(.lights) { setSiren(w, v, on: true, by: d) }   // escaping: lights + siren (why not)
        } else if !v.car.demo {
            return CarInput(park: true)         // no order, nobody steering it: stop and wait
        } else {
            let route = MallCar.cruiseRoute(m)
            guard !route.isEmpty else { return CarInput(park: true) }
            if v.car.botWay < 0 || v.car.botWay >= route.count {
                // start at the nearest waypoint that is ahead of the car (a closer one behind it would mean a U-turn
                // from a standstill, which ends in the parked-car rows next to the spot)
                var best = Float.greatestFiniteMagnitude
                for (i, q) in route.enumerated() {
                    let ahead = simd_dot(q - p, fwd2(v.yaw)) > 0 ? 0 : 400
                    let s = simd_length(q - p) + Float(ahead)
                    if s < best { best = s; v.car.botWay = i }
                }
            }
            if simd_length(route[v.car.botWay] - p) < 9 { v.car.botWay = (v.car.botWay + 1) % route.count }
            target = route[v.car.botWay]
            cruise = true
            if v.car.demo && !v.flags.contains(.siren) && w.tick % 90 == 0 { setSiren(w, v, on: true, by: d) }
        }
        let to = target - p
        let dist = simd_length(to)
        let diff = wrapAngle(yawOf(to) - v.yaw)
        var inp = CarInput(steer: clampf(-diff * 2.0, -1, 1))
        // feelers: steer around parked cars, lamps and the building
        let look = max(6, abs(v.speed) * 0.9)
        func blocked(_ ang: Float, _ dd: Float) -> Bool {
            let q = p + fwd2(v.yaw + ang) * dd
            if !m.site.contains(q, inset: 1.5) || m.building.inflated(1.4).contains(q) { return true }
            var t = q
            m.pushOut(&t, level: 0, y: 0.25, height: 1.3, radius: 1.1)
            return simd_length_squared(t - q) > 1e-4
        }
        if blocked(0, look) || blocked(0, look * 0.5) {
            let lb = blocked(0.45, look), rb = blocked(-0.45, look)
            if !lb && rb { inp.steer = -1 } else if lb && !rb { inp.steer = 1 } else if !lb && !rb { inp.steer = diff > 0 ? -1 : 1 }
        }
        // speed: slow for sharp turns, stop at the destination
        var want = cruise ? Tune.carBotCruise : Tune.carBotEscape
        want = lerpf(want, 4.5, saturate((abs(diff) - 0.3) / 1.0))
        if !cruise { want = min(want, max(0, dist - 3) * 0.9) }
        if v.speed < want - 0.5 { inp.gas = 1 } else if v.speed > want + 1.5 { inp.brake = saturate((v.speed - want) / 6) }
        if !cruise && dist < 4 { inp = CarInput(steer: inp.steer, park: true) }
        // demo: throw it sideways at the corners (tire marks + screech for the camera)
        if cruise && v.car.demo && v.speed > 9.5 && abs(diff) > 0.55 && v.car.botDrift <= 0 && v.car.driftCD <= 0 {
            v.car.botDrift = 0.5; v.car.driftCD = 5
        }
        if v.car.botDrift > 0 { v.car.botDrift -= dt; inp.handbrake = true; inp.gas = 0.5; inp.brake = 0 }
        // stuck against something: back up with the wheel the other way
        if v.car.reverseT > 0 {
            v.car.reverseT -= dt
            return CarInput(brake: 1, steer: -inp.steer)
        }
        if inp.gas > 0 && abs(v.speed) < 0.8 { v.car.stuckT += dt } else { v.car.stuckT = 0 }
        if v.car.stuckT > 1.5 { v.car.stuckT = 0; v.car.reverseT = 1.3 }
        // honk at people in the road
        v.car.botHorn = max(0, v.car.botHorn - dt)
        if v.car.hornCD <= 0 && v.speed > 3 {
            let ahead = p + fwd2(v.yaw) * 6
            for c in w.chars where c !== d && c.veh == 0 && c.level == 0 && c.pose == .stand {
                let dx = c.pos.x - ahead.x, dz = c.pos.z - ahead.y
                if dx * dx + dz * dz < 9 {
                    v.car.botHorn = 0.45; v.car.hornCD = 3
                    if !c.isGuard && w.rng.range(0, 1) < 0.5 { w.bark(c, "bark.carHonk") }
                    break
                }
            }
        }
        return inp
    }
}
