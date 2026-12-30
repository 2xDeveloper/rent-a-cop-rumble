import Foundation
import simd

// Combat test: combat, ragdoll physics, vehicles, context finder, moves (strikes, block / parry, grapples, sprint tackle,
// X2 taser, pistol, the monster, the option fan, bots fighting with the new moves). Runs Players/Combat/Physics/Vehicles
// in the same order as Simulation.tick, WITHOUT the AI/incidents/shift systems. Guards are SUPERVISORS unless a section
// says otherwise (no newbie fumbles).

var failures = 0
var checks = 0
func check(_ ok: Bool, _ msg: String) {
    checks += 1
    if !ok { failures += 1; print("FAIL:", msg) }
}

let dt: Float = 1 / 30
let mall = Mall.shared

func newWorld(guards: Int = 2, humans: Set<Int> = [], role: GuardRole = .supervisor) -> World {
    var infos: [PlayerInfo] = []
    for i in 0..<guards {
        infos.append(PlayerInfo(slot: i, name: "G\(i)", look: Look(), peer: "", ready: true, bot: !humans.contains(i),
                                character: GuardCharacter(rawValue: UInt8(i % 4)) ?? .terry, role: role))
    }
    let w = World(mall: mall, players: infos, seed: 7, shift: 1)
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
        Players.applyActions(w, actions: pending + w.aiw.botActions)
        pending.removeAll()
        w.aiw.botActions.removeAll()
        Combat.tick(w, dt: dt)
        Physics.tick(w, dt: dt)
        Vehicles.tick(w, dt: dt)
        for c in w.chars { c.poseT += dt; c.actT += dt }
        w.sweep()
    }
}
func secs(_ w: World, _ s: Float, inputs: [Int: PlayerInput] = [:]) { tick(w, Int(s / dt + 0.5), inputs: inputs) }

func place(_ c: Char, _ x: Float, _ y: Float, _ z: Float, yaw: Float = 0) {
    c.pos = V3(x, y, z); c.level = Combat.levelAt(y); c.yaw = yaw; c.vel = .zero; c.grounded = true
}
func press(_ w: World, _ g: Char, _ kind: ActionKind, ctx: ContextKind = .none, target: UInt16 = 0) {
    pending.append(PlayerAction(slot: UInt8(g.slot), seq: 0, kind: kind, ctx: ctx, target: target, eye: g.eye, yaw: g.yaw, pitch: g.pitch, arg: 0))
}
func count(_ w: World, _ k: EventKind) -> Int { w.events.filter { $0.kind == k }.count }
func spawn(_ w: World, _ a: Archetype, _ x: Float, _ y: Float, _ z: Float, yaw: Float = 0) -> Char {
    let c = w.spawn(a, at: V3(x, y, z), level: Combat.levelAt(y), yaw: yaw)
    return c
}
// helpers
func aimAt(_ g: Char, _ t: Char, h: Float = 1.2) {
    let dv = t.pos + V3(0, h, 0) - g.eye
    g.yaw = yawOf(V2(dv.x, dv.z))
    g.pitch = atan2(dv.y, max(0.2, simd_length(V2(dv.x, dv.z))))
}
func face(_ a: Char, _ b: Char) { a.yaw = yawOf(V2(b.pos.x - a.pos.x, b.pos.z - a.pos.z)); a.pitch = 0 }
func move(_ w: World, _ g: Char, _ m: MoveKind, _ t: Char? = nil) {
    pending.append(PlayerAction(slot: UInt8(g.slot), seq: 0, kind: .move, ctx: .none, target: t?.id ?? 0, eye: g.eye, yaw: g.yaw, pitch: g.pitch, arg: Int16(m.rawValue)))
}
func act(_ w: World, _ g: Char, _ kind: ActionKind, arg: Int16 = 0, target: UInt16 = 0) {
    pending.append(PlayerAction(slot: UInt8(g.slot), seq: 0, kind: kind, ctx: .none, target: target, eye: g.eye, yaw: g.yaw, pitch: g.pitch, arg: arg))
}
func strikes(_ w: World, _ r: StrikeResult) -> Int {
    w.events.filter { $0.kind == .strike && $0.b != 0 && UInt8(truncatingIfNeeded: ($0.value >> 8) & 0xFF) == r.rawValue }.count
}

// ---------------------------------------------------------------------------------------------------------------
print("== 1. three punches knock a shopper down, complaint filed")
do {
    let w = newWorld()
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 2)                     // facing north (-z)
    let s = spawn(w, .shopper, -30, 0, 0.8)
    for _ in 0..<3 { press(w, g, .punch); secs(w, 0.35) }
    check(s.pose == .down || s.pose == .getUp, "3 punches -> shopper down (pose \(s.pose))")
    check(w.combat.complaintsFiled >= 1, "complaint filed (\(w.combat.complaintsFiled))")
    check(w.stats[0].punches == 3, "punch stat == 3 (\(w.stats[0].punches))")
    check(count(w, .knockdown) == 1, "one knockdown event (\(count(w, .knockdown)))")
    secs(w, 4.5)
    check(s.pose == .stand, "shopper got back up (\(s.pose))")
    // kids: boop only
    let k = spawn(w, .kid, -30, 0, 0.8)
    let before = w.combat.complaintsFiled
    for _ in 0..<5 { press(w, g, .punch); secs(w, 0.35) }
    check(k.pose == .stand || k.pose == .stagger, "kid is never knocked down (\(k.pose))")
    check(w.combat.complaintsFiled == before, "no complaint for booping a kid")
    // slap spins
    let s2 = spawn(w, .shopper, -30, 0, 0.9)
    place(k, -20, 0, 0)
    press(w, g, .slap); secs(w, 0.1)
    check(s2.pose == .stagger && s2.act == .spin, "slap staggers + spins (\(s2.pose), \(s2.act))")
    // clean hit on a running thief
    let th = spawn(w, .thief, -30, 0, 0.9); th.flags.insert(.fleeing); th.speed = 5
    secs(w, 0.6)
    press(w, g, .punch); secs(w, 0.1)
    check(th.pose == .down, "one punch drops a running thief (\(th.pose))")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 2. taser (legacy TASER button = X2 probes): lockup -> down -> up; cartridges; friendly fire; kids skipped")
do {
    let w = newWorld()
    let g = w.guardChar(slot: 0)!, g2 = w.guardChar(slot: 1)!
    place(g, -30, 0, 2)
    place(g2, -45, 0, 6)
    let th = spawn(w, .thief, -30, 0, -3.5)
    aimAt(g, th)
    press(w, g, .taser); secs(w, 0.25)
    check(th.pose == .tased, "taser hit -> tased (\(th.pose))")
    check(count(w, .taserProbe) == 2 && count(w, .tased) == 1, "2 taserProbe + tased events (\(count(w, .taserProbe)), \(count(w, .tased)))")
    check(g.cb.taserAmmo == Tune.taserCartridges - 1, "one cartridge used (\(g.cb.taserAmmo))")
    check(g.weapon == .taser, "the TASER button draws the taser")
    secs(w, Tune.taserCycleTime)
    check(th.pose == .down, "5 s cycle -> down (\(th.pose))")
    secs(w, Tune.taserAfterDown + Tune.getUpTime + 0.6)
    check(th.pose == .stand, "back on feet (\(th.pose))")
    // friendly fire: tase the other guard
    th.remove = true; tick(w)
    place(g, -30, 0, 2, yaw: 0)
    place(g2, -30, 0, -4)
    g.cb.taserAmmo = 2; g.cb.taserCD = 0
    aimAt(g, g2)
    press(w, g, .taser); secs(w, 0.25)
    check(g2.pose == .tased, "coworker tased (\(g2.pose))")
    check(w.stats[0].friendlyTases == 1, "friendlyTases stat")
    check(count(w, .friendlyFire) >= 1, "friendlyFire event")
    check(w.stats[1].tasedTaken == 1, "tasedTaken stat")
    // kids are skipped by the probes
    let kid = spawn(w, .kid, -30, 0, -3)
    place(g2, -10, 0, 8)
    Weapons.wiresOff(w, g)
    secs(w, 3); g.cb.taserCD = 0; g.cb.taserAmmo = 2
    aimAt(g, kid, h: 0.7)
    press(w, g, .taser); secs(w, 0.25)
    check(kid.pose == .stand, "kid not tased (\(kid.pose))")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 3. grab + throw a thief over the L2 railing -> lands on L1")
do {
    let w = newWorld()
    let g = w.guardChar(slot: 0)!
    place(g, 0, 6, -6.5, yaw: .pi)          // L2 north walkway facing south (the void is z in [-4, 4])
    let th = spawn(w, .thief, 0, 6, -5.6)
    th.flags.insert(.suspect)
    press(w, g, .grab); secs(w, 0.1)
    check(g.hold == th.id && th.heldBy == g.id && th.pose == .held, "grabbed (\(th.pose))")
    secs(w, 0.5)
    check(th.pose == .held, "held bodies keep dangling")
    check(simd_length(V2(th.pos.x - g.pos.x, th.pos.z - g.pos.z)) < 1.0, "held body is in front of the holder")
    press(w, g, .grab); secs(w, 0.05)
    check(g.hold == 0 && th.heldBy == 0, "second press releases")
    check(count(w, .yeet) == 1, "yeet event")
    var maxY: Float = 0
    for _ in 0..<150 { tick(w); maxY = max(maxY, th.pos.y); if th.pose != .down { break } }
    check(maxY > 6.9, "flew above the railing (max y \(maxY))")
    secs(w, 0.5)
    check(th.level == 0 && th.pos.y < 0.2, "landed on L1 (level \(th.level), y \(th.pos.y))")
    let land = w.events.first { $0.kind == .land }
    check(land != nil && land!.value > 500, "land event with a big fall height (\(land?.value ?? -1) cm)")
    check(w.stats[0].yeets == 1 && w.stats[0].railingYeets == 1, "yeet + railing yeet stats (\(w.stats[0].yeets), \(w.stats[0].railingYeets))")
    secs(w, 8)
    check(th.pose == .stand, "thrown thief gets up eventually (\(th.pose))")

    // a punched (low) body does NOT go over the railing
    let w2 = newWorld()
    let th2 = spawn(w2, .thief, 0, 6, -6)
    Combat.knockDown(w2, th2, by: nil, impulse: V3(0, 2.6, 7))
    secs(w2, 3)
    check(th2.level == 1 && th2.pos.y > 5.9 && th2.pos.z < -3.6, "low knockdown stops at the railing (level \(th2.level), y \(th2.pos.y), z \(th2.pos.z))")
    // a hard shove into a wall doesn't tunnel out of the building
    let w3 = newWorld()
    let th3 = spawn(w3, .thief, -60, 6, 0)
    Combat.knockDown(w3, th3, by: nil, impulse: V3(-30, 3, 0))
    secs(w3, 2)
    check(th3.pos.x > -64.1, "fast body doesn't tunnel through the west glass wall (x \(th3.pos.x))")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 4. cuffs")
do {
    let w = newWorld()
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 2)
    let th = spawn(w, .thief, -30, 0, 0.8); th.flags.insert(.suspect)
    Combat.knockDown(w, th, by: nil, impulse: .zero, time: 3)
    secs(w, 0.5)
    press(w, g, .context, ctx: .cuff, target: th.id); secs(w, 0.2)
    check(g.cb.cuffTarget == th.id, "cuffing started")
    check(th.pose == .down, "suspect stays down while cuffed")
    secs(w, 1.0)
    check(th.pose == .cuffed, "cuffed (\(th.pose))")
    check(count(w, .cuff) == 1 && count(w, .cuffStart) == 1, "cuff events")
    check(w.stats[0].arrests == 1, "arrest stat")
    secs(w, 5)
    check(th.pose == .cuffed, "stays cuffed")
    // cuffing a bystander who got knocked down files a complaint
    let sh = spawn(w, .shopper, -30, 0, 0.8)
    Combat.knockDown(w, sh, by: nil, impulse: .zero, time: 3)
    secs(w, 0.5)
    let before = w.combat.complaintsFiled
    press(w, g, .context, ctx: .cuff, target: sh.id); secs(w, 1.3)
    check(sh.pose == .cuffed && w.combat.complaintsFiled == before + 1, "cuffing an innocent = complaint")
    // walking away cancels
    let th2 = spawn(w, .thief, -30, 0, 0.8); th2.flags.insert(.suspect)
    Combat.knockDown(w, th2, by: nil, impulse: .zero, time: 8)
    secs(w, 0.5)
    press(w, g, .context, ctx: .cuff, target: th2.id); secs(w, 0.3)
    place(g, -30, 0, 8)
    secs(w, 0.3)
    check(g.cb.cuffTarget == 0 && th2.pose == .down, "walking away cancels the cuff")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 5. tackle")
do {
    let w = newWorld()
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 3)
    let th = spawn(w, .thief, -30, 0, 0)
    press(w, g, .tackle); tick(w)
    check(g.pose == .dive, "diving (\(g.pose))")
    secs(w, 0.5)
    check(th.pose == .down || th.pose == .getUp, "tackled thief is down (\(th.pose))")
    check(g.pose == .down || g.pose == .getUp, "tackler eats the floor too (\(g.pose))")
    check(count(w, .tackleHit) == 1 && w.stats[0].tackles == 1, "tackleHit event + stat")
    secs(w, 3)
    check(g.pose == .stand, "tackler is back up")
    // miss: dive into nothing
    g.cb.tackleCD = 0
    place(g, -30, 0, 3)
    press(w, g, .tackle); secs(w, 0.8)
    check(g.pose == .down || g.pose == .getUp, "missed tackle still floors you")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 6. golf cart run-over")
do {
    let w = newWorld()
    let g = w.guardChar(slot: 0)!
    let cart = w.vehicles.first { $0.kind == .cart }!
    cart.pos = V3(-34, 0, 2); cart.yaw = -.pi / 2; cart.level = 0
    place(g, -34, 0, 3.5)
    press(w, g, .context, ctx: .ride, target: UInt16(cart.id)); tick(w)
    check(g.pose == .ride && cart.driver == g.id && g.veh == cart.id, "entered the cart as driver")
    // second guard rides the back
    let g2 = w.guardChar(slot: 1)!
    place(g2, -34, 0, 3.5)
    press(w, g2, .context, ctx: .ride, target: UInt16(cart.id)); tick(w)
    check(g2.pose == .ride && cart.riders == [g2.id], "second guard sits on the back")
    let sh = spawn(w, .shopper, -22, 0, 2)
    let kid = spawn(w, .kid, -24, 0, 2.2)
    cart.speed = 8
    secs(w, 1.5)
    check(sh.pose == .down || sh.pose == .getUp, "shopper run over (\(sh.pose))")
    check(count(w, .runOver) == 1, "runOver event (\(count(w, .runOver)))")
    check(kid.pose != .down, "kid bumped, not flattened (\(kid.pose))")
    check(w.stats[0].runOvers == 1, "runOvers stat")
    check(w.combat.complaintsFiled >= 1, "run over innocent -> complaint")
    check(g.pos.x > -30, "driver moved with the cart (x \(g.pos.x))")
    press(w, g, .context, ctx: .getOff, target: UInt16(cart.id)); tick(w)
    check(g.pose == .stand && g.veh == 0 && cart.driver == 0, "got off")
    cart.speed = 6
    secs(w, 2)
    check(abs(cart.speed) < 0.1, "unattended cart rolls to a stop")
    // knocked off
    press(w, g2, .context, ctx: .getOff); tick(w)
    // scooter can be tased off
    let sc = w.vehicles.first { $0.kind == .scooter }!
    sc.pos = V3(-30, 0, 5); sc.level = 0
    place(g, -30, 0, 6.5)
    press(w, g, .context, ctx: .ride, target: UInt16(sc.id)); tick(w)
    check(g.veh == sc.id, "on the scooter")
    Combat.tase(w, g, by: g2)
    check(g.veh == 0 && sc.driver == 0 && g.pose == .tased, "tase knocks you off the scooter")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 7. suplex")
do {
    let w = newWorld()
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 2)
    let th = spawn(w, .thief, -30, 0, 0.9); th.flags.insert(.suspect)
    press(w, g, .grab); secs(w, 0.1)
    check(g.hold == th.id, "holding")
    press(w, g, .suplex); secs(w, 0.2)
    check(th.pose == .down && g.pose == .down, "both on the floor (\(th.pose), \(g.pose))")
    check(count(w, .suplex) == 1 && w.stats[0].suplexes == 1, "suplex event + stat")
    check(th.pos.z > g.pos.z - 0.5, "victim flipped behind the guard")
    secs(w, 5)
    check(th.pose == .stand && g.pose == .stand, "everyone gets up")
    // suplexing an innocent files a complaint
    let sh = spawn(w, .shopper, -30, 0, 0.9)
    press(w, g, .grab); secs(w, 0.1)
    let before = w.combat.complaintsFiled
    press(w, g, .suplex); secs(w, 0.2)
    check(w.combat.complaintsFiled == before + 1, "suplexing a shopper = complaint")
    _ = sh
}

// ---------------------------------------------------------------------------------------------------------------
print("== 8. armbar -> tap out -> subdued -> cuff")
do {
    let w = newWorld()
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 2)
    let th = spawn(w, .thief, -30, 0, 0.9); th.flags.insert(.suspect)
    Combat.knockDown(w, th, by: nil, impulse: .zero, time: 2.5)
    secs(w, 0.3)
    press(w, g, .context, ctx: .armbar, target: th.id); secs(w, 0.2)
    check(g.pose == .pinning && th.pose == .pinned, "pinning/pinned (\(g.pose), \(th.pose))")
    secs(w, Tune.armbarTime + 0.2)
    check(count(w, .tapOut) == 1, "tap out event")
    check(th.flags.contains(.subdued) && th.pose == .down, "victim subdued + down (\(th.pose))")
    check(th.cb.downTime >= Tune.subduedExtra - 0.01, "stays down longer")
    check(g.pose == .getUp || g.pose == .stand, "guard gets up (\(g.pose))")
    check(w.stats[0].armbars == 1, "armbar stat")
    secs(w, 1.0)
    check(g.pose == .stand, "guard standing")
    secs(w, 3.0)
    check(th.pose == .down, "subdued victim still down after normal knock time (\(th.pose))")
    press(w, g, .context, ctx: .cuff, target: th.id); secs(w, 1.2)
    check(th.pose == .cuffed, "cuffed after the armbar (\(th.pose))")
    // cancel an armbar
    let t2 = spawn(w, .thief, -30, 0, 0.9)
    Combat.knockDown(w, t2, by: nil, impulse: .zero, time: 4)
    secs(w, 0.3)
    press(w, g, .context, ctx: .armbar, target: t2.id); secs(w, 0.3)
    press(w, g, .cancel); secs(w, 0.2)
    check(t2.pose == .down && (g.pose == .getUp || g.pose == .stand), "armbar cancelled")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 9. spills, fountain, escapes")
do {
    let w = newWorld()
    _ = w.newDecal(.spill, at: V3(-30, 0, 0), normal: V3(0, 1, 0), size: 2, amount: 1, level: 0)
    let runner = spawn(w, .shopper, -36, 0, 0)
    runner.wish = V2(6, 0)
    secs(w, 1.6)
    check(count(w, .slip) >= 1, "running over a spill -> slip event")
    check(runner.pose == .down || runner.pose == .getUp || runner.cb.slipCD > 0, "slipped")
    let walker = spawn(w, .shopper, -36, 0, 3)
    _ = w.newDecal(.spill, at: V3(-30, 0, 3), normal: V3(0, 1, 0), size: 2, amount: 1, level: 0)
    walker.wish = V2(1.3, 0)
    let n0 = count(w, .slip)
    secs(w, 6)
    check(count(w, .slip) == n0, "walking over a spill is safe")
    // fountain splash
    let f = spawn(w, .thief, 0, 4, 0)
    Combat.knockDown(w, f, by: nil, impulse: .zero, time: 1)
    secs(w, 1.0)
    check(count(w, .splash) == 1 && f.flags.contains(.wet), "fountain splash + wet (splash \(count(w, .splash)))")
    check(f.pose == .swim, "short swim (\(f.pose))")
    secs(w, 3.5)
    check(f.pose == .stand, "climbs out (\(f.pose))")
    // NPC grabbed breaks free
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 8)
    let sh = spawn(w, .shopper, -30, 0, 6.8)
    press(w, g, .grab); secs(w, 0.1)
    check(sh.pose == .held, "NPC held")
    secs(w, 4.5)
    check(sh.heldBy == 0 && g.hold == 0 && count(w, .escape) == 1, "NPC escaped after a few seconds")
    // kids are carried and set down on their feet
    let kid = spawn(w, .kid, -30, 0, 6.8)
    secs(w, 1.5)
    press(w, g, .grab); secs(w, 0.1)
    check(kid.pose == .held, "kid carried")
    press(w, g, .grab); secs(w, 0.1)
    check(kid.pose != .down && kid.heldBy == 0, "thrown kid is set down on their feet (\(kid.pose))")
    // player wiggles out
    let w2 = newWorld()
    let a = w2.guardChar(slot: 0)!, b = w2.guardChar(slot: 1)!
    place(a, -30, 0, 2); place(b, -30, 0, 0.9)
    press(w2, a, .grab); secs(w2, 0.1)
    check(b.pose == .held, "coworker grabbed")
    for _ in 0..<(Tune.guardEscapeTaps + 1) { press(w2, b, .wiggle); tick(w2) }
    check(b.pose != .held && a.hold == 0, "mashing wiggle frees you (\(b.pose))")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 10. human guard input path + resync")
do {
    let w = newWorld(guards: 2, humans: [0])
    let g = w.guardChar(slot: 0)!
    var inp = PlayerInput()
    inp.slot = 0; inp.pos = V3(-20, 0, 3); inp.yaw = 1.0; inp.level = 0
    tick(w, 2, inputs: [0: inp])
    check(abs(g.pos.x + 20) < 0.01 && abs(g.yaw - 1.0) < 0.01, "client position trusted while standing")
    Combat.knockDown(w, g, by: nil, impulse: V3(0, 2, 0), time: 1.0)
    inp.pos = V3(-5, 0, 3)
    tick(w, 3, inputs: [0: inp])
    check(abs(g.pos.x + 20) < 1.0, "client position ignored while knocked down (x \(g.pos.x))")
    secs(w, 2.5, inputs: [0: inp])
    check(g.pose == .stand, "human guard up again (\(g.pose))")
    let x1 = g.pos.x
    tick(w, 2, inputs: [0: inp])
    check(abs(g.pos.x - x1) < 0.01, "stale client position ignored right after getting up")
    secs(w, 0.4, inputs: [0: inp])
    check(abs(g.pos.x + 5) < 0.01, "client position trusted again (x \(g.pos.x))")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 11. VehicleDrive")
do {
    // scooter: accelerates, stops at a wall, doesn't tunnel
    var s = VehicleState(kind: .scooter, pos: V3(-52, 6, -3), yaw: .pi / 2, level: 1)
    var topSpeed: Float = 0
    for _ in 0..<45 { VehicleDrive.step(&s, stick: V2(0, 1), lookYaw: .pi / 2, dt: dt, mall: mall, escStopped: 0); topSpeed = max(topSpeed, s.speed) }
    check(topSpeed > 8, "scooter reaches speed (\(topSpeed))")
    for _ in 0..<150 { VehicleDrive.step(&s, stick: V2(0, 1), lookYaw: .pi / 2, dt: dt, mall: mall, escStopped: 0) }
    check(s.pos.x > -64 && s.pos.x < -62.5, "scooter stops at the west glass wall (x \(s.pos.x))")
    check(abs(s.speed) < 3, "scooter speed scrubbed by the wall (\(s.speed))")
    // steering toward look
    var s2 = VehicleState(kind: .scooter, pos: V3(-30, 0, 5), yaw: 0, level: 0)
    for _ in 0..<45 { VehicleDrive.step(&s2, stick: V2(0, 0.6), lookYaw: -1.0, dt: dt, mall: mall, escStopped: 0) }
    check(abs(wrapAngle(s2.yaw + 1.0)) < 0.2, "scooter steers toward the look direction (yaw \(s2.yaw))")
    // scooter rides an escalator up (on purpose)
    var s3 = VehicleState(kind: .scooter, pos: V3(-4, 0, -0.8), yaw: .pi / 2, level: 0)
    var rode = false
    for _ in 0..<240 {
        VehicleDrive.step(&s3, stick: V2(0, 1), lookYaw: .pi / 2, dt: dt, mall: mall, escStopped: 0)
        if s3.esc >= 0 { rode = true }
    }
    check(rode && s3.level >= 1, "scooter rides the up escalator to L2 (rode \(rode), level \(s3.level), pos \(s3.pos))")
    // cart: no escalators, arcade steering, 2 circles
    var c = VehicleState(kind: .cart, pos: V3(-4, 0, -0.8), yaw: .pi / 2, level: 0)
    for _ in 0..<240 { VehicleDrive.step(&c, stick: V2(0, 1), lookYaw: 0, dt: dt, mall: mall, escStopped: 0) }
    check(c.esc < 0 && c.level == 0, "cart never rides escalators (level \(c.level))")
    var c2 = VehicleState(kind: .cart, pos: V3(-30, 0, 5), yaw: 0, level: 0)
    for _ in 0..<45 { VehicleDrive.step(&c2, stick: V2(0, 1), lookYaw: 0, dt: dt, mall: mall, escStopped: 0) }
    let yaw0 = c2.yaw
    for _ in 0..<20 { VehicleDrive.step(&c2, stick: V2(1, 1), lookYaw: 0, dt: dt, mall: mall, escStopped: 0) }
    check(c2.yaw < yaw0 - 0.2, "cart turns right with stick.x > 0 (yaw \(yaw0) -> \(c2.yaw))")
    var c3 = VehicleState(kind: .cart, pos: V3(-30, 0, 0), yaw: 0, level: 0)
    for _ in 0..<45 { VehicleDrive.step(&c3, stick: V2(0, -1), lookYaw: 0, dt: dt, mall: mall, escStopped: 0) }
    check(c3.speed < -2, "cart reverses (\(c3.speed))")
    // falls off the void edge on L2 (scooter)
    var s4 = VehicleState(kind: .scooter, pos: V3(0, 6, -6), yaw: .pi, level: 1)
    for _ in 0..<60 { VehicleDrive.step(&s4, stick: V2(0, 1), lookYaw: .pi, dt: dt, mall: mall, escStopped: 0) }
    check(s4.pos.z < -3.5 && s4.level == 1, "scooter stops at the railing (z \(s4.pos.z))")
    // patrol car through VehicleDrive.step: stick = gas / brake + steer; pendingCar = pedals + handbrake
    var pc = VehicleState(kind: .patrolCar, pos: V3(-71, 0, 20), yaw: 0, level: 0)
    for _ in 0..<60 { VehicleDrive.step(&pc, stick: V2(0, 1), lookYaw: 0, dt: dt, mall: mall, escStopped: 0) }
    check(pc.speed > 8 && pc.level == 0 && pc.esc < 0, "patrol car drives through VehicleDrive.step (\(pc.speed))")
    VehicleDrive.pendingCar = CarInput(gas: 0.5, steer: 0.6, handbrake: true)
    VehicleDrive.step(&pc, stick: .zero, lookYaw: 0, dt: dt, mall: mall, escStopped: 0)
    check(VehicleDrive.pendingCar == nil && pc.skid, "pending car input consumed (handbrake slide)")
    var pw = VehicleState(kind: .patrolCar, pos: V3(-72, 0, 0), yaw: -.pi / 2, level: 0)
    for _ in 0..<150 { VehicleDrive.step(&pw, stick: V2(0, 1), lookYaw: 0, dt: dt, mall: mall, escStopped: 0) }
    check(!mall.building.inflated(0.9).contains(V2(pw.pos.x, pw.pos.z)), "patrol car can't drive into the building (\(pw.pos))")
}

// ---------------------------------------------------------------------------------------------------------------
print("== 12. ContextFinder")
do {
    let w = newWorld()
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 2)
    func find() -> ContextChoice? {
        let snap = SnapshotBuilder.build(w)
        guard let me = snap.guardChar(slot: 0) else { return nil }
        return ContextFinder.find(snap: snap, mall: mall, me: me, eye: g.eye, yaw: g.yaw, pitch: g.pitch)
    }
    check(find() == nil, "nothing to do -> no context")
    let th = spawn(w, .thief, -30, 0, 0.8); th.flags.insert(.suspect)
    Combat.knockDown(w, th, by: nil, impulse: .zero, time: 5)
    secs(w, 0.4)
    check(find()?.kind == .cuff && find()?.target == th.id, "downed suspect in front -> CUFF")
    let sh = spawn(w, .shopper, -30.3, 0, 1.0)
    Combat.knockDown(w, sh, by: nil, impulse: .zero, time: 5)
    th.flags.remove(.suspect)
    secs(w, 0.4)
    check(find()?.kind == .armbar, "downed non-suspect -> ARMBAR (\(String(describing: find()?.kind)))")
    th.remove = true; sh.remove = true; tick(w)
    let kid = spawn(w, .kid, -30, 0, 1.0); kid.flags.insert(.suspect)
    check(find()?.kind == .help && find()?.target == kid.id, "lost kid -> HELP")
    kid.remove = true; tick(w)
    let sc = w.vehicles.first { $0.kind == .scooter }!
    sc.pos = V3(-30, 0, 3); sc.level = 0
    check(find()?.kind == .ride && find()?.target == UInt16(sc.id), "free scooter -> RIDE")
    sc.pos = V3(48, 0, 7.4)
    let pr = w.newProp(.pretzel, at: V3(-30, 0, 1.2), level: 0)
    check(find()?.kind == .pickUp && find()?.target == pr.id, "prop -> PICK UP")
    press(w, g, .context, ctx: .pickUp, target: pr.id); tick(w)
    check(pr.heldBy == g.id, "picked up")
    check(find()?.kind == .drop, "carrying -> DROP")
    press(w, g, .context, ctx: .drop); tick(w)
    check(pr.heldBy == 0, "dropped")
    pr.pos = V3(0, 0, 40)
    let sp = w.newDecal(.spill, at: V3(-30, 0, 1.0), normal: V3(0, 1, 0), size: 1.5, amount: 1, level: 0)
    check(find()?.kind == .mop && find()?.target == UInt16(sp.id), "spill -> MOP")
    w.decals.removeAll()
    let gr = w.newDecal(.graffiti, at: V3(-30, 1, 0.5), normal: V3(0, 0, 1), size: 1.5, amount: 1, level: 0)
    check(find()?.kind == .scrub && find()?.target == UInt16(gr.id), "graffiti -> SCRUB")
    w.decals.removeAll()
    let br = w.newIncident(.broken, at: V3(-30, 0, 1), level: 0, timeLeft: 60)
    check(find()?.kind == .fix && find()?.target == br.id, "broken incident -> FIX")
    w.incidents.removeAll()
    w.tasks[0] = GuardTask(kind: .mop, target: V3(-30, 0, 1), level: 0)
    check(find()?.kind == .mop && find()?.target == 0, "personal mop task -> MOP")
    w.tasks.removeAll()
    // riding
    let cart = w.vehicles.first { $0.kind == .cart }!
    cart.pos = V3(-30, 0, 3)
    Vehicles.enter(w, g, cart)
    check(find()?.kind == .getOff, "riding -> GET OFF")
}

// ===============================================================================================================
// strikes, block / parry, grapples, sprint tackle, X2 taser, pistol, the monster, options, bots
// ===============================================================================================================

print("== 13. strikes: jab -> cross -> hook combo (NEXT bonus) -> knockout")
do {
    let w = newWorld(humans: [0])
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 2)
    let th = spawn(w, .thief, -30, 0, 0.8); th.flags.insert(.suspect)
    face(g, th)
    move(w, g, .jab, th); secs(w, 0.2)
    check(th.cb.daze == 1 && strikes(w, .hit) == 1, "jab lands: daze 1 (\(th.cb.daze))")
    check(g.act == .jab, "jab act while the jab lasts (\(g.act))")
    secs(w, 0.15)
    check(g.act == .none, "strike act lasts MoveInfo.total (\(g.act))")
    move(w, g, .cross, th); secs(w, 0.25)
    check(th.cb.daze == 3, "cross as the NEXT combo move: 1 + 1 bonus (daze \(th.cb.daze))")
    check(th.pose == .stagger && th.act == .hitHead, "clean cross staggers (\(th.pose), \(th.act))")
    secs(w, 0.25)
    face(g, th)
    move(w, g, .hook, th); secs(w, 0.35)
    check(th.pose == .down, "hook = knockout (\(th.pose))")
    check(strikes(w, .knockout) == 1 && w.stats[0].kos == 1 && w.stats[0].strikes == 3,
          "KO event + stats (kos \(w.stats[0].kos), strikes \(w.stats[0].strikes))")
    // a whiff: nobody in front
    th.remove = true; tick(w)
    secs(w, 0.5)
    let n0 = w.events.filter { $0.kind == .strike }.count
    move(w, g, .jab); secs(w, 0.2)
    check(w.events.filter { $0.kind == .strike && $0.b == 0 }.count == 1 && w.events.filter { $0.kind == .strike }.count == n0 + 1, "whiffed jab = strike event with b 0")
    // human guards are only knocked back through a stagger (the phone owns a standing guard's position)
    let w2 = newWorld(humans: [0, 1])
    let a = w2.guardChar(slot: 0)!, b = w2.guardChar(slot: 1)!
    place(a, -30, 0, 2); place(b, -30, 0, 0.6); face(a, b)
    move(w2, a, .jab, b); secs(w2, 0.15)
    check(b.pose == .stand && simd_length(b.vel) < 0.01, "a jab on a human guard: no lost velocity nudge (\(b.pose), \(b.vel))")
    secs(w2, 0.3)
    move(w2, a, .cross, b); secs(w2, 0.25)
    check(b.pose == .stagger, "a cross staggers the human guard (host owns the knockback) (\(b.pose))")
}

print("== 14. block (chip daze, no stagger) + parry (attacker staggers)")
do {
    let w = newWorld(humans: [0, 1])
    let a = w.guardChar(slot: 0)!, b = w.guardChar(slot: 1)!
    place(a, -30, 0, 2); place(b, -30, 0, 0.6)
    face(a, b); face(b, a)
    b.held = [.block]
    secs(w, 0.4)
    check(CombatMoves.isBlocking(b) && b.act == .block, "BLOCK held -> guard up (\(b.act))")
    move(w, a, .cross, b); secs(w, 0.3)
    check(strikes(w, .blocked) == 1 && b.pose == .stand && b.cb.daze == 0,
          "blocked cross: no stagger, chip daze only (\(b.pose), daze \(b.cb.daze), chip \(b.cb.dazeChip))")
    secs(w, 0.3)
    move(w, a, .cross, b); secs(w, 0.5)
    move(w, a, .cross, b); secs(w, 0.5)
    check(strikes(w, .blocked) == 3 && b.cb.daze == 1, "3 blocked crosses = 1 daze point (\(b.cb.daze))")
    // parry: the guard comes up just before the hit
    b.held = []
    secs(w, 0.5)
    move(w, a, .hook, b); tick(w, 2)
    b.held = [.block]
    secs(w, 0.4)
    check(strikes(w, .parried) == 1, "late block = parry (\(strikes(w, .parried)))")
    check(a.pose == .stagger && a.act == .hitBig, "parried attacker staggers (\(a.pose), \(a.act))")
    // a block doesn't cover your back
    b.held = [.block]
    b.yaw = wrapAngle(b.yaw + .pi)
    secs(w, 1.0)
    let hits0 = strikes(w, .hit) + strikes(w, .knockout)
    face(a, b)
    move(w, a, .cross, b); secs(w, 0.3)
    check(strikes(w, .hit) + strikes(w, .knockout) == hits0 + 1, "hit from behind goes through the guard")
}

print("== 15. clinch -> knee -> takedown -> side control -> mount -> ground & pound KO -> cuff from mount")
do {
    let w = newWorld(humans: [0])
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 2)
    let th = spawn(w, .thief, -30, 0, 1.0); th.flags.insert(.suspect)
    face(g, th)
    move(w, g, .clinch, th); tick(w)
    check(g.pose == .clinch && th.pose == .clinched && g.partner == th.id && th.partner == g.id, "clinch pair (\(g.pose), \(th.pose))")
    check(count(w, .clinch) == 1, "clinch event")
    secs(w, 0.2)
    move(w, g, .knee); secs(w, 0.3)
    check(th.cb.daze == 3 && th.pose == .clinched, "knee in the clinch (NEXT bonus): daze 3 (\(th.cb.daze), \(th.pose))")
    secs(w, 0.2)
    move(w, g, .takedown); tick(w)
    check(g.pose == .takedown && th.pose == .takenDown, "double-leg from the clinch (\(g.pose), \(th.pose))")
    secs(w, Tune.takedownTime + 0.1)
    check(g.pose == .sideTop && th.pose == .sideBottom, "lands in side control (\(g.pose), \(th.pose))")
    check(w.stats[0].takedowns == 1, "takedown stat")
    move(w, g, .mount); secs(w, Tune.positionTime + 0.1)
    check(g.pose == .mountTop && th.pose == .mountBottom, "mount (\(g.pose), \(th.pose))")
    check(simd_length(g.pos - th.pos) < 0.05, "mounted: host puts the top on the bottom")
    var n = 0
    while th.pose == .mountBottom && n < 8 { move(w, g, .groundPound); secs(w, 0.5); n += 1 }
    check(th.pose == .down && th.flags.contains(.subdued), "ground & pound KO: out cold under the mount (\(th.pose), \(n) hits)")
    check(g.pose == .mountTop && g.partner == th.id, "still mounted on the KO'd suspect (\(g.pose))")
    move(w, g, .cuff); secs(w, Tune.cuffFromControl + 0.1)
    check(th.pose == .cuffed && th.partner == 0 && g.partner == 0, "cuffed from mount (\(th.pose))")
    check(g.pose == .getUp || g.pose == .stand, "guard gets up (\(g.pose))")
    check(w.stats[0].arrests == 1, "arrest stat")
}

print("== 16. takedown shot -> take the back -> rear naked choke -> asleep -> cuff from the back (0.6 s)")
do {
    let w = newWorld(humans: [0])
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 2)
    let th = spawn(w, .thief, -30, 0, 0.4); th.flags.insert(.suspect)
    face(g, th)
    move(w, g, .takedown, th); tick(w)
    check(g.pose == .takedown, "double-leg shot from 1.6 m (\(g.pose))")
    secs(w, Tune.takedownTime + 0.1)
    check(g.pose == .sideTop, "side control (\(g.pose))")
    move(w, g, .takeBack); secs(w, Tune.positionTime + 0.1)
    check(g.pose == .backTop && th.pose == .backBottom, "took the back (\(g.pose), \(th.pose))")
    move(w, g, .choke); tick(w)
    check(g.act == .choke && th.act == .choked && count(w, .choke) == 1, "choke on (\(g.act), \(th.act))")
    secs(w, Tune.chokeTime - 0.3)
    check(th.pose == .backBottom, "still fighting it (\(th.pose))")
    secs(w, 0.5)
    check(th.pose == .down && th.act == .sleep && th.flags.contains(.subdued), "choked out: asleep (\(th.pose), \(th.act))")
    check(count(w, .chokeOut) == 1 && w.stats[0].subs == 1, "chokeOut event + subs stat")
    move(w, g, .cuff); secs(w, 0.45)
    check(th.pose == .down, "cuffing takes a moment (\(th.pose))")
    secs(w, 0.25)
    check(th.pose == .cuffed, "cuffed from the back in 0.6 s (\(th.pose))")
}

print("== 17. sprint tackle: hit -> side control, miss -> faceplant, mannequin -> bounce")
do {
    let w = newWorld(humans: [0])
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 4)
    let th = spawn(w, .thief, -30, 0, 0); th.flags.insert(.suspect)
    face(g, th)
    move(w, g, .tackle, th); tick(w)
    check(g.pose == .dive && g.cb.sprintDive, "diving (\(g.pose))")
    secs(w, 0.6)
    check(g.pose == .sideTop && th.pose == .sideBottom && g.partner == th.id, "tackle lands in side control (\(g.pose), \(th.pose))")
    check(count(w, .tackleHit) == 1 && w.stats[0].takedowns == 1, "tackleHit + takedown stat")
    move(w, g, .release); tick(w)
    check(g.partner == 0 && th.partner == 0 && g.pose == .getUp, "RELEASE: both get up (\(g.pose), \(th.pose))")
    secs(w, 3)
    place(g, -30, 0, 4, yaw: .pi / 2)
    g.cb.tackleCD = 0
    move(w, g, .tackle); secs(w, 0.8)
    check(count(w, .faceplant) == 1 && (g.pose == .down || g.pose == .getUp), "missed tackle = faceplant (\(g.pose))")
    secs(w, 3)
    let mq = spawn(w, .mannequin, -30, 0, 1.0)
    place(g, -30, 0, 2.2); face(g, mq)
    move(w, g, .takedown, mq); tick(w)
    check(g.pose == .down && g.partner == 0 && mq.partner == 0, "takedown on a mannequin bounces you (\(g.pose))")
    // kids: no grapples, ever
    secs(w, 3)
    let kid = spawn(w, .kid, -30, 0, 1.2)
    place(g, -30, 0, 2.2); face(g, kid)
    move(w, g, .clinch, kid); tick(w)
    check(g.pose == .stand && kid.partner == 0, "no clinch on a kid (\(g.pose))")
}

print("== 18. WIGGLE out from the bottom (players mash)")
do {
    let w = newWorld(humans: [0, 1])
    let a = w.guardChar(slot: 0)!, b = w.guardChar(slot: 1)!
    place(a, -30, 0, 2); place(b, -30, 0, 0.6)
    face(a, b)
    move(w, a, .takedown, b); secs(w, Tune.takedownTime + 0.2)
    check(a.pose == .sideTop && b.pose == .sideBottom, "coworker taken down (\(a.pose), \(b.pose))")
    var taps = 0
    while b.pose == .sideBottom && taps < 20 { act(w, b, .wiggle); tick(w); taps += 1 }
    check(taps >= Tune.wiggleEscape && taps <= 14 && b.pose == .getUp, "escaped after \(taps) taps (\(b.pose))")
    check(b.partner == 0 && a.partner == 0 && a.pose == .stagger, "top staggers, partners cleared (\(a.pose))")
    check(w.events.contains { $0.kind == .reversal && $0.a == b.id && $0.value == 0 }, "reversal event (escape)")
    // a knockdown on either grappler ends the grapple
    secs(w, 2)
    face(a, b)
    move(w, a, .clinch, b); tick(w)
    check(a.pose == .clinch, "clinched again (\(a.pose))")
    Combat.knockDown(w, b, by: nil, impulse: V3(0, 2, 0), time: 1)
    tick(w)
    check(a.partner == 0 && b.partner == 0 && a.pose != .clinch, "knockdown ends the grapple on both (\(a.pose))")
}

print("== 19. NPC brawlers: sprawl takedowns, reverse from the bottom, ground & pound the guard")
do {
    let w = newWorld(humans: [0])
    let g = w.guardChar(slot: 0)!
    var sprawls = 0, landed = 0, tries = 0
    while (sprawls == 0 || landed == 0) && tries < 40 {
        tries += 1
        let br = spawn(w, .brawler, -30, 0, 0.6); br.flags.insert(.suspect)
        place(g, -30, 0, 2); face(g, br)
        let s0 = w.events.filter { $0.kind == .takedown && $0.value == 0 }.count
        move(w, g, .takedown, br); tick(w)
        if g.pose == .takedown {
            landed += 1
            secs(w, Tune.takedownTime + 0.1)
            move(w, g, .release); tick(w)
        } else if w.events.filter({ $0.kind == .takedown && $0.value == 0 }).count > s0 && g.pose == .down {
            sprawls += 1
        }
        br.remove = true
        secs(w, 2.5)
    }
    check(sprawls > 0 && landed > 0, "brawlers sprawl some takedowns (sprawls \(sprawls), landed \(landed))")
    var reversed = false
    tries = 0
    while !reversed && tries < 30 {
        tries += 1
        let br = spawn(w, .brawler, -30, 0, 0.6); br.flags.insert(.suspect)
        place(g, -30, 0, 2); face(g, br)
        move(w, g, .takedown, br); tick(w)
        if g.pose == .takedown {
            secs(w, Tune.takedownTime + 0.1)
            var k = 0
            while br.pose == .sideBottom && k < 300 { tick(w); k += 1 }
            if br.pose == .mountTop && g.pose == .mountBottom {
                reversed = true
                let gp0 = count(w, .groundPound)
                secs(w, 2.0)
                check(count(w, .groundPound) > gp0, "the brawler on top ground & pounds the guard")
            }
        }
        br.remove = true
        secs(w, 3.5)
    }
    check(reversed, "a brawler reversed the guard from the bottom (tries \(tries))")
    secs(w, 6)
    check(g.partner == 0 && g.pose == .stand, "guard free again after the brawler leaves (\(g.pose))")
}

print("== 20. X2 taser: probes -> 5 s lockup -> down, wires + re-cycle, 1 probe at 10 m, drive-stun, cartridges + RELOAD")
do {
    let w = newWorld(humans: [0])
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 3)
    let th = spawn(w, .thief, -30, 0, -2); th.flags.insert(.suspect)
    act(w, g, .weapon, arg: Int16(WeaponKind.taser.rawValue)); tick(w)
    check(g.weapon == .taser && count(w, .draw) == 1, "WEAPON -> taser drawn")
    aimAt(g, th)
    act(w, g, .fire, target: th.id); tick(w)
    check(th.pose != .tased && count(w, .taserProbe) == 2, "two probes fired, still in the air")
    secs(w, 0.15)
    check(th.pose == .tased && g.cb.wired == th.id && th.flags.contains(.shocked), "both probes in -> lockup + wires attached (\(th.pose))")
    var snap = SnapshotBuilder.build(w)
    check(snap.gear[0].wired == th.id && snap.gear[0].cartridges == 1, "gear: wired + 1 cartridge left")
    check(w.events.contains { $0.kind == .taserWires && $0.value == 1 } && w.events.contains { $0.kind == .taserCycle && $0.value == 1 }, "taserWires + taserCycle events")
    secs(w, 3.5)
    check(th.pose == .tased, "the lockup lasts the 5 s cycle (\(th.pose))")
    g.cb.taserCD = 0
    act(w, g, .fire, target: th.id); tick(w)
    check(w.events.contains { $0.kind == .taserCycle && $0.value == 2 } && g.cb.taserAmmo == 1, "FIRE while wired = another cycle, no cartridge")
    secs(w, 3.0)
    check(th.pose == .tased, "second cycle keeps him locked up (\(th.pose))")
    secs(w, 2.3)
    check(th.pose == .down, "then down (\(th.pose))")
    act(w, g, .weapon, arg: 0); tick(w)
    check(g.cb.wired == 0 && g.weapon == .hands, "holstering pulls the wires")
    th.remove = true; tick(w)
    // 10.4 m: the upper probe sails over his head -> no circuit, just a flinch
    place(g, -30, 0, 6)
    let far = spawn(w, .thief, -30, 0, -4.4)
    act(w, g, .weapon, arg: 1); tick(w)
    aimAt(g, far, h: 1.45)
    g.cb.taserCD = 0
    act(w, g, .fire, target: far.id); secs(w, 0.4)
    let pr = Array(w.events.filter { $0.kind == .taserProbe }.suffix(2))
    check(pr.count == 2 && pr.filter { $0.b == far.id }.count == 1, "at 10 m one probe misses (\(pr.map { $0.b }))")
    check(far.pose == .stagger, "one probe = a flinch, no lockup (\(far.pose))")
    check(g.cb.taserAmmo == 0, "both cartridges used (\(g.cb.taserAmmo))")
    // drive-stun: pressed against him, works without a cartridge
    let near = spawn(w, .thief, -30, 0, 5.2)
    face(g, near)
    secs(w, 0.5)
    g.cb.taserCD = 0
    act(w, g, .fire, target: near.id); tick(w)
    check(count(w, .driveStun) == 1 && near.pose == .stagger && near.cb.daze >= 1 && near.pose != .tased, "drive-stun: stagger + daze, no lockup (\(near.pose))")
    check(g.cb.taserAmmo == 0, "drive-stun uses no cartridge")
    near.remove = true; far.remove = true; tick(w)
    secs(w, 0.6)
    act(w, g, .fire); tick(w)
    check(count(w, .taserEmpty) == 1, "empty: click")
    secs(w, 1)
    check(g.cb.taserAmmo == 0, "players reload by hand (no auto-reload)")
    act(w, g, .reload); secs(w, Tune.taserReloadTime - 0.2)
    snap = SnapshotBuilder.build(w)
    check(g.cb.taserAmmo == 0 && snap.gear[0].reload > 0.8, "reloading (\(snap.gear[0].reload))")
    secs(w, 0.4)
    check(g.cb.taserAmmo == 2 && count(w, .taserReload) == 1, "RELOAD: 2 cartridges after 3 s (\(g.cb.taserAmmo))")
}

print("== 21. newbie: wider probe spread, butterfingers (seeded), PICK UP, a coworker hands it back")
do {
    let d0 = Weapons.probeDir(yaw: 0, pitch: 0, index: 0, spreadMul: 1, jitter: .zero)
    let d1 = Weapons.probeDir(yaw: 0, pitch: 0, index: 1, spreadMul: 1, jitter: .zero)
    let n0 = Weapons.probeDir(yaw: 0, pitch: 0, index: 0, spreadMul: RolePerks.taserSpreadMul(.newbie), jitter: .zero)
    let n1 = Weapons.probeDir(yaw: 0, pitch: 0, index: 1, spreadMul: RolePerks.taserSpreadMul(.newbie), jitter: .zero)
    let a = acos(min(1, simd_dot(d0, d1))), an = acos(min(1, simd_dot(n0, n1)))
    check(abs(a - Tune.taserSpread) < 0.003 && abs(an / a - Tune.newbieSpreadMul) < 0.03, "probe spread ~8 deg, newbie x1.6 (\(a), \(an))")
    let w = newWorld(humans: [0, 1], role: .newbie)
    let g = w.guardChar(slot: 0)!, g2 = w.guardChar(slot: 1)!
    g2.role = .supervisor
    place(g, -30, 0, 3); place(g2, -26, 0, 3)
    func fumbleNow() -> Int {
        var tries = 0
        while !g.cb.noTaser && tries < 400 {
            act(w, g, .weapon, arg: 1); tick(w)
            if !g.cb.noTaser { act(w, g, .weapon, arg: 0); tick(w) }
            tries += 1
        }
        return tries
    }
    let t1 = fumbleNow()
    check(g.cb.noTaser && g.weapon == .hands && count(w, .fumble) == 1 && w.stats[0].fumbles == 1, "newbie fumbles the taser (\(t1) draws)")
    let p = w.props.first { $0.kind == .taser }
    check(p != nil && dist2(p?.pos ?? .zero, g.pos) < 1.2, "the taser lies at his feet")
    act(w, g, .weapon, arg: -1); tick(w)
    check(g.weapon == .hands, "can't draw a taser that's on the floor (\(g.weapon))")
    let snap = SnapshotBuilder.build(w)
    let ctx = ContextFinder.find(snap: snap, mall: mall, me: snap.guardChar(slot: 0)!, eye: g.eye, yaw: g.yaw, pitch: g.pitch)
    check(ctx?.kind == .pickUp && ctx?.target == p?.id, "PICK UP the dropped taser (\(String(describing: ctx?.kind)))")
    press(w, g, .context, ctx: .pickUp, target: p?.id ?? 0); tick(w)
    check(!g.cb.noTaser && g.weapon == .taser && !w.props.contains { $0.kind == .taser }, "picked up: re-armed (\(g.weapon))")
    act(w, g, .weapon, arg: 0); tick(w)
    let t2 = fumbleNow()
    check(g.cb.noTaser, "fumbled again (\(t2) draws)")
    if let p2 = w.props.first(where: { $0.kind == .taser }) {
        place(g2, p2.pos.x + 0.6, 0, p2.pos.z)
        press(w, g2, .context, ctx: .pickUp, target: p2.id); tick(w)
        check(p2.heldBy == g2.id, "a coworker picks it up")
        place(g2, g.pos.x + 1.0, 0, g.pos.z)
        secs(w, 0.5)
        check(!g.cb.noTaser && !w.props.contains { $0.kind == .taser }, "...and hands it back")
    } else {
        check(false, "second fumble left a taser on the floor")
    }
}

print("== 22. pistol (training rounds): WEAPON cycle per role, 8 s knockdown, panic, complaints, 15 rounds, RELOAD 2 s")
do {
    let w = newWorld(humans: [0])
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 3)
    check(RolePerks.nextWeapon(.hands, role: .newbie) == .taser && RolePerks.nextWeapon(.taser, role: .newbie) == .hands, "newbie: HANDS <-> TASER")
    g.role = .supervisor
    var seq: [WeaponKind] = []
    for _ in 0..<3 { act(w, g, .weapon, arg: -1); tick(w); seq.append(g.weapon) }
    check(seq == [.taser, .pistol, .hands], "supervisor: HANDS -> TASER -> PISTOL -> HANDS (\(seq))")
    g.role = .newbie
    act(w, g, .weapon, arg: 2); tick(w)
    check(g.weapon == .hands, "newbies can't draw a pistol (\(g.weapon))")
    g.role = .detective
    act(w, g, .weapon, arg: 2); tick(w)
    check(g.weapon == .pistol, "detective draws the pistol")
    let br = spawn(w, .brawler, -30, 0, -3); br.flags.insert(.suspect)
    aimAt(g, br)
    let c0 = w.combat.complaintsFiled
    act(w, g, .fire, target: br.id); tick(w)
    check(br.pose == .down && abs(br.cb.downTime - Tune.pistolDown) < 0.01, "training round: 8 s knockdown (\(br.pose), \(br.cb.downTime))")
    check(count(w, .gunshot) == 1 && count(w, .panic) == 1 && w.stats[0].shots == 1 && g.cb.rounds == Tune.pistolRounds - 1,
          "gunshot + panic + shots stat + 14 rounds left")
    check(w.combat.complaintsFiled == c0, "violent suspect: no complaint")
    br.remove = true; tick(w)
    let th = spawn(w, .thief, -30, 0, -3); th.flags.insert(.suspect)
    secs(w, 1.5); aimAt(g, th)
    act(w, g, .fire, target: th.id); tick(w)
    check(th.pose == .down && w.combat.complaintsFiled == c0 + 1, "unarmed suspect = excessive force complaint")
    check(w.events.contains { $0.kind == .complaint && $0.text == Lines.id("pop.excessiveForce") }, "excessive force reason")
    th.remove = true; tick(w)
    let sh = spawn(w, .shopper, -30, 0, -3)
    secs(w, 1.5); aimAt(g, sh)
    let r0 = w.team.rating
    act(w, g, .fire, target: sh.id); tick(w)
    check(w.combat.complaintsFiled == c0 + 2 && w.team.rating <= r0 + Tune.ratingComplaint * 2 + 0.01,
          "shooting a shopper = big complaint, double rating hit (\(r0) -> \(w.team.rating))")
    sh.remove = true; tick(w)
    g.pitch = 0.5
    var n = 0
    while g.cb.rounds > 0 && n < 40 { act(w, g, .fire); secs(w, 0.25); n += 1 }
    check(g.cb.rounds == 0 && w.stats[0].shots == UInt16(Tune.pistolRounds), "15 rounds per magazine (shots \(w.stats[0].shots))")
    act(w, g, .fire); tick(w)
    check(count(w, .dryFire) == 1, "dry fire click")
    act(w, g, .reload); secs(w, Tune.pistolReloadTime - 0.2)
    check(g.cb.rounds == 0, "reloading")
    secs(w, 0.4)
    check(g.cb.rounds == Tune.pistolRounds && count(w, .gunReload) == 1, "RELOAD: 15 rounds after 2 s (\(g.cb.rounds))")
}

print("== 23. the monster: taser = 2 s stun (no fall), pistol = stagger, can't be grappled; no cuffs on the monster / mannequins")
do {
    let w = newWorld(humans: [0])
    let g = w.guardChar(slot: 0)!
    g.role = .supervisor
    place(g, -30, 0, 4)
    let m = spawn(w, .monster, -30, 0, -2)
    act(w, g, .weapon, arg: 1); tick(w)
    aimAt(g, m, h: 1.6)
    act(w, g, .fire, target: m.id); secs(w, 0.2)
    check(m.pose == .tased && count(w, .monsterHit) >= 1, "both probes: the monster locks up (\(m.pose))")
    secs(w, Tune.monsterTaserStun + 0.2)
    check(m.pose == .stand, "...for 2 s, then shakes it off, no fall (\(m.pose))")
    act(w, g, .weapon, arg: 2); tick(w)
    aimAt(g, m, h: 1.8)
    act(w, g, .fire, target: m.id); tick(w)
    check(m.pose == .stagger && w.events.contains { $0.kind == .monsterHit && $0.value == 1 }, "the pistol staggers it (\(m.pose))")
    secs(w, 1.2)
    check(m.pose == .stand, "back up after 0.8 s (\(m.pose))")
    act(w, g, .weapon, arg: 0); tick(w)
    place(g, -30, 0, -0.6); face(g, m)
    move(w, g, .clinch, m); tick(w)
    check(g.pose == .down && m.partner == 0, "CLINCH on the monster: you bounce off (\(g.pose))")
    secs(w, 3)
    Combat.knockDown(w, m, by: nil, impulse: .zero, time: 4); tick(w)
    check(!Combat.startCuff(w, g, target: m), "the monster can't be cuffed")
    let mq = spawn(w, .mannequin, -28, 0, -2)
    Combat.knockDown(w, mq, by: nil, impulse: .zero, time: 4); secs(w, 0.3)
    check(!Combat.startCuff(w, g, target: mq) && !Combat.startArmbar(w, g, target: mq), "mannequins can't be cuffed or armbarred")
    mq.flags.insert(.suspect)
    place(g, -28, 0, -0.6, yaw: 0)
    let snap = SnapshotBuilder.build(w)
    let ctx = ContextFinder.find(snap: snap, mall: mall, me: snap.guardChar(slot: 0)!, eye: g.eye, yaw: 0, pitch: 0)
    check(ctx?.kind != .cuff && ctx?.kind != .armbar, "no CUFF / ARMBAR context on a mannequin (\(String(describing: ctx?.kind)))")
}

print("== 24. option fan per state (ActionOptions.find on a snapshot)")
do {
    let w = newWorld(humans: [0])
    let g = w.guardChar(slot: 0)!
    place(g, -30, 0, 2)
    let th = spawn(w, .thief, -30, 0, 0.4); th.flags.insert(.suspect)
    func opts(lastMove: MoveKind = .none, age: Float = 99, sprint: Bool = false) -> [ActionOption] {
        let snap = SnapshotBuilder.build(w)
        let me = snap.guardChar(slot: 0)!
        var x = OptionInput(snap: snap, mall: mall, me: me, eye: g.eye, yaw: g.yaw, pitch: g.pitch)
        x.role = g.role
        x.gear = snap.gear[0]
        x.sprinting = sprint
        x.speed = sprint ? 6.4 : 0
        x.lastMove = lastMove
        x.lastMoveAge = age
        return ActionOptions.find(x)
    }
    func fan(_ o: [ActionOption]) -> [MoveKind] { ActionOptions.group(o, .fan).map { $0.move } }
    var o = opts()
    check(fan(o) == [.jab, .cross, .block, .takedown], "fan near a standing suspect: JAB CROSS BLOCK TAKEDOWN (\(fan(o)))")
    check(ActionOptions.group(o, .fan).first { $0.move == .block }?.hold == true, "BLOCK is a hold button")
    check(ActionOptions.group(o, .weapon).count == 1 && ActionOptions.group(o, .fire).isEmpty, "WEAPON toggle, no FIRE with empty hands")
    o = opts(lastMove: .jab, age: 0.3)
    let f0 = ActionOptions.group(o, .fan).first
    check(f0?.move == .cross && f0?.next == true, "after a JAB the CROSS glows as NEXT (\(String(describing: f0?.move)))")
    check(opts(lastMove: .jab, age: 1.2).first { $0.next } == nil, "the glow is gone after the combo window")
    place(th, -30, 0, 1.0); tick(w)
    check(fan(opts()).contains(.clinch), "within 1.3 m: CLINCH (\(fan(opts())))")
    place(th, -30, 0, -2); tick(w)
    check(fan(opts()).isEmpty, "4 m away walking: no fan")
    check(fan(opts(sprint: true)) == [.tackle], "sprinting at him: TACKLE (\(fan(opts(sprint: true))))")
    let kid = spawn(w, .kid, -30, 0, 1.0); place(th, -40, 0, 0); tick(w)
    check(fan(opts()).isEmpty, "kids never get a fan")
    kid.remove = true; tick(w)
    act(w, g, .weapon, arg: 1); tick(w)
    o = opts()
    let fire = ActionOptions.group(o, .fire).first
    check(fire?.kind == .fire && fire?.count == 2 && fire?.countMax == Tune.taserCartridges, "taser drawn: FIRE with 2 cartridge pips")
    act(w, g, .weapon, arg: 0); tick(w)
    place(th, -30, 0, 0.4); tick(w)
    move(w, g, .takedown, th); secs(w, Tune.takedownTime + 0.1)
    o = opts(lastMove: .takedown, age: 0.1)
    check(fan(o).contains(.mount) && fan(o).contains(.takeBack) && ActionOptions.primary(o)?.move == .cuff,
          "side control: MOUNT / TAKE BACK, primary CUFF (\(fan(o)))")
    check(ActionOptions.group(o, .fan).first { $0.move == .mount }?.next == true, "MOUNT glows after the takedown")
    move(w, g, .mount); secs(w, Tune.positionTime + 0.1)
    o = opts()
    check(Set(fan(o)) == Set([.groundPound, .armbar, .takeBack, .release]) && ActionOptions.primary(o)?.prio == ActionOptions.Prio.cuff,
          "mount: G&P / ARMBAR / TAKE BACK / RELEASE + CUFF (\(fan(o)))")
    let snap = SnapshotBuilder.build(w)
    if let ts = snap.char(th.id) {
        let bo = ActionOptions.find(OptionInput(snap: snap, mall: mall, me: ts, eye: th.eye, yaw: th.yaw, pitch: 0))
        check(bo.count == 1 && bo.first?.slot == .wiggle, "underneath: WIGGLE only (\(bo.map { $0.label }))")
    }
}

print("== 25. bots fight with the new moves (CombatBots): combos, takedowns, ground game, cuffs; tackle runners; pistol only vs the monster")
do {
    func botRun(_ w: World, _ g: Char, _ s: Char, _ seconds: Float, run: V2? = nil, until: () -> Bool) {
        var t: Float = 0
        while t < seconds && !until() {
            if let r = run, s.pose == .stand { s.wish = r; s.flags.insert(.fleeing) } else if run != nil { s.wish = .zero }
            if g.pose == .stand || g.pose == .ride {
                if !CombatBots.fight(w, g, s, dt) {
                    // GuardBots' own path for the downed: walk over and cuff
                    g.ai.botCD = max(0, g.ai.botCD - dt)
                    if Combat.isDown(s) && dist2(g.pos, s.pos) < 1.7 {
                        g.wish = .zero
                        if g.ai.botCD <= 0 { g.ai.botCD = 0.5; CombatBots.press(w, g, .context, target: s.id, ctx: .cuff, aim: s.pos) }
                    } else if Combat.isDown(s) {
                        GuardBots.moveTo(w, g, s.pos, level: s.level, stop: 1.2, dt: dt, chasing: true)
                    } else {
                        g.wish = .zero
                    }
                }
            } else {
                g.wish = .zero
            }
            tick(w)
            t += dt
        }
    }
    let w = newWorld()
    let g = w.guardChar(slot: 0)!
    var cuffed = 0, fought = 0
    func ground() -> Bool {
        w.events.contains { $0.kind == .position && $0.a == g.id && ($0.value == Int32(Pose.mountTop.rawValue) || $0.value == Int32(Pose.backTop.rawValue)) }
    }
    for i in 0..<12 where i < 6 || !ground() {
        fought += 1
        place(g, -30, 0, 4)
        g.cb.tackleCD = 0
        let s = spawn(w, i % 2 == 0 ? .thief : .brawler, -30, 0, 0)
        s.flags.insert(.suspect)
        botRun(w, g, s, 40) { s.pose == .cuffed }
        if s.pose == .cuffed { cuffed += 1 }
        s.remove = true
        secs(w, 2)
    }
    let st = w.stats[0]
    print("   bot vs \(fought) suspects: cuffed \(cuffed), strikes \(st.strikes), kos \(st.kos), takedowns \(st.takedowns), subs \(st.subs), tases \(st.tases), arrests \(st.arrests)")
    check(cuffed >= fought - 1, "the bot arrests the suspects (\(cuffed) of \(fought))")
    check(st.strikes > 0 && st.takedowns > 0, "the bot boxes and takes people down (strikes \(st.strikes), takedowns \(st.takedowns))")
    check(w.events.contains { $0.kind == .strike && $0.a == g.id && $0.value & 0xFF == Int32(MoveKind.cross.rawValue) }, "the bot throws combos (cross seen)")
    check(ground(), "the bot advances position on the ground (mount / back)")
    check(!w.events.contains { $0.kind == .gunshot }, "no pistol on regular suspects")
    check(!g.held.contains(.block) || g.cb.botBlockT > 0, "the bot's BLOCK is released")
    // runner: sprint tackle
    let w2 = newWorld()
    let g2 = w2.guardChar(slot: 0)!
    place(g2, -50, 0, 7, yaw: -.pi / 2)
    let r = spawn(w2, .thief, -43, 0, 7); r.flags.insert(.suspect)
    botRun(w2, g2, r, 25, run: V2(5, 0)) { r.pose == .cuffed }
    check(w2.events.contains { $0.kind == .tackle && $0.a == g2.id } || count(w2, .taserProbe) > 0, "the bot tackles (or tases) the runner")
    check(r.pose == .cuffed, "...and cuffs him (\(r.pose))")
    // the monster: pistol for a supervisor, never for a newbie
    let w3 = newWorld()
    let sup = w3.guardChar(slot: 0)!, nb = w3.guardChar(slot: 1)!
    nb.role = .newbie
    place(sup, -30, 0, 6); place(nb, -26, 0, 6)
    let mon = spawn(w3, .monster, -30, 0, -4)
    botRun(w3, sup, mon, 4) { false }
    check(w3.events.filter { $0.kind == .gunshot && $0.a == sup.id }.count >= 2 && sup.weapon == .pistol, "supervisor bot shoots the monster with the pistol")
    botRun(w3, nb, mon, 4) { false }
    check(!w3.events.contains { $0.kind == .gunshot && $0.a == nb.id } && nb.weapon != .pistol, "newbie bot never draws a pistol (\(nb.weapon))")
}

print("== 26. combat lines")
do {
    check(Lines.duplicateKeys.isEmpty, "no duplicate Lines keys (\(Lines.duplicateKeys))")
    for k in ["pop.knockout", "pop.bounced", "pop.chokeOut", "pop.parry", "pop.trainingRound", "pop.shotCoworker", "pop.shotInnocent",
              "pop.excessiveForce", "pop.takedown", "bark.cbReversal", "bark.cbFumble", "bark.cbSprawl", "bark.cbShot", "bark.cbTased",
              "bark.cbBlocked", "bark.cbWakeUp"] {
        check(Lines.id(k) != 0, "line \(k) exists")
    }
}

print("== 27. full sim (GuardBots + AI + incidents): a bot guard (= -autopilot) handles fight callouts with the combat moves")
do {
    let infos = [PlayerInfo(slot: 0, name: "AUTO", look: Look(), peer: "", ready: true, bot: true, character: .terry, role: .supervisor)]
    let sim = Simulation(start: StartInfo(seed: 11, shift: 2, players: infos))
    let w = sim.world
    w.team.phase = .open
    w.team.phaseT = 0
    w.aiw.nextIncidentT = 1e9           // only the fights we start
    let g = w.guardChar(slot: 0)!
    var landed = 0, grapples = 0, cuffs = 0, shots = 0, npcHits = 0, npcBlocks = 0, started = 0, resolved = 0
    var kinds = Set<String>()
    for _ in 0..<3 {
        guard let inc = Incidents.start(w, kind: .fight) else { continue }
        started += 1
        let id = inc.id
        var t: Float = 0
        var done = false
        while t < 110 && !done {
            sim.tick(dt: dt, inputs: [:], actions: [])
            t += dt
            for e in w.events {
                switch e.kind {
                case .strike, .groundPound:
                    let m = MoveKind(rawValue: UInt8(truncatingIfNeeded: e.value & 0xFF)) ?? .none
                    let r = UInt8(truncatingIfNeeded: (e.value >> 8) & 0xFF)
                    if e.a == g.id {
                        if e.b != 0 { landed += 1; kinds.insert(e.kind == .groundPound ? "G&P" : Moves.info(m).label) }
                    } else if e.b != 0, let a = w.char(e.a), !a.isGuard {
                        npcHits += 1
                        if e.kind == .strike && r == StrikeResult.blocked.rawValue, let v = w.char(e.b), !v.isGuard { npcBlocks += 1 }
                    }
                case .clinch, .takedown, .position, .tackle, .choke:
                    if e.a == g.id { grapples += 1; kinds.insert("\(e.kind)") }
                case .taserProbe:
                    if e.a == g.id { kinds.insert("taser") }
                case .gunshot:
                    shots += 1
                case .cuff:
                    if e.a == g.id { cuffs += 1 }
                case .incidentResolved:
                    if e.value == Int32(id) { resolved += 1; done = true }
                case .incidentFailed:
                    if e.value == Int32(id) { done = true }
                default: break
                }
            }
            w.events.removeAll(keepingCapacity: true)
        }
    }
    print("   \(started) fights: bot landed \(landed), grapple steps \(grapples), cuffs \(cuffs), resolved \(resolved); NPC hits \(npcHits) (\(npcBlocks) blocked by NPCs); moves seen: \(kinds.sorted())")
    check(started == 3, "3 fights started")
    check(landed > 0, "the bot lands strikes in a real shift (\(landed))")
    check(cuffs >= 2 && resolved >= 1, "the bot arrests brawlers and resolves fights (cuffs \(cuffs), resolved \(resolved))")
    check(grapples > 0 || kinds.contains("taser"), "the bot grapples (clinch / takedown / tackle) or tases (\(grapples))")
    check(npcHits > 0, "NPC brawlers throw strikes (\(npcHits))")
    check(shots == 0, "no pistol on brawlers (\(shots))")
}

print(failures == 0 ? "ALL \(checks) CHECKS PASSED" : "\(failures) of \(checks) CHECKS FAILED")
exit(failures == 0 ? 0 : 1)
