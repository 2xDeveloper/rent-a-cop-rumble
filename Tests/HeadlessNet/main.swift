import Foundation
import simd

// Net codec round-trip test: every NetMsg type with random data, compared within quantization; prints sizes;
// also feeds truncated/garbled bytes to decode() (must not crash).

var failures = 0
var checks = 0
func check(_ ok: Bool, _ msg: @autoclosure () -> String) { checks += 1; if !ok { failures += 1; if failures < 40 { print("FAIL:", msg()) } } }
func near(_ a: Float, _ b: Float, _ tol: Float) -> Bool { abs(a - b) <= tol }
func near3(_ a: V3, _ b: V3, _ tol: Float) -> Bool { near(a.x, b.x, tol) && near(a.y, b.y, tol) && near(a.z, b.z, tol) }
func angNear(_ a: Float, _ b: Float) -> Bool { abs(wrapAngle(a - b)) <= Codec.angTol }

var rng = RNG(seed: 12345)
func rf(_ lo: Float, _ hi: Float) -> Float { rng.range(lo, hi) }
func rv(_ r: Float, y: Float = 12) -> V3 { V3(rf(-r, r), rf(0, y), rf(-r, r)) }
func ri(_ n: Int) -> Int { rng.int(n) }
func rawPick<E: RawRepresentable>(_ maxRaw: UInt8, _ def: E) -> E where E.RawValue == UInt8 { E(rawValue: UInt8(ri(Int(maxRaw) + 1))) ?? def }

func randInfo(_ slot: Int) -> PlayerInfo {
    PlayerInfo(slot: slot, name: ["ACE", "ROOKIE", "BIG MIKE", "Zoe\u{1F600}"][ri(4)], look: Look.randomGuard(seed: rng.u32()),
               peer: ri(2) == 0 ? "" : "peer\(ri(999))", ready: ri(2) == 0, bot: ri(2) == 0,
               character: rawPick(GuardCharacter.nacho.rawValue, GuardCharacter.terry), role: rawPick(GuardRole.detective.rawValue, GuardRole.newbie))
}
func randChar(_ id: Int) -> CharSnap {
    var c = CharSnap()
    c.id = CharID(id); c.arch = rawPick(Archetype.figure.rawValue, Archetype.shopper); c.slot = c.arch == .officer ? Int8(ri(4)) : -1
    c.seed = c.slot >= 0 ? 0 : rng.u32()
    c.pos = V3(rf(-70, 80), rf(0, 14), rf(-30, 30)); c.vel = ri(3) == 0 ? .zero : V3(rf(-12, 12), rf(-15, 8), rf(-12, 12))
    c.yaw = rf(-3.14, 3.14); c.pitch = ri(2) == 0 ? 0 : rf(-1.3, 1.3); c.level = UInt8(ri(3))
    c.pose = rawPick(Pose.crouch.rawValue, Pose.stand); c.act = rawPick(Act.radioCall.rawValue, Act.none)
    c.poseT = rf(0, 20); c.actT = rf(0, 20); c.speed = rf(0, 7)
    c.hold = ri(4) == 0 ? CharID(ri(60) + 1) : 0; c.heldBy = ri(5) == 0 ? CharID(ri(60) + 1) : 0
    c.veh = ri(8) == 0 ? VehID(ri(5) + 1) : 0; c.esc = ri(6) == 0 ? Int8(ri(8)) : -1
    c.flags = CharFlags(rawValue: UInt16(ri(65536))); c.inc = ri(4) == 0 ? IncID(ri(10) + 1) : 0
    c.partner = ri(5) == 0 ? CharID(ri(60) + 1) : 0
    c.weapon = ri(3) == 0 ? rawPick(WeaponKind.pistol.rawValue, WeaponKind.hands) : .hands
    return c
}

func randSnap(chars n: Int) -> WorldSnapshot {
    var s = WorldSnapshot()
    s.tick = rng.u32(); s.time = Double(rf(0, 400))
    s.team = TeamSnap(shift: UInt8(ri(7) + 1), phase: rawPick(ShiftPhase.lockup.rawValue, ShiftPhase.open), phaseT: rf(0, 360), clock: rf(0, 360),
                      rating: rf(0, 100), stolen: Int32(ri(5000)), damage: Int32(ri(5000)), resolved: UInt16(ri(40)), failed: UInt16(ri(9)),
                      complaints: UInt16(ri(9)), grade: UInt8(ri(5)), exitsLocked: UInt8(ri(256)), lights: UInt8(ri(256)))
    s.escStopped = UInt8(ri(256))
    for i in 0..<n { s.chars.append(randChar(i + 1)) }
    for i in 0..<ri(6) {
        s.vehs.append(VehSnap(id: VehID(i + 1), kind: rawPick(VehKind.patrolCar.rawValue, VehKind.cart), pos: rv(60), yaw: rf(-3, 3), speed: rf(-6, 22), steer: rf(-1, 1),
                              level: UInt8(ri(3)), driver: CharID(ri(50)), riders: (0..<ri(4)).map { _ in CharID(ri(50) + 1) },
                              flags: VehFlags(rawValue: UInt8(ri(128)))))
    }
    for i in 0..<ri(6) {
        s.incs.append(IncSnap(id: IncID(i + 1), kind: rawPick(IncKind.monster.rawValue, IncKind.fight), state: rawPick(IncState.failed.rawValue, IncState.active),
                              pos: rv(60), level: UInt8(ri(3)), t: rf(0, 100), timeLeft: rf(0, 90), store: Int16(ri(40) - 1), variant: UInt8(ri(3)),
                              progress: rf(0, 1), suspects: (0..<ri(5)).map { _ in CharID(ri(50) + 1) }, spotted: ri(2) == 0,
                              flags: IncFlags(rawValue: UInt8(ri(32))), clues: IncClues(rawValue: UInt8(ri(64))), assigned: Int8(ri(5) - 1),
                              witnesses: (0..<ri(4)).map { _ in CharID(ri(50) + 1) }))
    }
    for i in 0..<ri(20) {
        s.decals.append(DecalSnap(id: UInt16(i + 1), kind: rawPick(DecalKind.muddyPrint.rawValue, DecalKind.spill), pos: rv(60), normal: V3(0, 1, 0),
                                  size: rf(0.2, 4), amount: rf(0, 1), level: UInt8(ri(3)), seed: UInt8(ri(256))))
    }
    for i in 0..<ri(8) {
        s.props.append(PropSnap(id: PropID(i + 1), kind: rawPick(PropKind.taser.rawValue, PropKind.lootBag), pos: rv(60), yaw: rf(-3, 3), level: UInt8(ri(3)), heldBy: CharID(ri(3))))
    }
    for i in 0..<4 {
        s.tasks.append(TaskSnap(slot: Int8(i), kind: rawPick(TaskKind.escort.rawValue, TaskKind.none), target: rv(60), level: UInt8(ri(3)), progress: rf(0, 1),
                                text: UInt16(ri(300)), store: Int16(ri(40) - 1)))
    }
    for i in 0..<4 {
        var g = GuardStats(); g.points = Int32(ri(4000) - 200); g.punches = UInt16(ri(200)); g.falls = UInt16(ri(20)); g.tases = UInt16(ri(20))
        g.complaints = UInt16(ri(9)); g.arrests = UInt16(ri(9))
        g.strikes = UInt16(ri(300)); g.kos = UInt16(ri(9)); g.takedowns = UInt16(ri(9)); g.subs = UInt16(ri(9)); g.shots = UInt16(ri(60))
        g.interviews = UInt16(ri(9)); g.solved = UInt16(ri(5)); g.wrongAccuse = UInt16(ri(5)); g.monsterGrabs = UInt16(ri(5)); g.fumbles = UInt16(ri(5))
        s.stats[i] = g
        s.gear[i] = GuardGear(weapon: rawPick(WeaponKind.pistol.rawValue, WeaponKind.hands), cartridges: UInt8(ri(3)), rounds: UInt8(ri(16)),
                              reload: ri(2) == 0 ? 0 : rf(0, 1), wired: ri(3) == 0 ? CharID(ri(50) + 1) : 0)
    }
    return s
}

func cmpChar(_ a: CharSnap, _ b: CharSnap, _ ctx: String) {
    check(a.id == b.id && a.arch == b.arch && a.slot == b.slot && a.seed == b.seed, "char ids \(ctx)")
    check(near3(a.pos, b.pos, Codec.posTol), "char pos \(ctx) \(a.pos) \(b.pos)")
    check(near3(a.vel, b.vel, Codec.velTol), "char vel \(ctx)")
    // budget: NPC yaw is 1 byte; poseT saturates at Codec.poseTLong; actT reads 0 while act == .none
    let yawOK = a.slot >= 0 ? angNear(a.yaw, b.yaw) : abs(wrapAngle(a.yaw - b.yaw)) <= Codec.npcAngTol
    check(yawOK && near(a.pitch, b.pitch, Codec.angTol), "char ang \(ctx) \(a.yaw) \(b.yaw)")
    check(a.level == b.level && a.pose == b.pose && a.act == b.act, "char pose \(ctx)")
    let wantPoseT = min(a.poseT, Codec.poseTLong), wantActT: Float = a.act == .none ? 0 : a.actT
    check(near(wantPoseT, b.poseT, 0.0051) && near(wantActT, b.actT, 0.0051) && near(a.speed, b.speed, 0.0051), "char times \(ctx) \(a.poseT)/\(b.poseT) \(a.actT)/\(b.actT) \(a.speed)/\(b.speed)")
    check(a.hold == b.hold && a.heldBy == b.heldBy && a.veh == b.veh && a.esc == b.esc && a.flags == b.flags && a.inc == b.inc, "char links \(ctx)")
    check(a.partner == b.partner && a.weapon == b.weapon, "char partner/weapon \(ctx)")
}
func cmpSnap(_ a: WorldSnapshot, _ b: WorldSnapshot) {
    check(a.tick == b.tick && a.time == b.time && a.escStopped == b.escStopped, "snap head")
    check(a.team.shift == b.team.shift && a.team.phase == b.team.phase && a.team.phaseT == b.team.phaseT && a.team.clock == b.team.clock, "team")
    check(near(a.team.rating, b.team.rating, 0.006) && a.team.stolen == b.team.stolen && a.team.damage == b.team.damage && a.team.grade == b.team.grade, "team2")
    check(a.team.resolved == b.team.resolved && a.team.failed == b.team.failed && a.team.complaints == b.team.complaints, "team3")
    check(a.team.exitsLocked == b.team.exitsLocked && a.team.lights == b.team.lights, "team exitsLocked/lights")
    check(a.chars.count == b.chars.count, "chars count")
    for (i, c) in a.chars.enumerated() where i < b.chars.count { cmpChar(c, b.chars[i], "#\(i)") }
    check(a.vehs.count == b.vehs.count, "veh count")
    for (x, y) in zip(a.vehs, b.vehs) {
        check(x.id == y.id && x.kind == y.kind && x.level == y.level && x.driver == y.driver && x.riders == y.riders, "veh ids")
        check(x.flags == y.flags, "veh flags")
        check(near3(x.pos, y.pos, Codec.posTol) && angNear(x.yaw, y.yaw) && near(x.speed, y.speed, 0.0051) && near(x.steer, y.steer, 0.005), "veh vals")
    }
    check(a.incs.count == b.incs.count, "inc count")
    for (x, y) in zip(a.incs, b.incs) {
        check(x.id == y.id && x.kind == y.kind && x.state == y.state && x.level == y.level && x.store == y.store && x.variant == y.variant && x.spotted == y.spotted && x.suspects == y.suspects, "inc ids")
        check(near3(x.pos, y.pos, Codec.posTol) && x.t == y.t && x.timeLeft == y.timeLeft && near(x.progress, y.progress, 0.003), "inc vals")
        check(x.flags == y.flags && x.clues == y.clues && x.assigned == y.assigned && x.witnesses == y.witnesses, "inc flags/clues/assigned/witnesses")
    }
    check(a.decals.count == b.decals.count, "decal count")
    for (x, y) in zip(a.decals, b.decals) {
        check(x.id == y.id && x.kind == y.kind && x.level == y.level && x.seed == y.seed, "decal ids")
        check(near3(x.pos, y.pos, Codec.posTol) && near(x.size, y.size, 0.001) && near(x.amount, y.amount, 0.003) && near3(x.normal, y.normal, 0.01), "decal vals")
    }
    check(a.props.count == b.props.count, "prop count")
    for (x, y) in zip(a.props, b.props) {
        check(x.id == y.id && x.kind == y.kind && x.level == y.level && x.heldBy == y.heldBy && near3(x.pos, y.pos, Codec.posTol) && angNear(x.yaw, y.yaw), "prop")
    }
    check(a.tasks.count == b.tasks.count, "task count")
    for (x, y) in zip(a.tasks, b.tasks) {
        check(x.slot == y.slot && x.kind == y.kind && x.level == y.level && x.text == y.text && x.store == y.store && near3(x.target, y.target, Codec.posTol) && near(x.progress, y.progress, 0.003), "task")
    }
    for i in 0..<maxPlayers {
        let p = a.stats[i], q = b.stats[i]
        check(p.points == q.points && p.punches == q.punches && p.falls == q.falls && p.tases == q.tases && p.complaints == q.complaints && p.arrests == q.arrests, "stats \(i)")
        check(p.strikes == q.strikes && p.kos == q.kos && p.takedowns == q.takedowns && p.subs == q.subs && p.shots == q.shots && p.interviews == q.interviews
              && p.solved == q.solved && p.wrongAccuse == q.wrongAccuse && p.monsterGrabs == q.monsterGrabs && p.fumbles == q.fumbles, "stats \(i)")
        check(Codec.statPaths.allSatisfy { p[keyPath: $0] == q[keyPath: $0] }, "stats all counters \(i)")
        let g = a.gear[i], h = b.gear[i]
        check(g.weapon == h.weapon && g.cartridges == h.cartridges && g.rounds == h.rounds && g.wired == h.wired && near(g.reload, h.reload, 0.003), "gear \(i)")
    }
}

var sizes: [String: Int] = [:]
func roundTrip(_ m: NetMsg, _ label: String) -> NetMsg? {
    let d = Codec.encode(m)
    sizes[label] = max(sizes[label] ?? 0, d.count)
    let back = Codec.decode(d)
    check(back != nil, "decode \(label)")
    // truncation + corruption must not crash
    for cut in stride(from: 0, to: d.count, by: max(1, d.count / 17)) { _ = Codec.decode(d.prefix(cut)) }
    var bad = d
    for _ in 0..<3 where !bad.isEmpty { bad[ri(bad.count)] = UInt8(ri(256)) }
    _ = Codec.decode(bad)
    return back
}

for round in 0..<30 {
    // hello / lobby / start
    let info = randInfo(ri(4))
    if case .hello(let p)? = roundTrip(.hello(info), "hello") { check(p == info, "hello eq \(p) \(info)") } else { check(false, "hello type") }
    let infos = (0..<(ri(4) + 1)).map { randInfo($0) }
    if case .lobby(let ps)? = roundTrip(.lobby(infos), "lobby") { check(ps == infos, "lobby eq") } else { check(false, "lobby type") }
    let st = StartInfo(seed: rng.next(), shift: ri(9) + 1, players: infos)
    if case .start(let s)? = roundTrip(.start(st), "start") { check(s == st, "start eq") } else { check(false, "start type") }

    // input
    var inp = PlayerInput()
    inp.slot = UInt8(ri(4)); inp.seq = rng.u32(); inp.pos = rv(70); inp.vel = V3(rf(-7, 7), rf(-10, 7), rf(-7, 7)); inp.yaw = rf(-3.1, 3.1)
    inp.pitch = rf(-1.3, 1.3); inp.level = UInt8(ri(3)); inp.esc = ri(2) == 0 ? -1 : Int8(ri(8)); inp.move = V2(rf(-1, 1), rf(-1, 1))
    inp.sprint = ri(2) == 0; inp.grounded = ri(2) == 0; inp.held = HoldKeys(rawValue: UInt8(ri(32)))
    if ri(2) == 0 { inp.veh = VehID(ri(5) + 1); inp.vehPos = rv(70); inp.vehYaw = rf(-3, 3); inp.vehSpeed = rf(-3, 11); inp.vehSteer = rf(-1, 1) }
    if case .input(let o)? = roundTrip(.input(inp), "input") {
        check(o.slot == inp.slot && o.seq == inp.seq && o.pos == inp.pos && o.level == inp.level && o.esc == inp.esc && o.sprint == inp.sprint && o.grounded == inp.grounded && o.veh == inp.veh, "input ids")
        check(o.held == inp.held, "input held")
        check(near3(o.vel, inp.vel, Codec.velTol) && angNear(o.yaw, inp.yaw) && near(o.pitch, inp.pitch, Codec.angTol), "input vals")
        check(near(o.move.x, inp.move.x, 0.005) && near(o.move.y, inp.move.y, 0.005), "input move")
        if inp.veh != 0 { check(o.vehPos == inp.vehPos && angNear(o.vehYaw, inp.vehYaw) && near(o.vehSpeed, inp.vehSpeed, 0.006) && near(o.vehSteer, inp.vehSteer, 0.005), "input veh") }
    } else { check(false, "input type") }

    // action
    let ac = PlayerAction(slot: UInt8(ri(4)), seq: rng.u32(), kind: rawPick(ActionKind.accuse.rawValue, ActionKind.punch), ctx: rawPick(ContextKind.search.rawValue, ContextKind.none),
                          target: UInt16(ri(60000)), eye: rv(70), yaw: rf(-3, 3), pitch: rf(-1.3, 1.3), arg: Int16(ri(100) - 50))
    if case .action(let o)? = roundTrip(.action(ac), "action") {
        check(o.slot == ac.slot && o.seq == ac.seq && o.kind == ac.kind && o.ctx == ac.ctx && o.target == ac.target && o.eye == ac.eye && o.arg == ac.arg, "action ids")
        check(angNear(o.yaw, ac.yaw) && near(o.pitch, ac.pitch, Codec.angTol), "action ang")
    } else { check(false, "action type") }

    // events
    var evs: [GameEvent] = []
    for _ in 0..<(ri(12) + 1) {
        var e = GameEvent(kind: rawPick(EventKind.survived.rawValue, EventKind.punch))
        if ri(2) == 0 { e.a = CharID(ri(50) + 1) }
        if ri(2) == 0 { e.b = CharID(ri(50) + 1) }
        if ri(2) == 0 { e.pos = rv(70) }
        if ri(2) == 0 { e.vec = V3(rf(-20, 20), rf(-20, 20), rf(-20, 20)) }
        if ri(2) == 0 { e.value = Int32(ri(2000) - 1000) }
        if ri(2) == 0 { e.text = UInt16(ri(400)) }
        evs.append(e)
    }
    if case .events(let o)? = roundTrip(.events(evs), "events") {
        check(o.count == evs.count, "events count")
        for (x, y) in zip(evs, o) {
            check(x.kind == y.kind && x.a == y.a && x.b == y.b && x.value == y.value && x.text == y.text, "event ids")
            check(near3(x.pos, y.pos, Codec.posTol) && near3(x.vec, y.vec, Codec.velTol), "event vecs")
        }
    } else { check(false, "events type") }

    // snapshot
    let n = round == 0 ? 0 : (round % 3 == 0 ? 50 : ri(50))
    let sn = randSnap(chars: n)
    if case .snapshot(let o)? = roundTrip(.snapshot(sn), n == 50 ? "snapshot(50 chars)" : "snapshot(other)") { cmpSnap(sn, o) } else { check(false, "snapshot type") }

    // control / ping / pong / bye
    for c in [ControlMsg.pause, .resume, .nextShift, .toLobby, .quit, .restart] {
        if case .control(let o)? = roundTrip(.control(c), "control") { check(o == c, "control eq") } else { check(false, "control type") }
    }
    let seq = rng.u32(); let t = Double(rf(0, 1e5))
    if case .ping(let a, let b)? = roundTrip(.ping(seq, t), "ping") { check(a == seq && b == t, "ping eq") } else { check(false, "ping type") }
    if case .pong(let a, let b)? = roundTrip(.pong(seq, t), "pong") { check(a == seq && b == t, "pong eq") } else { check(false, "pong type") }
    if case .bye? = roundTrip(.bye, "bye") {} else { check(false, "bye type") }
}

// Real simulation snapshots: encode every 10th tick for 20 s of game time, decode, compare.
do {
    let players = (0..<4).map { PlayerInfo(slot: $0, name: "P\($0)", look: Look.randomGuard(seed: UInt32($0)), bot: $0 > 0,
                                           character: GuardCharacter(rawValue: UInt8($0)) ?? .terry, role: GuardRole(rawValue: UInt8($0 % 3)) ?? .newbie) }
    let sim = Simulation(mall: Mall.shared, start: StartInfo(seed: 7, shift: 3, players: players))
    check(sim.world.guardChar(slot: 3)?.character == .nacho && sim.world.guardChar(slot: 1)?.role == .supervisor, "Players.setup copies character + role")
    var biggest = 0
    var evCount = 0
    for t in 0..<600 {
        sim.tick(dt: 1 / Tune.tickRate, inputs: [:], actions: [])
        let ev = sim.takeEvents(); evCount += ev.count
        if !ev.isEmpty, case .events(let o)? = Codec.decode(Codec.encode(.events(ev))) { check(o.count == ev.count, "sim events count") }
        if t % 10 == 0 {
            let snap = sim.snapshot()
            let d = Codec.encode(.snapshot(snap))
            biggest = max(biggest, d.count)
            if case .snapshot(let o)? = Codec.decode(d) { cmpSnap(snap, o) } else { check(false, "sim snapshot decode") }
        }
    }
    print("real sim snapshot max size: \(biggest) bytes (\(sim.snapshot().chars.count) chars), \(evCount) events seen")
}

// event + options checks
do {
    check(Lines.duplicateKeys.isEmpty, "Lines keys unique across all tables: \(Lines.duplicateKeys)")
    check(Set(Lines.keys).count == Lines.table.count, "Lines ids")
    // role perks
    check(RolePerks.nextWeapon(.hands, role: .newbie) == .taser && RolePerks.nextWeapon(.taser, role: .newbie) == .hands, "newbie: no pistol")
    check(RolePerks.nextWeapon(.taser, role: .supervisor) == .pistol && RolePerks.nextWeapon(.pistol, role: .detective) == .hands, "weapon cycle")
    check(abs(MoveSpeed.speed(stick: V2(0, 0.3), sprint: false, role: .supervisor) - Tune.moveWalk) < 1.0, "walk speed")
    check(abs(MoveSpeed.speed(stick: V2(0, 1), sprint: false, role: .supervisor) - Tune.moveSprint) < 0.01, "sprint speed")
    check(MoveSpeed.speed(stick: V2(0, 1), sprint: false, role: .newbie) > Tune.moveSprint * 1.1, "newbie sprints faster")
    check(MoveSpeed.speed(stick: V2(0.05, 0), sprint: false, role: .newbie) == 0, "dead zone")
    // options: a JAB fan in front of a standing shopper, WIGGLE when held
    var snap = WorldSnapshot()
    var me = CharSnap(); me.id = 1; me.arch = .officer; me.slot = 0; me.pos = V3(-30, 0, 2)
    var them = CharSnap(); them.id = 2; them.arch = .shopper; them.pos = V3(-30, 0, 0.6)
    snap.chars = [me, them]
    let opts = ActionOptions.find(OptionInput(snap: snap, mall: Mall.shared, me: me, eye: me.pos + V3(0, Tune.eyeHeight, 0), yaw: 0, pitch: 0))
    let fan = ActionOptions.group(opts, .fan)
    check(fan.contains { $0.move == .jab && $0.target == 2 } && fan.count <= 4, "strike fan in front of a person (\(fan.map { $0.label }))")
    check(opts.contains { $0.slot == .weapon }, "weapon toggle option")
    check(fan.first { $0.move == .jab }?.press == InputPress(kind: .move, target: 2, arg: Int16(MoveKind.jab.rawValue), explicit: true), "option -> press")
    me.pose = .held
    snap.chars[0] = me
    let held = ActionOptions.find(OptionInput(snap: snap, mall: Mall.shared, me: me, eye: me.pos, yaw: 0, pitch: 0))
    check(held.count == 1 && held[0].slot == .wiggle, "held: WIGGLE only")
    check(Moves.next(after: .jab) == .cross && Moves.next(after: .cross) == .hook, "combo chain jab -> cross -> hook")
    // pose helpers
    check(Pose.mountBottom.isGrappleBottom && Pose.sideTop.isGrapple && !Pose.stand.isGrapple && Pose.backTop.isGround && !Pose.clinch.isGround, "pose helpers")
    check(IncKind.monster.isSpecial && !IncKind.broken.isSpecial && IncKind.lightsOut.isScary, "inc helpers")
    // lobby rules
    var a = PlayerInfo(slot: 0, name: "A", look: Look()); a.character = .deb; a.role = .supervisor
    var b = PlayerInfo(slot: 1, name: "B", look: Look()); b.character = .deb; b.role = .supervisor
    let fixed = LobbyRules.validate(b, others: [a])
    check(fixed.character != .deb && fixed.role == .newbie, "lobby: duplicate character + second supervisor fixed")
    var team = [a, fixed]
    for s in 2..<4 { team.append(PlayerInfo(slot: s, name: "BOT", look: Look(), bot: true)) }
    team = LobbyRules.assignBots(team)
    check(Set(team.map { $0.character }).count == 4, "lobby: 4 unique characters after bot fill")
    check(team.filter { $0.role == .supervisor }.count == 1 && team.filter { $0.role == .detective }.count == 1, "lobby: bots take the free detective")
    // person descriptions are deterministic
    var p = CharSnap(); p.arch = .brawler; p.seed = 1234
    check(PersonDesc.describe(p) == PersonDesc.describe(p) && PersonDesc.describe(p).contains(" in the "), "person description")
    // locked exits are solid
    let m = Mall.shared
    if let ex = m.exits.first {
        var q = V2((ex.door.minX + ex.door.maxX) / 2, (ex.door.minZ + ex.door.maxZ) / 2)
        m.lockedExits = 1
        let push = m.pushOut(&q, level: 0, y: 0)
        m.lockedExits = 0
        check(simd_length(push) > 0.05, "locked exit door blocks bodies")
    }
    // supervisor CALL BACKUP: only the supervisor, once per Tune.backupCooldown (World.roles)
    let ps = (0..<2).map { PlayerInfo(slot: $0, name: "P\($0)", look: Look(), character: GuardCharacter(rawValue: UInt8($0)) ?? .terry,
                                      role: $0 == 1 ? .supervisor : .newbie) }
    let rs = Simulation(mall: Mall.shared, start: StartInfo(seed: 5, shift: 1, players: ps))
    func backups(_ slot: UInt8) -> Int {
        var a = PlayerAction(); a.slot = slot; a.kind = .backup
        rs.tick(dt: 1 / Tune.tickRate, inputs: [:], actions: [a])
        return rs.takeEvents().filter { $0.kind == .backupCall }.count
    }
    check(backups(0) == 0, "newbie can't CALL BACKUP")
    check(backups(1) == 1 && backups(1) == 0, "supervisor CALL BACKUP, then cooldown")
    for _ in 0..<Int((Tune.backupCooldown + 0.5) * Tune.tickRate) { rs.tick(dt: 1 / Tune.tickRate, inputs: [:], actions: []) }
    _ = rs.takeEvents()
    check(backups(1) == 1, "CALL BACKUP again after the cooldown")
}

// schema hash, other builds, lobby rules, first person, launch flags, roles, snapshot budget
do {
    // schema hash: stable, in the discovery info and at the end of hello / lobby / start
    check(Codec.schema != 0 && Codec.schemaHex.count == 8, "schema hash")
    check(Codec.advertised(build: 7) == "2:\(Codec.schemaHex):7", "discoveryInfo v = version:schema:build")
    let counts = Codec.wireEnumCounts
    check(counts.allSatisfy { $0 > 0 } && counts[0] == Archetype.allCases.count && counts[4] == IncKind.allCases.count
          && counts[13] == MoveKind.allCases.count, "wire enum case counts \(counts)")
    let other = String(format: "%08x", Codec.schema ^ 0x5A5A)
    let v2 = Int(Codec.version)
    check(Codec.hostCompat(Codec.advertised(build: 3), myBuild: 9) == v2, "same schema joins whatever the build")
    check(Codec.hostCompat(nil, myBuild: 5) == -1, "no v: unknown")
    check(Codec.hostCompat("1", myBuild: 5) == 1, "v1 host: older")
    check(Codec.hostCompat("3:abcd0123:1", myBuild: 5) == 3, "v3 host: newer")
    check(Codec.hostCompat("2", myBuild: 5) == v2 - 1, "pre-schema v2 host: theirs is older")
    check(Codec.hostCompat("2:\(other):9", myBuild: 5) == v2 + 1, "other schema, newer build: I must update")
    check(Codec.hostCompat("2:\(other):3", myBuild: 5) == v2 - 1, "other schema, older build: they must update")
    check(Codec.hostCompat("2:\(other):5", myBuild: 5) == -1, "other schema, same build number: update")
    check(Codec.hostCompat("garbage", myBuild: 5) == -1, "garbage v")

    let info = randInfo(1)
    let hello = Codec.encode(.hello(info))
    check(Codec.mismatch(hello) == nil, "my own hello is not a mismatch")
    var wrong = hello
    wrong[wrong.endIndex - 1] ^= 0x40
    check(Codec.decode(wrong) == nil && Codec.mismatch(wrong) == .hello(version: Codec.version), "hello of another v2 build is refused")
    let oldHello = hello.prefix(hello.count - 4)
    check(Codec.decode(oldHello) == nil && Codec.mismatch(oldHello) == .hello(version: Codec.version), "pre-schema v2 hello is refused")
    let lob = Codec.encode(.lobby([info]))
    check(Codec.mismatch(lob.prefix(lob.count - 4)) == .host(version: Codec.version), "pre-schema lobby: the host is another build")
    let st = Codec.encode(.start(StartInfo(seed: 1, shift: 1, players: [info])))
    var st2 = st; st2[st2.endIndex - 2] ^= 1
    check(Codec.decode(st2) == nil && Codec.mismatch(st2) == .host(version: Codec.version), "start of another build")
    var otherHello = Data([1, 1, 0, 3]); otherHello.append(contentsOf: Array("ACE".utf8)); otherHello.append(contentsOf: [UInt8](repeating: 0, count: 20))
    check(Codec.mismatch(otherHello) == .hello(version: 1), "a v1 hello is recognized")
    check(Codec.byeFor(version: 1) == Data([0x01, 0x0B]), "v1 gets its own raw bye bytes")
    let bye2 = Codec.byeFor(version: Codec.version)
    if case .bye? = Codec.decode(bye2) {} else { check(false, "v2 bye with a reason still decodes as bye") }
    check(Codec.byeReason(bye2) == .update && Codec.byeReason(Codec.encode(.bye)) == .none, "bye reason")
    check(Codec.mismatch(Data([2, 6, 0, 0])) == nil && Codec.mismatch(Data([1, 6, 1])) == nil && Codec.mismatch(Data()) == nil, "garbage is not a mismatch")
    for _ in 0..<300 { _ = Codec.mismatch(Data((0..<ri(80)).map { _ in UInt8(ri(256)) })) }

    // lobby: the host's own picks are validated against the clients; START fixes clashes between humans
    var host = PlayerInfo(slot: 0, name: "HOST", look: Look()); host.character = .deb; host.role = .detective
    var cl = PlayerInfo(slot: 1, name: "CL", look: Look()); cl.character = .deb; cl.role = .detective
    let hostFixed = LobbyRules.validate(host, others: [host, cl])
    check(hostFixed.character != .deb && hostFixed.role == .newbie && hostFixed.slot == 0, "host's own pick validated against a client")
    let clash = LobbyRules.assignBots([host, cl, PlayerInfo(slot: 2, name: "B", look: Look(), bot: true), PlayerInfo(slot: 3, name: "C", look: Look(), bot: true)])
    check(LobbyRules.isLegal(clash), "assignBots: legal roster")
    check(clash[0].character == .deb && clash[0].role == .detective, "assignBots: the lower slot (host) keeps a clashing pick")
    check(clash[1].character != .deb && clash[1].role == .newbie, "assignBots: the other human is fixed")
    check(clash.filter { $0.role == .supervisor }.count == 1, "assignBots: a bot takes the free supervisor")
    var legalAll = true, keptAll = true
    for _ in 0..<4000 {
        var ps: [PlayerInfo] = []
        for s in 0..<(ri(4) + 1) {
            var p = PlayerInfo(slot: s, name: "P\(s)", look: Look(), bot: ri(3) == 0)
            p.character = GuardCharacter(rawValue: UInt8(ri(4))) ?? .terry
            p.role = GuardRole(rawValue: UInt8(ri(3))) ?? .newbie
            ps.append(p)
        }
        let out = LobbyRules.assignBots(ps)
        if !LobbyRules.isLegal(out) || out.count != ps.count { legalAll = false }
        // a human whose pick nobody below them had keeps it
        for p in ps where !p.bot {
            let earlier = ps.filter { !$0.bot && $0.slot < p.slot }
            if !earlier.contains(where: { $0.character == p.character }), out.first(where: { $0.slot == p.slot })?.character != p.character { keptAll = false }
        }
    }
    check(legalAll, "assignBots: every random roster ends legal (unique characters, 1 supervisor, 1 detective)")
    check(keptAll, "assignBots: humans keep picks nobody before them had")

    // first person: ground / underneath grapple poses use the chase cam unless the head camera handles them
    check(!CharCam.headCameraHandlesGround, "CharCam flag defaults to false")
    check(FirstPersonRule.wanted(.stand) && FirstPersonRule.wanted(.clinch) && FirstPersonRule.wanted(.ride), "first person standing / clinch top / riding")
    check(!FirstPersonRule.wanted(.down) && !FirstPersonRule.wanted(.tased) && !FirstPersonRule.wanted(.held, headCamera: true), "ragdoll / tased / held: chase cam always")
    var groundOK = true
    for raw in 0...255 {
        guard let p = Pose(rawValue: UInt8(raw)) else { continue }
        if (p.isGround || p.isGrappleBottom || p == .takenDown) && FirstPersonRule.wanted(p, headCamera: false) { groundOK = false }
        let tops = p == .sideTop || p == .mountTop || p == .backTop
        if tops && !FirstPersonRule.wanted(p, headCamera: true) { groundOK = false }
        if p.isGrappleBottom && FirstPersonRule.wanted(p, headCamera: true) { groundOK = false }
    }
    check(groundOK, "every ground / grapple-bottom pose: chase cam; with the head camera the floor tops go first person, bottoms stay chase")
    check(FirstPersonRule.wanted(.takedown) && FirstPersonRule.wanted(.pinning), "takedown shot / armbar top stay first person")

    // launch flags
    check(DevArgs.parseCharacter("NACHO") == .nacho && DevArgs.parseCharacter("sgt. nacho") == .nacho && DevArgs.parseCharacter("deb") == .deb && DevArgs.parseCharacter("Tiny Terry") == .terry
          && DevArgs.parseCharacter("bob") == nil, "-char parsing")
    check(DevArgs.parseRole("Supervisor") == .supervisor && DevArgs.parseRole("det") == .detective && DevArgs.parseRole("newbie") == .newbie
          && DevArgs.parseRole("king") == nil, "-role parsing")

    // roles: ASSIGN only by the supervisor, only active incidents, only real slots; no repeat spam; assignee bonus
    let ps = (0..<3).map { PlayerInfo(slot: $0, name: "P\($0)", look: Look(), character: GuardCharacter(rawValue: UInt8($0)) ?? .terry,
                                      role: $0 == 1 ? .supervisor : .newbie) }
    let rs = Simulation(mall: Mall.shared, start: StartInfo(seed: 9, shift: 2, players: ps))
    let inc = Incidents.start(rs.world, kind: .fight)
    check(inc != nil, "a fight to assign")
    if let inc = inc {
        func assign(_ by: UInt8, _ slot: Int16, _ id: IncID? = nil) -> [GameEvent] {
            var a = PlayerAction(); a.slot = by; a.kind = .assign; a.target = id ?? inc.id; a.arg = slot
            rs.tick(dt: 1 / Tune.tickRate, inputs: [:], actions: [a])
            return rs.takeEvents().filter { $0.kind == .assigned }
        }
        check(assign(0, 2).isEmpty && inc.assigned == -1, "a newbie can't assign")
        let e = assign(1, 2)
        check(e.count == 1 && inc.assigned == 2 && e[0].a == rs.world.guards[2] && e[0].b == rs.world.guards[1] && e[0].value == Int32(inc.id)
              && e[0].text == Lines.id("disp.assigned"), "supervisor assigns slot 2 (\(e))")
        check(assign(1, 2).isEmpty, "same assignment again: no radio spam")
        check(assign(1, 3).isEmpty && inc.assigned == 2, "no guard in slot 3: refused")
        check(assign(1, 9).isEmpty && assign(1, -5).isEmpty && inc.assigned == 2, "bad slots refused")
        check(assign(1, 0, 999).isEmpty, "unknown incident refused")
        let before = rs.world.stats[2].points
        Roles.resolved(rs.world, inc, by: 2, at: inc.pos)
        check(rs.world.stats[2].points == before + Int32(Tune.assignBonus), "assignee gets the bonus")
        let p0 = rs.world.stats[0].points
        Roles.resolved(rs.world, inc, by: 0, at: inc.pos)
        check(rs.world.stats[0].points == p0, "no bonus for someone else")
        let un = assign(1, -1)
        check(un.count == 1 && un[0].a == 0 && inc.assigned == -1, "unassign")
        inc.state = .resolved
        check(assign(1, 0).isEmpty && inc.assigned == -1, "resolved incidents can't be assigned")
        if let sup = rs.world.guardChar(slot: 1), let nb = rs.world.guardChar(slot: 0) {
            check(Roles.backupReady(rs.world, sup) && !Roles.backupReady(rs.world, nb), "backupReady: supervisor only")
        }
    }
    check(!Lines.text("disp.assigned").isEmpty && !Lines.text("disp.backup").isEmpty && !Lines.text("pop.assigned").isEmpty
          && Lines.table["hint.newbie"]?.count ?? 0 >= 3, "role lines")

    // stats: every counter + points survive the varint packing (extremes too)
    var sn = randSnap(chars: 3)
    for i in 0..<maxPlayers {
        var g = GuardStats()
        g.points = [Int32.min, Int32.max, 0, -1, 1, Int32(ri(100000)) - 50000][ri(6)]
        for (k, kp) in Codec.statPaths.enumerated() { g[keyPath: kp] = [0, 1, 127, 128, 16383, 16384, 65535, UInt16(ri(65536))][(k + i + ri(8)) % 8] }
        sn.stats[i] = g
    }
    if case .snapshot(let o)? = Codec.decode(Codec.encode(.snapshot(sn))) {
        var same = true
        for i in 0..<maxPlayers {
            if o.stats[i].points != sn.stats[i].points { same = false }
            for kp in Codec.statPaths where o.stats[i][keyPath: kp] != sn.stats[i][keyPath: kp] { same = false }
        }
        check(same, "stats varint round trip (all \(Codec.statPaths.count) counters + points)")
    } else { check(false, "stats snapshot decode") }
    check(Codec.statPaths.count == 27, "every GuardStats counter is on the wire (\(Codec.statPaths.count))")

    // character packing edge cases: escape slot, unpacked pose/level, vertical-only velocity, speed without velocity,
    // high flag bits, every extended field at once
    var edge = WorldSnapshot()
    var c1 = CharSnap(); c1.id = 1; c1.arch = .officer; c1.slot = 7; c1.pos = V3(1, 2, 3); c1.level = 5; c1.pose = .crouch
    var c2 = CharSnap(); c2.id = 2; c2.arch = .monster; c2.vel = V3(0, -3.5, 0); c2.speed = 0
    var c3 = CharSnap(); c3.id = 3; c3.arch = .figure; c3.speed = 2.37; c3.flags = [.hiding, .witness, .involved, .suspect]
    var c4 = CharSnap(); c4.id = 65535; c4.arch = .santa; c4.slot = -1; c4.seed = 0xFFFF_FFFF; c4.vel = V3(1, 2, 3); c4.pitch = -1
    c4.hold = 9; c4.heldBy = 8; c4.veh = 7; c4.inc = 6; c4.esc = 3; c4.partner = 5; c4.weapon = .pistol; c4.pose = .backBottom; c4.act = .choked
    c4.flags = CharFlags(rawValue: 0x7FFF); c4.speed = 6.4; c4.poseT = 655; c4.actT = 0.01
    var c5 = CharSnap(); c5.id = 5; c5.arch = .officer; c5.slot = 3; c5.vel = V3(0.001, 0, 0.002)
    var c6 = CharSnap(); c6.id = 6; c6.arch = .shopper; c6.seed = 77; c6.pos = V3(3, 6, 4); c6.level = 1; c6.yaw = 3.1415; c6.vel = V3(1.3, 0, 0); c6.speed = 1.3
    var c7 = CharSnap(); c7.id = 7; c7.arch = .kid; c7.seed = 78; c7.pos = V3(3, 12.31, 4); c7.level = 2; c7.yaw = -3.1415; c7.actT = 9; c7.poseT = 14.99
    var c8 = CharSnap(); c8.id = 8; c8.arch = .elder; c8.seed = 79; c8.pos = V3(-3, 12, 4); c8.level = 2; c8.act = .phone; c8.actT = 30; c8.poseT = 15.2
    edge.chars = [c1, c2, c3, c4, c5, c6, c7, c8]
    edge.decals = [DecalSnap(id: 1, kind: .tireMark, pos: V3(1, 0, 1), normal: V3(0, 1, 0), size: 1, amount: 1, level: 0, seed: 3),
                   DecalSnap(id: 2, kind: .graffiti, pos: V3(1, 3, 1), normal: V3(1, 0, 0), size: 2, amount: 0.5, level: 1, seed: 4)]
    edge.props = [PropSnap(id: 1, kind: .taser, pos: V3(0, 0, 0), yaw: 1, level: 2, heldBy: 0),
                  PropSnap(id: 2, kind: .casing, pos: V3(0, 6, 0), yaw: -1, level: 1, heldBy: 40000)]
    if case .snapshot(let o)? = Codec.decode(Codec.encode(.snapshot(edge))) {
        cmpSnap(edge, o)
        check(o.chars.count == 8 && o.chars[5].pos.y == 6 && o.chars[6].pos.y > 12.29 && o.chars[5].speed == 1.3, "floor y + derived speed")
        check(o.chars[6].actT == 0 && o.chars[7].actT == 30 && o.chars[7].poseT == Codec.poseTLong, "actT only with an act, poseT saturates")
    } else { check(false, "edge snapshot decode") }

    // NPC look seeds: the host leaves most out (SeedPlan), the client fills them in (SeedCache) or waits for them
    do {
        var sn = WorldSnapshot()
        for i in 0..<30 { var c = CharSnap(); c.id = CharID(100 + i); c.arch = .shopper; c.seed = UInt32(1000 + i); c.pos = V3(Float(i), 0, 0); sn.chars.append(c) }
        var g = CharSnap(); g.id = 1; g.arch = .officer; g.slot = 0; sn.chars.append(g)
        var plan = SeedPlan()
        let cache = SeedCache()
        plan.plan(sn)
        check(plan.mask.count == sn.chars.count && plan.mask.allSatisfy { $0 }, "first snapshot: every seed (all new)")
        let full = Codec.encodeSnapshot(sn, seedMask: plan.mask)
        if case .snapshot(let o)? = Codec.decode(full, seeds: cache) { cmpSnap(sn, o) } else { check(false, "seed snapshot decode") }
        var smallest = Int.max, filled = true
        for _ in 0..<40 {
            plan.plan(sn)
            let d = Codec.encodeSnapshot(sn, seedMask: plan.mask)
            smallest = min(smallest, d.count)
            if case .snapshot(let o)? = Codec.decode(d, seeds: cache) {
                if o.chars.count != sn.chars.count || !zip(o.chars, sn.chars).allSatisfy({ $0.seed == $1.seed && $0.id == $1.id }) { filled = false }
            } else { filled = false }
        }
        check(filled, "cached seeds filled in on every snapshot")
        check(smallest <= full.count - 100, "most seeds left out after the first second (\(smallest) vs \(full.count))")
        // a client that never got a seed: those characters are left out (never drawn with seed 0), guards always come
        let fresh = SeedCache()
        plan.plan(sn)
        let d = Codec.encodeSnapshot(sn, seedMask: plan.mask)
        if case .snapshot(let o)? = Codec.decode(d, seeds: fresh) {
            check(o.chars.count == plan.mask.filter { $0 }.count && o.chars.allSatisfy { $0.seed != 0 || $0.slot >= 0 }, "unknown seeds: left out (\(o.chars.count) of \(sn.chars.count))")
            check(o.chars.contains { $0.slot == 0 }, "guards always carry their entry")
        } else { check(false, "fresh client decode") }
        for _ in 0..<Int(SeedPlan.every) { plan.plan(sn); _ = Codec.decode(Codec.encodeSnapshot(sn, seedMask: plan.mask), seeds: fresh) }
        check(fresh.count == 30, "round robin: every seed within \(SeedPlan.every) snapshots (\(fresh.count))")
        if case .snapshot(let o)? = Codec.decode(d) { check(o.chars.count == sn.chars.count, "decode without a cache keeps everyone") }
        var sn2 = sn
        var nc = CharSnap(); nc.id = 500; nc.arch = .teen; nc.seed = 4242
        sn2.chars.append(nc)
        plan.plan(sn2)
        check(plan.mask.last == true, "a new character's first snapshot carries its seed")
        plan.reset(); plan.plan(sn)
        check(plan.mask.allSatisfy { $0 }, "reset: everyone new again")
    }

    // snapshot budget with more characters: Black Friday + forced callouts (adds the monster, witnesses, stragglers,
    // couples, surges...), sent like GameSession does (20 Hz, SeedPlan) and read like a client (SeedCache)
    let bf = (0..<4).map { PlayerInfo(slot: $0, name: "P\($0)", look: Look(), bot: true, character: GuardCharacter(rawValue: UInt8($0)) ?? .terry,
                                      role: GuardRole(rawValue: UInt8($0 % 3)) ?? .newbie) }
    let big = Simulation(mall: Mall.shared, start: StartInfo(seed: 11, shift: 5, players: bf))
    for k in [IncKind.fight, .fight, .angryGuest, .mascot, .skaters, .influencer, .shoplifter, .tagger, .lotionGuy, .lostKid] { _ = Incidents.start(big.world, kind: k) }
    var bigMax = 0, bigChars = 0, firstSize = 0, sends = 0, plainMax = 0
    var plan = SeedPlan()
    let cache = SeedCache()
    let every = max(1, Int((Tune.tickRate / Tune.snapshotRate).rounded()))
    for t in 0..<(60 * 40) {
        big.tick(dt: 1 / Tune.tickRate, inputs: [:], actions: [])
        _ = big.takeEvents()
        if t % every == 0 {
            let s = big.snapshot()
            plan.plan(s)
            let d = Codec.encodeSnapshot(s, seedMask: plan.mask)
            sends += 1
            if sends == 1 { firstSize = d.count } else if d.count > bigMax { bigMax = d.count; bigChars = s.chars.count }
            plainMax = max(plainMax, Codec.encode(.snapshot(s)).count)
            if case .snapshot(let o)? = Codec.decode(d, seeds: cache) {
                if sends % 5 == 0 { cmpSnap(s, o) }
            } else { check(false, "black friday snapshot decode") }
        }
    }
    print("black friday snapshot max size: \(bigMax) bytes (\(bigChars) chars, \(big.snapshot().incs.count) incidents); first \(firstSize); every seed \(plainMax)")
    check(bigMax < 3000, "black friday snapshot under 3 KB (\(bigMax))")
    check(firstSize < 3600, "black friday first snapshot (every seed) under 3.6 KB (\(firstSize))")
    for n in [64, 80] {
        var worst = 0
        for _ in 0..<12 { worst = max(worst, Codec.encode(.snapshot(randSnap(chars: n))).count) }
        sizes["snapshot(\(n) chars)"] = worst
    }
    check((sizes["snapshot(64 chars)"] ?? 99999) < 3000, "64-char random snapshot under 3 KB")
}

// pure garbage
for _ in 0..<500 { _ = Codec.decode(Data((0..<ri(300)).map { _ in UInt8(ri(256)) })) }
check(Codec.decode(Data()) == nil, "empty decodes to nil")
check(Codec.decode(Data([99, 1])) == nil, "wrong version")
check(Codec.version == 2, "protocol version 2")
var v1 = Codec.encode(.ping(1, 2)); v1[v1.startIndex] = 1
check(Codec.decode(v1) == nil, "a v1 phone's bytes are rejected")

print("encoded sizes (max seen, bytes):")
for (k, v) in sizes.sorted(by: { $0.key < $1.key }) { print("  \(k): \(v)") }
check((sizes["snapshot(50 chars)"] ?? 99999) < 3000, "50-char snapshot under 3 KB")
print("\(checks) checks, \(failures) failures")
if failures > 0 { print("HEADLESS NET FAILED"); exit(1) }
print("HEADLESS NET OK")
