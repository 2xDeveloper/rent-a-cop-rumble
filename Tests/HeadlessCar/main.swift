import Foundation
import simd

// Patrol car test: the bicycle model (0-22 m/s, braking, turn radius, handbrake slides), lot-only
// driving (the building is blocked from every side, on every map), host validation of a human driver's reports,
// seats (4, the 5th refused), doors + exit spots, siren rights, run-overs + the monster, tire marks, bot driving,
// passenger smoothing, ContextFinder + OptionsVehicles. Runs Players / Combat / Physics / Vehicles like HeadlessCombat.
// Run: bash tools/headless.sh Tests/HeadlessCar

var failures = 0
var checks = 0
func check(_ ok: Bool, _ msg: String) {
    checks += 1
    if !ok { failures += 1; print("FAIL:", msg) }
}
func note(_ s: String) { print("   ", s) }

let dt: Float = 1 / 30
func fmt(_ v: Float) -> String { String(format: "%.2f", v) }

func newWorld(guards: Int = 2, humans: Set<Int> = []) -> World {
    var infos: [PlayerInfo] = []
    for i in 0..<guards { infos.append(PlayerInfo(slot: i, name: "G\(i)", look: Look(), peer: "", ready: true, bot: !humans.contains(i))) }
    let w = World(mall: Mall.shared, players: infos, seed: 7, shift: 1)
    Players.setup(w)
    Vehicles.setup(w)
    return w
}
var pending: [PlayerAction] = []
func tick(_ w: World, _ n: Int = 1, inputs: [Int: PlayerInput] = [:]) {
    for _ in 0..<n {
        w.time += Double(dt)
        w.tick &+= 1
        Players.applyInputs(w, inputs: inputs, dt: dt)
        Players.applyActions(w, actions: pending)
        pending.removeAll()
        Combat.tick(w, dt: dt)
        Physics.tick(w, dt: dt)
        Vehicles.tick(w, dt: dt)
        for c in w.chars { c.poseT += dt; c.actT += dt }
        w.sweep()
    }
}
func secs(_ w: World, _ s: Float, inputs: [Int: PlayerInput] = [:]) { tick(w, Int(s / dt + 0.5), inputs: inputs) }
func place(_ c: Char, _ p: V3, yaw: Float = 0) {
    c.pos = p; c.level = 0; c.yaw = yaw; c.vel = .zero; c.grounded = true
}
func press(_ w: World, _ g: Char, _ kind: ActionKind, ctx: ContextKind = .none, target: UInt16 = 0) {
    pending.append(PlayerAction(slot: UInt8(g.slot), seq: 0, kind: kind, ctx: ctx, target: target, eye: g.eye, yaw: g.yaw, pitch: g.pitch, arg: 0))
}
func count(_ w: World, _ k: EventKind) -> Int { w.events.filter { $0.kind == k }.count }
func car(_ w: World) -> Vehicle { Vehicles.patrolCar(w)! }
/// A car-local point (x right, z back) next to the car -> world.
func beside(_ v: Vehicle, _ l: V2) -> V3 { let p = MallCar.toWorld(V2(v.pos.x, v.pos.z), yaw: v.yaw, local: l); return V3(p.x, 0, p.y) }

/// Free-ground dynamics run (no collisions).
func run(_ v: inout VehicleState, _ inp: CarInput, _ s: Float) { for _ in 0..<Int(s / dt + 0.5) { VehicleDrive.stepCar(&v, input: inp, dt: dt, mall: nil) } }
func fresh(_ speed: Float = 0) -> VehicleState { var v = VehicleState(kind: .patrolCar, pos: .zero, yaw: 0, level: 0); v.speed = speed; return v }
/// Settles a steady turn and returns (radius, skid).
func circle(speed: Float, steer: Float, handbrake: Bool = false) -> (Float, Bool) {
    var v = fresh(speed)
    var skid = false
    for _ in 0..<150 {
        VehicleDrive.stepCar(&v, input: CarInput(gas: 0, steer: steer, handbrake: handbrake), dt: dt, mall: nil)
        v.speed = speed            // cruise control: hold the speed, measure the path
        skid = skid || v.skid
    }
    return (abs(v.speed) / max(1e-3, abs(v.yawRate)), skid)
}

// ---------------------------------------------------------------------------------------------------------------
print("== 1. engine + brakes (free ground)")
do {
    var v = fresh()
    var t: Float = 0, t60: Float = -1
    var top: Float = 0
    while t < 20 {
        VehicleDrive.stepCar(&v, input: CarInput(gas: 1), dt: dt, mall: nil)
        t += dt
        top = max(top, v.speed)
        if t60 < 0 && v.speed >= 21.5 { t60 = t }
    }
    note("0 -> 21.5 m/s in \(fmt(t60)) s, top \(fmt(top)) m/s")
    check(t60 > 3 && t60 < 8, "0-22 m/s takes 3-8 s (\(t60))")
    check(top <= Tune.carTopSpeed + 0.01 && top > 21.5, "top speed ~22 m/s (\(top))")
    // braking from top speed
    let z0 = v.pos.z
    var stopT: Float = 0
    while v.speed > 0.3 && stopT < 10 { VehicleDrive.stepCar(&v, input: CarInput(brake: 1), dt: dt, mall: nil); stopT += dt }
    let dist = abs(v.pos.z - z0)
    note("22 -> 0 in \(fmt(stopT)) s over \(fmt(dist)) m")
    check(dist > 12 && dist < 26, "braking distance from 22 m/s 12-26 m (\(dist))")
    // keep holding brake at a standstill = reverse (capped)
    run(&v, CarInput(brake: 1), 4)
    check(v.speed < -4 && v.speed >= -Tune.carReverseSpeed - 0.01, "brake at a stop reverses, capped (\(v.speed))")
    // gas while rolling backwards brakes first
    run(&v, CarInput(gas: 1), 0.3)
    check(v.speed > -Tune.carReverseSpeed + 1 , "gas while reversing slows it (\(v.speed))")
    // coasting slows down
    var c = fresh(15)
    run(&c, CarInput(), 3)
    check(c.speed < 12 && c.speed > 5, "coasting loses speed gently (\(c.speed))")
    // parked: brakes to a stop, never reverses
    var pk = fresh(6)
    run(&pk, CarInput(park: true), 3)
    check(abs(pk.speed) < 0.01, "parked car stops (\(pk.speed))")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 2. steering + tires")
do {
    let (rLow, skidLow) = circle(speed: 5, steer: 1)
    let (rHigh, skidHigh) = circle(speed: 20, steer: 1)
    note("turn radius: \(fmt(rLow)) m at 5 m/s, \(fmt(rHigh)) m at 20 m/s (skid \(skidHigh))")
    check(rLow > 3.5 && rLow < 7.5, "tight turn at low speed (\(rLow) m)")
    check(rHigh > rLow * 3, "much wider at speed: less lock + grip limit (\(rHigh) m)")
    check(!skidLow, "no skid in a slow turn")
    check(20 * 20 / rHigh < Tune.carGrip * 1.25, "lateral accel stays near the grip limit (\(20 * 20 / rHigh))")
    // right = yaw decreasing
    var v = fresh(8)
    run(&v, CarInput(gas: 0.3, steer: 1), 0.5)
    check(v.yaw < -0.1, "steer + turns right (yaw \(v.yaw))")
    var l = fresh(8)
    run(&l, CarInput(gas: 0.3, steer: -1), 0.5)
    check(l.yaw > 0.1, "steer - turns left (yaw \(l.yaw))")
    // handbrake: the rear steps out (more rotation), screech
    var a = fresh(15), b = fresh(15)
    var skid = false
    for _ in 0..<30 {
        VehicleDrive.stepCar(&a, input: CarInput(gas: 0.4, steer: 0.5), dt: dt, mall: nil)
        VehicleDrive.stepCar(&b, input: CarInput(gas: 0.4, steer: 0.5, handbrake: true), dt: dt, mall: nil)
        skid = skid || b.skid
    }
    note("handbrake: yaw \(fmt(b.yaw)) vs \(fmt(a.yaw)) without, slip \(fmt(b.slip)), speed \(fmt(b.speed))")
    check(skid, "handbrake slide sets skid")
    check(abs(b.yaw) > abs(a.yaw) * 1.15, "handbrake rotates the car more (drift) (\(b.yaw) vs \(a.yaw))")
    check(b.speed < a.speed, "handbrake scrubs speed")
    // releasing: the assist straightens it out (no endless spin)
    run(&b, CarInput(gas: 0.5), 3)
    check(abs(b.yawRate) < 0.3 && abs(b.lat) < 2, "recovers after the slide (r \(b.yawRate), lat \(b.lat))")
    // garbage in -> sane out
    var n = fresh(10)
    n.lat = .nan
    VehicleDrive.stepCar(&n, input: CarInput(gas: 1), dt: dt, mall: nil)
    check(n.pos.x.isFinite && n.speed.isFinite && n.lat.isFinite, "NaN state recovers")
    check(VehicleDrive.wheelAngle(steer: 1, speed: 22) < VehicleDrive.wheelAngle(steer: 1, speed: 0) * 0.5, "less lock at speed")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 3. parking spots + the building is blocked from every side (all maps)")
for kind in MapKind.allCases {
    Mall.use(kind)
    let m = Mall.shared
    let spots = MallCar.patrolCarSpots(m)
    check(spots.count == 1, "\(kind): one patrol car spot")
    guard let s = spots.first else { continue }
    let p = V2(s.pos.x, s.pos.z)
    check(MallCar.fits(m, p, yaw: s.yaw), "\(kind): spot fits in the lot")
    let guardSpawn = m.guardSpawns.first.map { V2($0.pos.x, $0.pos.z) } ?? p
    note("\(kind): car at \(fmt(p.x)), \(fmt(p.y)) yaw \(fmt(s.yaw)), \(fmt(simd_length(p - guardSpawn))) m from the guard spawn")
    check(simd_length(p - guardSpawn) < 45, "\(kind): parked near the security office (\(simd_length(p - guardSpawn)) m)")
    check(m.vehicleSpawns.contains { $0.kind == .patrolCar }, "\(kind): Mall.init adds the spawn")
    // drive straight at the building from each side, full gas for 6 s
    let b = m.building
    let mid = b.center
    let starts: [(V2, Float)] = [(V2(b.minX - 14, mid.y), -.pi / 2), (V2(b.maxX + 14, mid.y), .pi / 2),
                                 (V2(mid.x, b.minZ - 14), .pi), (V2(mid.x, b.maxZ + 14), 0),
                                 (V2(b.minX - 10, b.minZ - 10), yawOf(mid - V2(b.minX - 10, b.minZ - 10)))]
    for (i, st) in starts.enumerated() {
        var v = VehicleState(kind: .patrolCar, pos: V3(st.0.x, 0, st.0.y), yaw: st.1, level: 0)
        guard MallCar.fits(m, st.0, yaw: st.1) else { continue }
        var inside = false
        for k in 0..<180 {
            VehicleDrive.stepCar(&v, input: CarInput(gas: 1, steer: k > 90 ? 0.3 : 0), dt: dt, mall: m)
            let (cf, cr) = MallCar.circles(V2(v.pos.x, v.pos.z), yaw: v.yaw)
            if b.inflated(0.2).contains(cf) || b.inflated(0.2).contains(cr) || b.contains(V2(v.pos.x, v.pos.z)) { inside = true }
        }
        check(!inside, "\(kind): side \(i) never drives into the building (\(v.pos))")
        check(m.site.contains(V2(v.pos.x, v.pos.z)), "\(kind): side \(i) stays on the site")
    }
    // the site edge
    var e = VehicleState(kind: .patrolCar, pos: V3(m.site.minX + 8, 0, mid.y < m.site.maxZ - 10 ? mid.y : m.site.maxZ - 10), yaw: .pi / 2, level: 0)
    if MallCar.fits(m, V2(e.pos.x, e.pos.z), yaw: e.yaw) {
        for _ in 0..<120 { VehicleDrive.stepCar(&e, input: CarInput(gas: 1), dt: dt, mall: m) }
        check(e.pos.x > m.site.minX + Tune.carRadius - 0.05, "\(kind): stops at the site edge (\(e.pos.x))")
    }
    // the cruise loop is clear
    let route = MallCar.cruiseRoute(m)
    check(route.count == 8, "\(kind): cruise loop around the building")
}
Mall.use(.mall)

// ---------------------------------------------------------------------------------------------------------------
print("== 4. seats: 4 in, the 5th refused; doors + exit spots")
do {
    let w = newWorld(guards: 4)
    let v = car(w)
    let gs = (0..<4).map { w.guardChar(slot: $0)! }
    // walk up to the driver door: DRIVE
    place(gs[0], beside(v, MallCar.doors[0]))
    press(w, gs[0], .context, ctx: .ride, target: UInt16(v.id)); tick(w)
    check(v.driver == gs[0].id && gs[0].pose == .ride && gs[0].veh == v.id, "first one in drives")
    check(gs[0].act == .enterCar && count(w, .carDoor) >= 1, "enterCar act + door event")
    // the others from the passenger + back doors
    for i in 1..<4 {
        place(gs[i], beside(v, MallCar.doors[i]))
        press(w, gs[i], .context, ctx: .ride, target: UInt16(v.id)); tick(w)
        check(gs[i].veh == v.id, "guard \(i) rides")
        check(Vehicles.seat(v, gs[i].id) == i, "guard \(i) takes the seat by their door (\(Vehicles.seat(v, gs[i].id)))")
    }
    check(v.riders.count == 3, "3 passengers")
    let extra = w.spawn(.shopper, at: beside(v, MallCar.doors[3]), level: 0)
    Vehicles.enter(w, extra, v)
    check(extra.veh == 0, "5th person refused")
    secs(w, 1)
    check(gs[0].act == .drive, "driver act -> drive after the door (\(gs[0].act))")
    // seated at the right seats, moving with the car
    for i in 0..<4 {
        let want = MallCar.seatWorld(v.pos, yaw: v.yaw, seat: i)
        check(simd_length(gs[i].pos - want) < 0.01, "guard \(i) sits in seat \(i)")
    }
    // the front passenger gets out: the back seats keep their seats
    press(w, gs[1], .context, ctx: .getOff, target: UInt16(v.id)); tick(w)
    check(gs[1].veh == 0 && gs[1].pose == .stand, "passenger out")
    let l1 = MallCar.toLocal(V2(v.pos.x, v.pos.z), yaw: v.yaw, world: V2(gs[1].pos.x, gs[1].pos.z))
    check(l1.x > Tune.carHalfWidth, "front passenger exits on the right (\(l1))")
    check(MallCar.bodyDistance(V2(v.pos.x, v.pos.z), yaw: v.yaw, to: V2(gs[1].pos.x, gs[1].pos.z)) > 0.2, "standing clear of the body")
    check(Vehicles.seat(v, gs[2].id) == 2 && Vehicles.seat(v, gs[3].id) == 3, "back seats unchanged (zeros keep seats)")
    // someone new takes the free front seat
    Vehicles.enter(w, extra, v)
    check(Vehicles.seat(v, extra.id) == 1, "free seat 1 reused (\(Vehicles.seat(v, extra.id)))")
    // driver out on the left
    press(w, gs[0], .context, ctx: .getOff, target: UInt16(v.id)); tick(w)
    let l0 = MallCar.toLocal(V2(v.pos.x, v.pos.z), yaw: v.yaw, world: V2(gs[0].pos.x, gs[0].pos.z))
    check(gs[0].pose == .stand && v.driver == 0 && l0.x < -Tune.carHalfWidth, "driver exits on the left (\(l0))")
    check(gs[0].act == .exitCar, "exitCar act")
    secs(w, 1)
    check(gs[0].act == .none, "exit act ends")
    check(!w.mall.building.contains(V2(gs[0].pos.x, gs[0].pos.z)), "exit spot outside the building")
    // a passenger can't drive away; the next DRIVE press puts a guard in the driver seat
    place(gs[1], beside(v, MallCar.doors[0]))
    press(w, gs[1], .context, ctx: .ride, target: UInt16(v.id)); tick(w)
    check(v.driver == gs[1].id, "free driver seat taken again")
    // knocked down / held people can't get in
    let w2 = newWorld(guards: 1)
    let g2 = w2.guardChar(slot: 0)!
    place(g2, beside(car(w2), MallCar.doors[0]))
    Combat.knockDown(w2, g2, by: nil, impulse: .zero, time: 3)
    Vehicles.enter(w2, g2, car(w2))
    check(g2.veh == 0, "downed guard can't get in")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 5. siren: only the driver; flags")
do {
    let w = newWorld(guards: 2)
    let v = car(w)
    let d = w.guardChar(slot: 0)!, p = w.guardChar(slot: 1)!
    Vehicles.enter(w, d, v); Vehicles.enter(w, p, v)
    press(w, p, .siren); tick(w)
    check(!v.flags.contains(.siren), "a passenger can't hit the siren")
    press(w, d, .siren); tick(w)
    check(v.flags.contains(.siren) && v.flags.contains(.lights) && count(w, .siren) == 1, "driver: siren + light bar on")
    press(w, d, .siren); tick(w)
    check(!v.flags.contains(.siren) && !v.flags.contains(.lights), "toggles off")
    // headlights at night with a driver
    w.team.clock = Tune.carHeadlightsAt + 5
    tick(w)
    check(v.flags.contains(.headlights), "headlights after dark")
    // horn held -> flag + one event; brake lights from the pedal
    let w3 = newWorld(guards: 1, humans: [0])
    let h = w3.guardChar(slot: 0)!
    let c3 = car(w3)
    Vehicles.enter(w3, h, c3)
    var inp = PlayerInput()
    inp.slot = 0; inp.veh = c3.id; inp.vehPos = c3.pos; inp.vehYaw = c3.yaw; inp.vehSpeed = 8; inp.held = [.brake, .horn]
    tick(w3, 1, inputs: [0: inp])
    check(c3.flags.contains(.brake) && c3.flags.contains(.horn), "brake + horn flags from held keys")
    check(count(w3, .horn) == 1, "one horn event when the horn goes down")
    inp.vehSpeed = -3; inp.held = []
    tick(w3, 1, inputs: [0: inp])
    check(c3.flags.contains(.reverse) && !c3.flags.contains(.horn), "reverse lights")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 6. host validation of a human driver")
do {
    let w = newWorld(guards: 1, humans: [0])
    let g = w.guardChar(slot: 0)!
    let v = car(w)
    Vehicles.enter(w, g, v)
    var inp = PlayerInput()
    inp.slot = 0; inp.veh = v.id; inp.vehYaw = v.yaw
    // a legit drive
    var p = v.pos
    for _ in 0..<30 { p += fwd(v.home.yaw) * (6 * dt); inp.vehPos = p; inp.vehSpeed = 6; tick(w, 1, inputs: [0: inp]) }
    check(simd_length(v.pos - p) < 0.3, "legit reports are trusted (\(simd_length(v.pos - p)))")
    // into the building wall
    let b = w.mall.building
    inp.vehPos = V3(b.minX + 2, 0, (b.minZ + b.maxZ) * 0.5); inp.vehYaw = -.pi / 2
    tick(w, 1, inputs: [0: inp])
    check(MallCar.fits(w.mall, V2(v.pos.x, v.pos.z), yaw: v.yaw), "a report inside the building is clamped to the lot (\(v.pos))")
    check(!b.contains(V2(v.pos.x, v.pos.z)), "never inside the building")
    // NaN
    inp.vehPos = V3(.nan, 0, 0)
    tick(w, 1, inputs: [0: inp])
    check(v.pos.x.isFinite && v.pos.z.isFinite, "NaN reports ignored")
    // a 60 m teleport
    let before = v.pos
    inp.vehPos = before + V3(60, 0, 0); inp.vehYaw = v.yaw
    tick(w, 1, inputs: [0: inp])
    check(simd_length(v.pos - before) < 5 || MallCar.fits(w.mall, V2(v.pos.x, v.pos.z), yaw: v.yaw), "teleports reverted or valid")
    // late packets: the same report re-applied -> the car keeps rolling (dead reckoning), no freeze
    let w2 = newWorld(guards: 1, humans: [0])
    let g2 = w2.guardChar(slot: 0)!
    let v2 = car(w2)
    Vehicles.enter(w2, g2, v2)
    var i2 = PlayerInput()
    i2.slot = 0; i2.veh = v2.id; i2.vehYaw = v2.yaw; i2.vehSpeed = 9
    var q = v2.pos
    var maxJump: Float = 0, minStep: Float = 99
    var last = v2.pos
    for k in 0..<45 {
        q += fwd(v2.home.yaw) * (9 * dt)
        if k % 3 != 1 { i2.vehPos = q }        // every 3rd tick the packet is late (re-applied old report)
        tick(w2, 1, inputs: [0: i2])
        if k > 3 {
            let step = simd_length(v2.pos - last)
            maxJump = max(maxJump, step); minStep = min(minStep, step)
        }
        last = v2.pos
    }
    note("uneven inputs: car steps \(fmt(minStep))...\(fmt(maxJump)) m per tick (ideal \(fmt(9 * dt)))")
    check(minStep > 9 * dt * 0.6 && maxJump < 9 * dt * 1.5, "host dead-reckons through late packets")
    // a new driver starts fresh (no snap back to an old position)
    let w3 = newWorld(guards: 1, humans: [0])
    let g3 = w3.guardChar(slot: 0)!
    let v3 = car(w3)
    Vehicles.enter(w3, g3, v3)
    var i3 = PlayerInput()
    i3.slot = 0; i3.veh = v3.id; i3.vehYaw = v3.yaw
    var r = v3.pos
    for _ in 0..<90 { r += fwd(v3.home.yaw) * (8 * dt); i3.vehPos = r; tick(w3, 1, inputs: [0: i3]) }
    Vehicles.exit(w3, g3)
    v3.pos = v3.home.pos; v3.yaw = v3.home.yaw; v3.speed = 0       // the shift reset puts it back home
    tick(w3)
    place(g3, beside(v3, MallCar.doors[0]))
    Vehicles.enter(w3, g3, v3)
    i3.vehPos = v3.home.pos; i3.vehYaw = v3.home.yaw; i3.vehSpeed = 0
    tick(w3, 2, inputs: [0: i3])
    check(simd_length(v3.pos - v3.home.pos) < 0.5, "a new driver at home stays home (\(v3.pos))")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 7. run-overs: knockdown + complaint; kids bumped; the monster gets shoved")
do {
    let w = newWorld(guards: 1, humans: [0])
    let g = w.guardChar(slot: 0)!
    let v = car(w)
    Vehicles.enter(w, g, v)
    secs(w, 0.2)
    let f = fwd(v.yaw)
    let sh = w.spawn(.shopper, at: v.pos + f * 9, level: 0)
    let kid = w.spawn(.kid, at: v.pos + f * 13 + V3(f.z, 0, -f.x) * 0.6, level: 0)
    let before = w.combat.complaintsFiled
    var inp = PlayerInput()
    inp.slot = 0; inp.veh = v.id; inp.vehYaw = v.yaw; inp.vehSpeed = 10
    var p = v.pos
    for _ in 0..<40 { p += f * (10 * dt); inp.vehPos = p; tick(w, 1, inputs: [0: inp]) }
    check(sh.pose == .down || sh.pose == .getUp, "shopper run over (\(sh.pose))")
    check(count(w, .runOver) >= 1 && w.stats[0].runOvers >= 1, "runOver event + stat")
    check(w.combat.complaintsFiled > before, "complaint for an innocent")
    check(kid.pose != .down, "kid bumped, not flattened (\(kid.pose))")
    // the monster: shoved back + staggered, the car loses its speed
    let w2 = newWorld(guards: 1)
    let b = w2.guardChar(slot: 0)!
    let v2 = car(w2)
    Vehicles.enter(w2, b, v2)
    let f2 = fwd(v2.yaw)
    let mon = w2.spawn(.monster, at: v2.pos + f2 * 4.2, level: 0)
    v2.speed = 12
    v2.car.botT = 1; v2.car.botTarget = v2.pos + f2 * 40
    tick(w2, 8)
    check(mon.pose != .down, "monster isn't knocked down (\(mon.pose))")
    check(simd_dot(mon.vel, f2) > 3 || count(w2, .monsterHit) >= 1, "monster shoved back (vel \(mon.vel))")
    check(abs(v2.speed) < 8, "the car stops hard on the monster (\(v2.speed))")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 8. bot driving: botDrive orders, parking, direct steering, the demo cruise loop (+ skids, tire marks)")
do {
    let w = newWorld(guards: 2)
    let b = w.guardChar(slot: 1)!
    let v = car(w)
    Vehicles.enter(w, b, v)
    let m = w.mall
    // an order 45 m away along the lot
    let route = MallCar.cruiseRoute(m)
    let target = route.min { simd_length($0 - V2(v.pos.x, v.pos.z) - V2(30, 30)) < simd_length($1 - V2(v.pos.x, v.pos.z) - V2(30, 30)) } ?? V2(v.pos.x, v.pos.z)
    var arrived = false
    var everInside = false
    for _ in 0..<(30 * 25) {
        if Vehicles.botDrive(w, v, to: V3(target.x, 0, target.y), dt: dt) { arrived = true; break }
        tick(w)
        if m.building.contains(V2(v.pos.x, v.pos.z)) { everInside = true }
    }
    note("botDrive to \(target): arrived \(arrived), car at \(v.pos)")
    check(arrived, "botDrive reaches its target")
    check(!everInside, "bot never drives into the building")
    check(v.flags.contains(.siren), "escape order: lights + siren")
    // the order lapses: the car stops and waits
    secs(w, 4)
    let parked = v.pos
    secs(w, 2)
    check(abs(v.speed) < 0.1 && simd_length(v.pos - parked) < 0.2, "no order: parks (\(v.speed) m/s)")
    // some other codesteers it directly (GuardBots writes v.speed / v.yaw / v.steer every tick): along
    // the clear cruise loop from a straight stretch (a blind circle around the building ran into the parked-car rows)
    v.pos = V3(route[0].x + 10, 0, route[0].y)
    v.yaw = yawOf(route[1] - route[0])
    v.steer = 0
    var way = 1
    var ext: Float = 0
    var lastE = v.pos
    var steps: [Float] = []
    for k in 0..<(30 * 6) {
        if simd_length(route[way] - V2(v.pos.x, v.pos.z)) < 9 { way = (way + 1) % route.count }
        let want = yawOf(route[way] - V2(v.pos.x, v.pos.z))
        v.steer = clampf(wrapAngle(want - v.yaw), -0.6, 0.6)
        v.yaw = wrapAngle(v.yaw + v.steer * 1.6 * dt)
        v.speed = approach(v.speed, 10, 6.5 * dt)
        tick(w)
        let st = simd_length(v.pos - lastE)
        ext += st; lastE = v.pos
        if k > 60 { steps.append(st) }
        if m.building.contains(V2(v.pos.x, v.pos.z)) { everInside = true }
    }
    note("external driver: \(fmt(ext)) m in 6 s at \(fmt(v.speed)) m/s")
    check(ext > 35, "a directly-steered bot car moves at v.speed (\(ext) m)")
    check((steps.max() ?? 0) < 10 * dt * 2.2, "no jumps while steered directly (\((steps.max() ?? 0)) m)")
    check(!everInside && m.site.contains(V2(v.pos.x, v.pos.z)), "directly-steered car stays in the lot (\(v.pos))")
    // nobody touches it any more: it stops instead of rolling forever
    secs(w, 4)
    check(abs(v.speed) < 0.5, "then it stops (\(v.speed))")
    // -drive demo: cruises the loop
    v.car.demo = true
    var dist: Float = 0
    var last = v.pos
    var skids = 0
    for _ in 0..<(30 * 30) {
        tick(w)
        dist += simd_length(v.pos - last); last = v.pos
        if m.building.contains(V2(v.pos.x, v.pos.z)) { everInside = true }
        if v.flags.contains(.skid) { skids += 1 }
    }
    note("cruise: \(fmt(dist)) m in 30 s, skid ticks \(skids)")
    check(dist > 150, "demo cruises around the lot (\(dist) m)")
    check(!everInside, "cruise stays out of the building")
    check(b.pose == .ride && b.veh == v.id, "the bot stays in")
    // demo drift: tire marks + the skid event
    var marks = 0
    for _ in 0..<(30 * 40) {
        tick(w)
        marks = max(marks, w.decals.filter { $0.kind == .tireMark }.count)
    }
    note("demo drive: \(count(w, .skid)) skid events, \(marks) tire marks")
    check(count(w, .skid) >= 1, "demo drifts make skid events")
    check(marks >= 1 && marks <= Tune.carTireMarksMax, "tire marks laid and capped (\(marks))")
    check(Vehicles.botStays(w, b), "botStays for the demo car")
    // botDrive on an empty / foot vehicle is harmless
    let sc = w.vehicles.first { $0.kind == .scooter }!
    check(!Vehicles.botDrive(w, sc, to: .zero, dt: dt), "botDrive ignores scooters")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 9. ContextFinder + OptionsVehicles")
do {
    let w = newWorld(guards: 2)
    let g = w.guardChar(slot: 0)!, g2 = w.guardChar(slot: 1)!
    let v = car(w)
    func ctx(_ c: Char) -> ContextChoice? {
        let snap = SnapshotBuilder.build(w)
        guard let me = snap.guardChar(slot: c.slot) else { return nil }
        return ContextFinder.find(snap: snap, mall: w.mall, me: me, eye: c.eye, yaw: c.yaw, pitch: c.pitch)
    }
    func opts(_ c: Char) -> [ActionOption] {
        let snap = SnapshotBuilder.build(w)
        guard let me = snap.guardChar(slot: c.slot) else { return [] }
        return ActionOptions.find(OptionInput(snap: snap, mall: w.mall, me: me, eye: c.eye, yaw: c.yaw, pitch: c.pitch))
    }
    place(g, beside(v, MallCar.doors[0]))
    check(ctx(g)?.kind == .ride && ctx(g)?.label == "DRIVE", "at the driver door: DRIVE (\(String(describing: ctx(g))))")
    check(ActionOptions.primary(opts(g))?.label == "DRIVE", "primary option DRIVE")
    place(g, beside(v, V2(-1.6, 0.9)))
    check(ctx(g)?.kind == .ride, "beside the rear door: in reach")
    place(g, beside(v, V2(0, -Tune.carHalfLength - 2.5)))
    check(ctx(g)?.kind != .ride, "3 m in front: out of reach")
    place(g, beside(v, MallCar.doors[0]))
    press(w, g, .context, ctx: .ride, target: UInt16(v.id)); tick(w)
    place(g2, beside(v, MallCar.doors[2]))
    check(ctx(g2)?.label == "RIDE", "driver taken: RIDE")
    let o = opts(g)
    check(ActionOptions.primary(o)?.label == "EXIT", "driver primary = EXIT (\(String(describing: ActionOptions.primary(o)?.label)))")
    let pad = ActionOptions.group(o, .drive)
    check(pad.count == 5, "drive pad: GAS BRAKE DRIFT SIREN HORN (\(pad.map { $0.label }))")
    check(pad.contains { $0.holdKey == .gas && $0.hold } && pad.contains { $0.holdKey == .handbrake }, "pedals are hold buttons")
    let mine = o.filter { $0.slot == .primary || $0.slot == .drive }
    check(Set(mine.map { $0.key }).count == mine.count, "option keys unique (\(mine.map { $0.key }))")
    press(w, g2, .context, ctx: .ride, target: UInt16(v.id)); tick(w)
    let po = opts(g2)
    check(ActionOptions.primary(po)?.label == "EXIT" && ActionOptions.group(po, .drive).isEmpty, "passenger: EXIT, no pedals")
    // the host refuses a far RIDE press
    let w2 = newWorld(guards: 1)
    let h = w2.guardChar(slot: 0)!
    place(h, beside(car(w2), V2(0, -Tune.carHalfLength - 4)))
    press(w2, h, .context, ctx: .ride, target: UInt16(car(w2).id)); tick(w2)
    check(h.veh == 0, "host refuses RIDE from 4 m away")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 10. passenger smoothing (VehSmooth)")
do {
    // the snapshot car advances unevenly (0, 2, 1 steps per frame at 60 fps); the smoothed one should glide
    var s = VehSmooth()
    var raw = V3(0, 0, 0)
    var lastS = V3.zero
    var steps: [Float] = []
    let speed: Float = 15
    let fdt: Float = 1 / 60
    for k in 0..<240 {
        let pattern: [Float] = [0, 2, 1, 1, 0, 2]
        raw += V3(0, 0, -1) * speed * fdt * pattern[k % pattern.count]
        let r = s.step(target: raw, yaw: 0, speed: speed, dt: fdt)
        if k > 30 { steps.append(simd_length(r.pos - lastS)) }
        lastS = r.pos
    }
    let mean = steps.reduce(0, +) / Float(steps.count)
    let dev = sqrt(steps.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(steps.count))
    note("smoothed step \(fmt(mean * 100)) cm +- \(fmt(dev * 100)) cm (raw jumps 0 / \(fmt(speed * fdt * 200)) cm)")
    check(abs(mean - speed * fdt) < 0.03 && dev < speed * fdt * 0.35, "smooth steady motion")
    check(simd_length(lastS - raw) < 1.0, "stays with the snapshot (\(simd_length(lastS - raw)) m)")
    // a big jump (respawn) snaps
    let r = s.step(target: V3(50, 0, 50), yaw: 1, speed: 0, dt: fdt)
    check(simd_length(r.pos - V3(50, 0, 50)) < 0.01, "teleports snap")
    // carry: riders follow a moved car exactly onto their seats
    var snap = WorldSnapshot()
    var vs = VehSnap(); vs.id = 3; vs.kind = .patrolCar; vs.pos = V3(10, 0, 0); vs.yaw = 0; vs.driver = 1; vs.riders = [0, 2]
    snap.vehs = [vs]
    var a = CharSnap(); a.id = 1; a.veh = 3; a.pose = .ride; a.pos = vs.pos
    var bb = CharSnap(); bb.id = 2; bb.veh = 3; bb.pose = .ride; bb.pos = MallCar.seatWorld(vs.pos, yaw: 0, seat: 2)
    snap.chars = [a, bb]
    VehFollow.carry(&snap, j: 0, to: V3(14, 0, -3), yaw: 0.5, myId: 1)
    check(simd_length(snap.chars[0].pos - MallCar.seatWorld(V3(14, 0, -3), yaw: 0.5, seat: 0)) < 1e-3, "my body sits in the driver seat")
    check(simd_length(snap.chars[1].pos - MallCar.seatWorld(V3(14, 0, -3), yaw: 0.5, seat: 2)) < 1e-3, "rider moved to seat 2")
    check(abs(snap.chars[1].yaw - 0.5) < 1e-3 && snap.vehs[0].pos == V3(14, 0, -3), "car + rider yaw")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 11. -drive style setup: a bot in the driver seat drives the lot for a minute")
for kind in MapKind.allCases {
    Mall.use(kind)
    let w = newWorld(guards: 2)
    let v = car(w)
    let g = w.guardChar(slot: 0)!
    Vehicles.enter(w, g, v)
    v.car.demo = true
    var dist: Float = 0, inside = false, outSite = false
    var last = v.pos
    for _ in 0..<(30 * 60) {
        tick(w)
        dist += simd_length(v.pos - last); last = v.pos
        if !MallCar.fits(w.mall, V2(v.pos.x, v.pos.z), yaw: v.yaw) && w.mall.building.inflated(0.3).contains(V2(v.pos.x, v.pos.z)) { inside = true }
        if !w.mall.site.contains(V2(v.pos.x, v.pos.z)) { outSite = true }
    }
    note("\(kind): demo drove \(fmt(dist)) m in 60 s, \(count(w, .skid)) skids")
    check(dist > 300, "\(kind): the demo car keeps moving (\(dist) m)")
    check(!inside && !outSite, "\(kind): demo stays in the lot")
}
Mall.use(.mall)

print(failures == 0 ? "ALL \(checks) CHECKS PASSED" : "\(failures) of \(checks) CHECKS FAILED")
exit(failures == 0 ? 0 : 1)
