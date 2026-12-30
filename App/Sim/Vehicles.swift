import Foundation
import simd

// Scooters + golf carts on the host: spawn, enter/exit, riders follow, run-overs (knockdown + complaint for
// innocents), parked vehicles. Driving itself is client-side (VehicleDrive in Core) and arrives in PlayerInput.
// The patrol car has its own path in Sim/VehiclesCar.swift (seats, lot validation, flags, bots).

enum Vehicles {
    static func setup(_ w: World) {
        for (i, s) in w.mall.vehicleSpawns.enumerated() {
            w.vehicles.append(Vehicle(id: VehID(i + 1), kind: s.kind, spot: s.spot))
        }
        // launch flag -drive puts the first guard in the patrol car's driver seat (-carcrew: the others ride along); a bot
        // driver then cruises the lot with the lights on (screenshots / the video with -autopilot)
        if DevArgs.has("-drive"), let car = patrolCar(w) {
            car.car.demo = true
            for (i, slot) in w.guards.keys.sorted().enumerated() where i == 0 || (DevArgs.has("-carcrew") && i < Tune.carSeats) {
                guard let g = w.guardChar(slot: slot) else { continue }
                enter(w, g, car)
                g.setAct(i == 0 ? .drive : .none)
            }
            car.car.doors.removeAll()
            car.flags.insert(.siren); car.flags.insert(.lights)
        }
    }

    /// Back-seat offsets for cart riders (along the cart, sideways).
    private static let seats: [V2] = [V2(-0.95, -0.42), V2(-0.95, 0.42), V2(-1.55, 0)]

    static func tick(_ w: World, dt: Float) {
        for v in w.vehicles {
            if v.kind == .patrolCar { carTick(w, v, dt: dt); continue }      // (Sim/VehiclesCar.swift)
            // drop stale seat references
            if v.driver != 0 {
                if let d = w.char(v.driver), d.veh == v.id, !d.remove { } else { v.driver = 0 }
            }
            v.riders.removeAll { id in
                if let r = w.char(id), r.veh == v.id, !r.remove { return false }
                return true
            }
            let f = fwd(v.yaw)
            let driver = w.char(v.driver)
            if let d = driver {
                let human = d.isGuard && w.isHuman(slot: d.slot)
                if !human { driveHostSide(w, v, decel: 0, dt: dt) }
                d.pos = v.pos
                d.yaw = v.yaw
                d.vel = f * v.speed
                d.level = v.level
                d.speed = abs(v.speed)
                d.grounded = true
                d.esc = -1
            } else {
                // parked: roll to a stop
                if abs(v.speed) > 0.05 { driveHostSide(w, v, decel: 10, dt: dt) } else { v.speed = 0 }
                v.steer = approach(v.steer, 0, 4 * dt)
            }
            // riders sit on the back
            let side = V3(right2(v.yaw).x, 0, right2(v.yaw).y)
            for (i, rid) in v.riders.enumerated() {
                guard let r = w.char(rid) else { continue }
                let s = seats[min(i, seats.count - 1)]
                r.pos = v.pos + f * s.x + side * s.y
                r.yaw = v.yaw
                r.vel = f * v.speed
                r.level = v.level
                r.speed = abs(v.speed)
                r.grounded = true
                r.esc = -1
            }
            if v.driver != 0 { runOvers(w, v) }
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
    }

    /// Bot-driven or coasting vehicles move on the host (human drivers move on their phone).
    private static func driveHostSide(_ w: World, _ v: Vehicle, decel: Float, dt: Float) {
        var st = VehicleState(kind: v.kind, pos: v.pos, yaw: v.yaw, speed: v.speed, steer: v.steer, level: v.level)
        VehicleDrive.coast(&st, decel: decel, dt: dt, mall: w.mall, escStopped: w.escStopped)
        v.pos = st.pos; v.speed = st.speed; v.level = st.level
    }

    // MARK: - run-overs

    private static func runOvers(_ w: World, _ v: Vehicle) {
        let sp = abs(v.speed)
        guard sp > Tune.runOverSpeed, let driver = w.char(v.driver) else { return }
        let dirSign: Float = v.speed >= 0 ? 1 : -1
        let f = fwd(v.yaw) * dirSign
        // scooter = one circle; cart = two circles
        let f0 = fwd(v.yaw)
        let r1: Float = v.kind == .cart ? 0.85 : 0.55
        let c1 = V2(v.pos.x + (v.kind == .cart ? f0.x * 0.7 : 0), v.pos.z + (v.kind == .cart ? f0.z * 0.7 : 0))
        let c2 = V2(v.pos.x - (v.kind == .cart ? f0.x * 0.7 : 0), v.pos.z - (v.kind == .cart ? f0.z * 0.7 : 0))
        for c in w.chars where c !== driver && !c.remove {
            if c.veh != 0 || c.cb.runOverCD > 0 { continue }
            switch c.pose {
            case .stand, .stagger, .sit, .cuffed, .swim, .tased, .getUp: break
            default: continue
            }
            if abs(c.pos.y - v.pos.y) > 1.5 { continue }
            let rr = r1 + (c.arch == .kid ? 0.26 : Tune.bodyRadius)
            let dx1 = c.pos.x - c1.x, dz1 = c.pos.z - c1.y
            let dx2 = c.pos.x - c2.x, dz2 = c.pos.z - c2.y
            if dx1 * dx1 + dz1 * dz1 > rr * rr && dx2 * dx2 + dz2 * dz2 > rr * rr { continue }
            c.cb.runOverCD = 1.2
            let imp = V3(f.x * (sp * 0.9 + 3), 4.2, f.z * (sp * 0.9 + 3))
            if c.arch.isChild {
                // kids get bumped aside, not flattened
                Combat.stagger(w, c, by: driver)
                c.vel += V3(f.x * 2, 0, f.z * 2)
                continue
            }
            Combat.knockCore(w, c, by: driver, impulse: imp, time: Tune.knockTime + 0.4, stat: true)
            w.emit(.runOver, a: c.id, b: driver.id, pos: c.pos + V3(0, 1, 0), vec: imp)
            Combat.bumpStat(w, driver, \.runOvers)
            Combat.harm(w, driver, c)
        }
    }

    // MARK: - seats

    static func enter(_ w: World, _ c: Char, _ v: Vehicle) {
        guard !c.remove, c.veh == 0, c.pose != .gone, c.pose != .held, c.pose != .down, c.pose != .tased else { return }
        if v.kind == .patrolCar { enterCar(w, c, v); return }               // 4 seats, doors
        let asDriver = v.driver == 0
        if !asDriver && !(v.kind == .cart && v.riders.count < 3) { return }
        Combat.releaseGrips(w, c)
        if c.cb.cuffTarget != 0 { Combat.cancelCuff(w, c) }
        c.veh = v.id
        if asDriver { v.driver = c.id } else { v.riders.append(c.id) }
        c.setPose(.ride)
        c.setAct(asDriver ? .drive : .none)
        c.vel = .zero
        c.esc = -1
        c.level = v.level
        c.grounded = true
        if asDriver { c.pos = v.pos; c.yaw = v.yaw }
        w.emit(.vehEnter, a: c.id, pos: v.pos, value: Int32(v.id))
    }

    static func exit(_ w: World, _ c: Char) {
        guard c.veh != 0 else { return }
        guard let v = w.vehicle(c.veh) else {
            c.veh = 0
            if c.pose == .ride { c.setPose(.stand) }
            return
        }
        if v.kind == .patrolCar { exitCar(w, c, v); return }                 // out the seat's door
        if v.driver == c.id { v.driver = 0 }
        v.riders.removeAll { $0 == c.id }
        // step off to the side (try right, left, behind, front until there's floor)
        let r = right2(v.yaw)
        let f = fwd2(v.yaw)
        let tries: [V2] = [r * 1.15, r * -1.15, f * -1.6, f * 1.6]
        var best = V2(v.pos.x + tries[0].x, v.pos.z + tries[0].y)
        for off in tries {
            var p = V2(v.pos.x + off.x, v.pos.z + off.y)
            w.mall.pushOut(&p, level: v.level, y: v.pos.y, radius: Tune.bodyRadius)
            if w.mall.hasFloor(v.level, p) { best = p; break }
        }
        c.pos = V3(best.x, v.pos.y, best.y)
        c.vel = .zero
        c.level = v.level
        c.grounded = true
        c.esc = -1
        c.veh = 0
        if c.pose == .ride { c.setPose(.stand) }
        if c.act == .drive { c.setAct(.none) }
        w.emit(.vehExit, a: c.id, pos: c.pos, value: Int32(v.id))
    }
}
