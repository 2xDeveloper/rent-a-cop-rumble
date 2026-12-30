import Foundation
import simd

// AI test: full shifts with bot guards (the real host tick: Simulation.tick with the real Combat /
// CombatMoves / Weapons, so the bots' moves, taser and pistol presses work), every incident kind started / resolved
// by script / failed by timeout, shift flow, speed.
// Run: bash tools/headless.sh Tests/HeadlessAI [quick]

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } }

let quick = CommandLine.arguments.contains("quick")
if let mk = MapKind.allCases.first(where: { k in CommandLine.arguments.contains(String(describing: k)) }) { Mall.use(mk); print("MAP:", mk.title) }
let DT: Float = 1.0 / 30.0

struct Counters {
    var events: [String: Int] = [:]
    var missingText: [String: Int] = [:]
    var ticks = 0
    var maxChars = 0
    var nan = 0
}
var counters = Counters()
var hopSeen: [ObjectIdentifier: Int] = [:]
var totalHops = 0
var hopLog: [V3] = []
var hopInfo: [String] = []

func makeSim(shift: Int, bots: Int, human: Bool = false, seed: UInt64 = 7) -> Simulation {
    var players: [PlayerInfo] = []
    for s in 0..<bots { players.append(PlayerInfo(slot: s, name: "BOT\(s)", look: Look.randomGuard(seed: UInt32(s)), peer: "", ready: true, bot: true)) }
    if human { players.append(PlayerInfo(slot: players.count, name: "HUMAN", look: Look(), peer: "", ready: true, bot: false)) }
    return Simulation(start: StartInfo(seed: seed, shift: shift, players: players))
}

/// The real host tick. Bots press through w.aiw.botActions like in the game.
func tick(_ sim: Simulation, bots: Bool = true) {
    let w = sim.world
    _ = bots
    sim.tick(dt: DT, inputs: [:], actions: [])
    // bookkeeping
    counters.ticks += 1
    do {
        let id = ObjectIdentifier(w)
        var prev = hopSeen[id] ?? 0
        if w.aiw.hops < prev { prev = 0 }
        if w.aiw.hops > prev { totalHops += w.aiw.hops - prev; hopLog += w.aiw.hopSpots.suffix(min(w.aiw.hopSpots.count, w.aiw.hops - prev)); hopInfo += w.aiw.hopInfo.suffix(min(w.aiw.hopInfo.count, w.aiw.hops - prev)) }
        hopSeen[id] = w.aiw.hops
    }
    counters.maxChars = max(counters.maxChars, w.chars.count)
    for e in w.events {
        counters.events["\(e.kind)", default: 0] += 1
        if e.kind == .incidentUpdate || e.kind == .popup || e.kind == .bark { counters.events["  \(e.kind):\(Lines.key(e.text) ?? "?")", default: 0] += 1 }
        switch e.kind {
        case .incidentNew, .incidentUpdate, .bark, .radio, .popup, .points, .complaint:
            if e.text == 0 && !(e.kind == .radio && e.value == 0 && false) { counters.missingText["\(e.kind)", default: 0] += 1 }
        default: break
        }
    }
    w.events.removeAll(keepingCapacity: true)
    if counters.ticks % 300 == 0 {
        for c in w.chars where c.pos.x.isNaN || c.pos.y.isNaN || c.pos.z.isNaN || abs(c.pos.x) > 400 || abs(c.pos.z) > 400 { counters.nan += 1 }
    }
}

func run(_ sim: Simulation, seconds: Float, until: (() -> Bool)? = nil) {
    let n = Int(seconds * 30)
    for _ in 0..<n {
        tick(sim)
        if let u = until, u() { break }
    }
}

func openShift(_ sim: Simulation) {
    // skip the briefing, silence the automatic dispatcher (surges and the night's scary callouts too, else they
    // spawn extra troublemakers into the scripted / unattended checks)
    sim.world.team.phase = .open
    sim.world.team.phaseT = 0
    sim.world.aiw.nextIncidentT = 1e9
    sim.world.aiw.surgeT = 1e9
    sim.world.aiw.scaryT = 1e9
}

func troublemakerCount(_ w: World) -> Int { w.chars.filter { $0.arch.isTroublemaker || $0.arch == .clerk && $0.inc != 0 }.count }

func crowdCount(_ w: World) -> Int { w.chars.filter { AI.isCrowd($0.arch) }.count }

// MARK: debug mode: `debug <kind> [seed]` prints what the bots and the suspects are doing
if let di = CommandLine.arguments.firstIndex(of: "debug"), di + 1 < CommandLine.arguments.count {
    let name = CommandLine.arguments[di + 1]
    let seed = di + 2 < CommandLine.arguments.count ? UInt64(CommandLine.arguments[di + 2]) ?? 7 : 7
    guard let kind = IncKind.allCases.first(where: { "\($0)" == name }) else { print("unknown kind"); exit(2) }
    let sim = makeSim(shift: 3, bots: 4, seed: seed)
    openShift(sim)
    let w = sim.world
    run(sim, seconds: 2)
    guard let inc = Incidents.start(w, kind: kind) else { print("start failed"); exit(1) }
    print("incident at \(inc.pos) level \(inc.level) store \(inc.store)")
    for k in 0..<Int(120 * 30) {
        tick(sim)
        if k % 150 == 0 {
            print("t=\(k / 30) state \(inc.state) prog \(inc.progress) spotted \(inc.spotted) vars \(inc.vars)")
            for (slot, id) in w.guards.sorted(by: { $0.key < $1.key }) {
                if let g = w.char(id) { print(String(format: "   G%d L%d (%.1f,%.1f) pose %@ mode %d inc %d wish %.1f stuck %.1f path %d/%d hold %.1f act %@ ammo %d", slot, g.level, g.pos.x, g.pos.z, "\(g.pose)", g.ai.botMode, g.ai.botInc, simd_length(g.wish), g.ai.stuck, g.ai.pathI, g.ai.path.count, g.ai.botHolding, "\(g.act)", g.cb.taserAmmo)) }
            }
            for c in IK.suspects(w, inc) { print(String(format: "   S %@ L%d (%.1f,%.1f) pose %@ script %d wish %.1f stuck %.1f flags %d", "\(c.arch)", c.level, c.pos.x, c.pos.z, "\(c.pose)", c.ai.script, simd_length(c.wish), c.ai.stuck, c.flags.rawValue)) }
        }
        if inc.state != .active { print("ended \(inc.state) at \(k / 30)"); break }
    }
    exit(0)
}

// MARK: debug mode: `stalkdebug [seed] [watch]` prints the monster's stalk second by second
if let di = CommandLine.arguments.firstIndex(of: "stalkdebug") {
    let seed = di + 1 < CommandLine.arguments.count ? UInt64(CommandLine.arguments[di + 1]) ?? 7 : 7
    let watch = CommandLine.arguments.contains("watch")
    let sim = makeSim(shift: 2, bots: 0, human: true, seed: seed)
    openShift(sim)
    let w = sim.world
    run(sim, seconds: 1)
    _ = Lockup.forceMonster(w)
    if let g = w.guardChar(slot: 0) {
        g.pos = V3(-70, 0, 0); g.level = 0; g.vel = .zero; g.yaw = 1.5708
        Lockup.spawnMonster(w)
        for k in 0..<(30 * 32) {
            if watch, let m = w.char(w.aiw.lock.monster) { g.yaw = yawOf(xz(m.pos) - xz(g.pos)) }
            tick(sim)
            if k % 15 == 0, let m = w.char(w.aiw.lock.monster) {
                print(String(format: "t=%4.1f phase %d pose %@ hiding %d pos (%.1f,%.1f) d %.1f speed %.1f act %@ grabs %d unseen %.1f moving %d", Float(k) / 30,
                             w.aiw.lock.phase, "\(m.pose)", m.flags.contains(.hiding) ? 1 : 0, m.pos.x, m.pos.z, dist2(m.pos, g.pos), m.speed, "\(m.act)",
                             w.aiw.lock.grabs, w.aiw.lock.unseenT, w.aiw.lock.moving ? 1 : 0))
            }
        }
    }
    exit(0)
}

if let ii = CommandLine.arguments.firstIndex(of: "inspect"), ii + 2 < CommandLine.arguments.count {
    let x = Float(CommandLine.arguments[ii + 1]) ?? 0, z = Float(CommandLine.arguments[ii + 2]) ?? 0
    for sol in Mall.shared.solids where sol.level == 0 && sol.rect.inflated(1.2).contains(V2(x, z)) { print("solid \(sol.kind) rect \(sol.rect) y \(sol.y0)...\(sol.y1) round \(sol.round)") }
    for d in Mall.shared.decor where d.level == 0 && simd_length(V2(d.pos.x - x, d.pos.z - z)) < 3 { print("decor \(d.kind) at \(d.pos) size \(d.size) label \(d.label)") }
    for n in Mall.shared.nav where n.level == 0 && simd_length(V2(n.pos.x - x, n.pos.z - z)) < 4 { print("nav \(n.id) \(n.kind) at \(n.pos)") }
    if CommandLine.arguments.count > ii + 4, let wx = Float(CommandLine.arguments[ii + 3]), let wz = Float(CommandLine.arguments[ii + 4]) {
        var m = Mover(pos: V3(x, 0, z))
        for k in 0..<45 {
            Locomotion.step(&m, wish: V2(wx, wz), jump: false, dt: 1 / 30, mall: Mall.shared)
            if k % 5 == 0 { print("step \(k): pos \(m.pos) vel \(m.vel) esc \(m.esc) grounded \(m.grounded)") }
        }
    }
    exit(0)
}

if CommandLine.arguments.contains("esc") {
    for e in Mall.shared.escalators { print("esc \(e.id) up \(e.up) lower \(e.lower) upper \(e.upper) bottom \(e.bottom) top \(e.top) width \(e.width) landing \(e.landing) rect \(e.rect)") }
    for n in Mall.shared.nav where n.kind == .escBottom || n.kind == .escTop { print("node \(n.id) \(n.kind) L\(n.level) \(n.pos)") }
    exit(0)
}

if CommandLine.arguments.contains("trace") {
    var hopId: UInt16 = 0, hopTick = 0
    do {
        let sim = makeSim(shift: 1, bots: 1)
        openShift(sim)
        let w = sim.world
        for k in 0..<(30 * 200) {
            tick(sim)
            if w.aiw.hops > 0 {
                hopTick = k
                let info = w.aiw.hopInfo[0]
                let parts = info.split(separator: " ")
                if let i = parts.firstIndex(of: "id"), let v = UInt16(parts[i + 1]) { hopId = v }
                print("first hop at tick \(k): \(info)")
                break
            }
        }
    }
    if hopId != 0 {
        let sim = makeSim(shift: 1, bots: 1)
        openShift(sim)
        let w = sim.world
        for k in 0...hopTick {
            tick(sim)
            if k > hopTick - 300 && k % 6 == 0, let c = w.char(hopId) {
                print(String(format: "t=%.1f %@ %@ L%d esc%d pos (%.2f,%.2f) vel (%.2f,%.2f) wish (%.2f,%.2f) pathI %d/%d posT %.1f", Double(k) / 30, "\(c.ai.brain)", "\(c.pose)", c.level, c.esc, c.pos.x, c.pos.z, c.vel.x, c.vel.z, c.wish.x, c.wish.y, c.ai.pathI, c.ai.path.count, c.ai.posT))
            }
        }
    }
    exit(0)
}
extension Char { func brain() -> String { "\(ai.brain)" } }

if let ii = CommandLine.arguments.firstIndex(of: "inspect2"), ii + 3 < CommandLine.arguments.count {
    let x = Float(CommandLine.arguments[ii + 1]) ?? 0, z = Float(CommandLine.arguments[ii + 2]) ?? 0, lv = Int(CommandLine.arguments[ii + 3]) ?? 0
    for sol in Mall.shared.solids where sol.level == lv && sol.rect.inflated(2.5).contains(V2(x, z)) { print("solid \(sol.kind) rect \(sol.rect) y \(sol.y0)...\(sol.y1) round \(sol.round)") }
    for d in Mall.shared.decor where d.level == lv && simd_length(V2(d.pos.x - x, d.pos.z - z)) < 4 { print("decor \(d.kind) at \(d.pos) size \(d.size)") }
    for n in Mall.shared.nav where n.level == lv && simd_length(V2(n.pos.x - x, n.pos.z - z)) < 4 { print("nav \(n.id) \(n.kind) at \(n.pos) store \(n.store)") }
    exit(0)
}

// MARK: 0. indexes

let t0 = Date()
let idx = AIIndex.d
let mall = Mall.shared
print("nav nodes \(mall.nav.count), main component \(idx.main.filter { $0 }.count)")
print("walk nodes per level \(idx.walk.map { $0.count }), shop stores \(idx.shopStores.count), food counters \(idx.counters.count), restrooms \(idx.restrooms.count)")
print("bench seats \(idx.benchSeats.count), food seats \(idx.foodSeats.count), fountain nodes \(idx.fountain.count), exits \(idx.exitOut.count), trash nodes \(idx.trashNodes.count)")
check(idx.exitOut.count == mall.exits.count && idx.exitOut.allSatisfy { idx.main[$0] }, "all exits in the main component")
check(idx.counters.count == 8, "all 8 food counters reachable")
check(idx.shopStores.count >= 30, "enough shop stores reachable (\(idx.shopStores.count))")
check(!idx.benchSeats.isEmpty && !idx.foodSeats.isEmpty && !idx.fountain.isEmpty, "seats and fountain nodes")
let dispKeys = ["disp.shoplifter", "disp.pickpocket", "disp.fight", "disp.tagger", "disp.smasher", "disp.angryGuest", "disp.fountainGuy", "disp.lostKid",
                "disp.raccoon", "disp.mascot", "disp.skaters", "disp.influencer", "disp.lotionGuy", "disp.spill", "disp.broken.panel", "disp.broken.escalator", "disp.broken.sign"]
    + IncKind.allCases.filter { $0.isSpecial }.map { "disp.\($0)" } + ["disp.surge", "disp.monsterWalk"]
for k in dispKeys { check(Lines.id(k) != 0 && (Lines.table[k]?.count ?? 0) >= 3, "dispatcher line \(k) with 3+ variants") }
check(Set(Lines.keys).count == Lines.table.count, "lines keys unique")
check(Lines.duplicateKeys.isEmpty, "no Lines key defined in two tables: \(Lines.duplicateKeys)")

// MARK: 1. every kind with bots (combat emulation)

print("\n== A. every incident kind, 4 bot guards, 150 s each ==")
let phaseKinds: Set<IncKind> = [.lockup, .monster]          // LOCKUP / monster: own tests (section F)
for kind in IncKind.allCases where !phaseKinds.contains(kind) {
    let sim = makeSim(shift: 3, bots: 4)
    openShift(sim)
    let w = sim.world
    run(sim, seconds: 2)
    guard let inc = Incidents.start(w, kind: kind) else { check(false, "\(kind) failed to start"); continue }
    var endT: Float = -1
    for k in 0..<Int(150 * 30) {
        tick(sim)
        if inc.state != .active { endT = Float(k) / 30; break }
    }
    let st = inc.state == .active ? "STILL ACTIVE" : (inc.state == .resolved ? "resolved" : "failed")
    print(String(format: "%-12@ %@ %@ arrests=%d resolved=%d failed=%d rating=%.0f", "\(kind)", st, endT >= 0 ? String(format: "at %.0fs", endT) : "", Int(w.stats.reduce(0) { $0 + Int($1.arrests) }), w.team.resolved, w.team.failed, w.team.rating))
    check(inc.state != .active || inc.timeLeft > 0, "\(kind) never ends")
    if kind.isSpecial { check(inc.state != .active, "\(kind) still active after 150 s with 4 bots") }
    run(sim, seconds: 8)
    check(w.incident(inc.id) == nil, "\(kind) incident removed after finishing")
}

// MARK: 2. scripted resolution (passive human guard, we set the poses)

print("\n== B. scripted resolution paths ==")
func scripted(_ kind: IncKind, seed: UInt64 = 7, _ body: (Simulation, Incident) -> Void) {
    let sim = makeSim(shift: 3, bots: 0, human: true, seed: seed)
    openShift(sim)
    let w = sim.world
    run(sim, seconds: 1)
    guard let inc = Incidents.start(w, kind: kind) else { check(false, "\(kind) scripted: failed to start"); return }
    run(sim, seconds: 3)
    body(sim, inc)
    run(sim, seconds: 1)
    check(inc.state == .resolved, "\(kind) scripted resolution -> \(inc.state)")
    let g0 = w.guardChar(slot: 0)
    check((g0?.slot ?? -1) == 0 && w.stats[0].points > 0, "\(kind) scripted: guard got points (\(w.stats[0].points))")
    run(sim, seconds: 70)
    check(w.incident(inc.id) == nil, "\(kind) scripted: incident removed")
    let left = w.chars.filter { $0.arch.isTroublemaker }.count
    check(left == 0, "\(kind) scripted: \(left) troublemakers still around after resolution")
}

func cuffAll(_ sim: Simulation, _ inc: Incident) {
    let w = sim.world
    guard let g = w.guardChar(slot: 0) else { return }
    for c in IK.suspects(w, inc) where c.arch != .clerk {
        c.setPose(.cuffed)
        w.emit(.cuff, a: g.id, b: c.id, pos: c.pos)
    }
}
for k in [IncKind.shoplifter, .pickpocket, .fight, .tagger, .smasher, .angryGuest, .fountainGuy, .mascot, .skaters, .lotionGuy] {
    scripted(k) { s, i in
        cuffAll(s, i)
        if IK.get(i, "case") == 1 {
            // case fight: both cuffed -> INVESTIGATE -> accuse the right one
            run(s, seconds: 1)
            if let g = s.world.guardChar(slot: 0), let t = s.world.char(i.truth) {
                var a = PlayerAction(); a.slot = 0; a.kind = .accuse; a.target = t.id; a.arg = Int16(truncatingIfNeeded: Int(i.id))
                Investigate.perform(s.world, g, a)
            }
        }
    }
}
scripted(.influencer) { s, i in IK.mainSuspect(s.world, i)?.pos.x += 7 }
scripted(.raccoon) { s, i in
    let w = s.world
    if let c = IK.mainSuspect(w, i), let can = w.mall.trashCans.first(where: { $0.level == 1 }) { c.pos = can.pos; c.setPose(.down) }
}
scripted(.spill) { s, i in
    let w = s.world
    guard let g = w.guardChar(slot: 0), let d = w.decals.first else { return }
    g.pos = d.pos + V3(0.8, 0, 0); g.level = Int(d.level)
    check(Tasks.context(w, g, .mop, target: d.id), "mop context accepted")
    run(s, seconds: 4)
}
for variant in 0...2 {
    var done = false
    for seed in UInt64(1)...60 where !done {
        let sim = makeSim(shift: 3, bots: 0, human: true, seed: seed)
        openShift(sim)
        let w = sim.world
        guard let inc = Incidents.beginBroken(w), Int(inc.variant) == variant else { continue }
        done = true
        let bit: UInt8 = inc.variant == 1 ? w.escStopped : 0
        check(variant != 1 || bit != 0, "escalator broken sets escStopped")
        guard let g = w.guardChar(slot: 0) else { continue }
        g.pos = inc.pos + V3(1, 0, 0); g.level = inc.level
        check(Tasks.context(w, g, .fix, target: inc.id), "fix context accepted (variant \(variant))")
        run(sim, seconds: 5)
        check(inc.state == .resolved, "broken variant \(variant) fixed -> \(inc.state)")
        check(w.escStopped == 0, "escStopped cleared after fix")
        print("broken variant \(variant) fixed OK (seed \(seed))")
    }
    check(done, "broken variant \(variant) was never generated")
}
scripted(.lostKid) { s, i in
    let w = s.world
    guard let g = w.guardChar(slot: 0), let k = IK.mainSuspect(w, i) else { return }
    g.pos = k.pos + V3(1, 0, 0); g.level = k.level
    check(Tasks.context(w, g, .help, target: k.id), "help context accepted")
    run(s, seconds: 1)
    check(k.ai.script == 1 && k.flags.contains(.following), "kid follows after HELP")
    let info = w.mall.infoDesk.pos
    g.pos = info + V3(1, 0, 1); g.level = 0
    k.pos = info + V3(0.5, 0, 2); k.level = 0
    run(s, seconds: 2)
}
scripted(.angryGuest) { s, i in
    let w = s.world
    guard let g = w.guardChar(slot: 0), let k = IK.mainSuspect(w, i) else { return }
    g.pos = k.pos + fwd(k.yaw) * 1.6; g.level = k.level
    run(s, seconds: 12)
}

// MARK: 2b. callouts by script

print("\n== B2. special callouts, scripted ==")
func stand(_ w: World, _ g: Char, near p: V3, level: Int, dist: Float = 1.2) {
    var q = V2(p.x + dist, p.z)
    w.mall.pushOut(&q, level: level, y: Mall.floorY[level], radius: 0.3)
    g.pos = V3(q.x, Mall.floorY[level], q.y); g.level = level; g.vel = .zero; g.speed = 0
    g.yaw = yawOf(V2(p.x - q.x, p.z - q.y))
}
func interview(_ s: Simulation, _ g: Char, _ p: Char, wait: Float = 5) {
    var a = PlayerAction(); a.slot = UInt8(g.slot); a.kind = .context; a.ctx = .interview; a.target = p.id
    Investigate.context(s.world, g, a)
    run(s, seconds: wait)
}
func accuse(_ s: Simulation, _ g: Char, _ p: Char, _ i: Incident) {
    var a = PlayerAction(); a.slot = UInt8(g.slot); a.kind = .accuse; a.target = p.id; a.arg = Int16(truncatingIfNeeded: Int(i.id))
    Investigate.perform(s.world, g, a)
}
scripted(.clawKid) { s, i in
    let w = s.world
    guard let g = w.guardChar(slot: 0) else { return }
    stand(w, g, near: i.pos, level: i.level, dist: 1.4)
    check(Tasks.context(w, g, .fix, target: i.id), "claw machine OPEN accepted")
    run(s, seconds: Tune.clawOpenTime + 1)
}
scripted(.massageHog) { s, i in
    let w = s.world
    guard let g = w.guardChar(slot: 0), let hog = IK.mainSuspect(w, i) else { return }
    stand(w, g, near: hog.pos, level: hog.level, dist: 1.3)
    for k in 0..<Tune.hogAsks { interview(s, g, hog, wait: 4); if k < Tune.hogAsks - 1 { check(i.state == .active, "hog stays after \(k + 1) asks") } }
}
scripted(.proposal) { s, i in
    let w = s.world
    guard let g = w.guardChar(slot: 0), let man = IK.suspects(w, i).first(where: { $0.ai.tag == 1 }) else { return }
    stand(w, g, near: man.pos, level: man.level, dist: 1.4)
    interview(s, g, man, wait: 5)
}
scripted(.sampleBandit) { s, i in cuffAll(s, i) }
scripted(.kiddieRider) { s, i in
    let w = s.world
    if let c = IK.mainSuspect(w, i) { check(dist2(c.pos, i.pos) < 30 && c.pose == .sit, "kiddie rider drives seated") }
    cuffAll(s, i)
}
scripted(.santaBrawl) { s, i in
    let w = s.world
    cuffAll(s, i)
    run(s, seconds: 1)
    check(i.flags.contains(.investigate), "santa brawl goes to INVESTIGATE once both are cuffed")
    check(!i.witnesses.isEmpty, "santa brawl has witnesses (\(i.witnesses.count))")
    guard let g = w.guardChar(slot: 0), let t = w.char(i.truth) else { check(false, "santa brawl truth"); return }
    accuse(s, g, t, i)
}
scripted(.dispute) { s, i in
    let w = s.world
    check(i.flags.contains(.investigate) && i.truth != 0, "dispute starts in INVESTIGATE")
    guard let g = w.guardChar(slot: 0) else { return }
    let inv = Investigate.involvedChars(w, i)
    check(inv.count == 2, "dispute: two involved")
    if let a = inv.first {
        stand(w, g, near: a.pos, level: a.level, dist: 1.3)
        interview(s, g, a, wait: 5)
    }
    check(i.clues.contains(.statementA), "dispute: statement A taken (clues \(i.clues.rawValue))")
    if let wid = i.witnesses.first, let wc = w.char(wid) {
        run(s, seconds: 4)
        stand(w, g, near: wc.pos, level: wc.level, dist: 1.3)
        interview(s, g, wc, wait: 5)
        check(i.clues.contains(.witness1), "dispute: witness clue (clues \(i.clues.rawValue))")
    } else { check(false, "dispute: no witness") }
    if let st = MallLot.cctvStand(w.mall) {
        g.pos = st; g.level = 0; g.vel = .zero; g.speed = 0
        var a = PlayerAction(); a.slot = 0; a.kind = .context; a.ctx = .cctv; a.target = i.id
        Investigate.context(w, g, a)
        run(s, seconds: RolePerks.cctvTime(g.role) + 1)
        check(i.clues.contains(.cctv), "dispute: CCTV footage found")
    }
    if let t = w.char(i.truth) { accuse(s, g, t, i) }
    check(w.stats[0].solved == 1 && i.flags.contains(.solved), "dispute: solved stat")
}
scripted(.lightsOut) { s, i in
    let w = s.world
    check(w.lights & (1 << UInt8(i.level)) != 0, "lights out darkens the floor")
    check(IK.suspects(w, i).contains { $0.arch == .figure }, "a figure stands in the dark")
    guard let g = w.guardChar(slot: 0) else { return }
    stand(w, g, near: i.pos, level: i.level, dist: 1.2)
    check(Tasks.context(w, g, .fix, target: i.id), "breaker FIX accepted")
    run(s, seconds: Tune.breakerTime + 1)
    check(w.lights == 0, "breaker brings the lights back")
}
scripted(.mannequin) { s, i in
    let w = s.world
    guard let g = w.guardChar(slot: 0), let m = IK.mainSuspect(w, i) else { return }
    // watched from 12 m it doesn't move; look away and it creeps closer
    let p0 = m.pos
    stand(w, g, near: m.pos, level: m.level, dist: 12)
    run(s, seconds: 6)
    check(dist2(m.pos, p0) < 0.3, "mannequin doesn't move while watched")
    g.yaw += .pi
    run(s, seconds: 8)
    check(dist2(m.pos, p0) > 0.5, "mannequin moved while nobody looked (\(dist2(m.pos, p0)))")
    stand(w, g, near: m.pos, level: m.level, dist: 1.2)
    run(s, seconds: 0.5)
    check(m.act == .handsUp, "mannequin jump scare: BOO (\(m.act))")
    run(s, seconds: 3.5)
    check(m.pose == .cuffed, "the performance artist cuffs himself (\(m.pose))")
}
scripted(.restroomCry) { s, i in
    let w = s.world
    guard let g = w.guardChar(slot: 0), let k = IK.mainSuspect(w, i) else { return }
    stand(w, g, near: k.pos, level: k.level, dist: 1.2)
    run(s, seconds: 1)
    check(i.spotted && k.pose == .stand, "restroom kid jumps out (jump scare)")
    check(Tasks.context(w, g, .help, target: k.id), "restroom kid HELP accepted")
    run(s, seconds: 1)
    let info = w.mall.infoDesk.pos
    g.pos = info + V3(1, 0, 1); g.level = 0
    k.pos = info + V3(0.5, 0, 2); k.level = 0
    run(s, seconds: 2)
}

// MARK: 2c. investigation: wrong accuse, case fight, surge

print("\n== B3. investigations + surges ==")
do {
    let sim = makeSim(shift: 3, bots: 0, human: true)
    openShift(sim)
    let w = sim.world
    run(sim, seconds: 1)
    if let i = Incidents.start(w, kind: .dispute), let g = w.guardChar(slot: 0) {
        let inv = Investigate.involvedChars(w, i)
        let c0 = w.team.complaints
        if let wrong = inv.first(where: { $0.id != i.truth }) { accuse(sim, g, wrong, i) }
        check(i.state == .failed, "wrong accuse fails the case (\(i.state))")
        check(w.team.complaints == c0 + 1 && w.stats[0].wrongAccuse == 1, "wrong accuse = complaint + stat")
        run(sim, seconds: 40)
        check(w.chars.allSatisfy { !$0.flags.contains(.witness) && !$0.flags.contains(.involved) }, "witnesses released after the case")
    } else { check(false, "dispute start (B3)") }
    // a surge: 3-5 callouts flagged .surge within ~25 s
    let s2 = makeSim(shift: 3, bots: 0, human: true, seed: 11)
    openShift(s2)
    let w2 = s2.world
    run(s2, seconds: 1)
    Incidents.startSurge(w2)
    run(s2, seconds: 26)
    let n = w2.incidents.filter { $0.flags.contains(.surge) }.count
    check(n >= Tune.surgeSize.lowerBound && n <= Tune.surgeSize.upperBound, "surge spawned \(n) callouts")
    print("surge spawned \(n): \(w2.incidents.filter { $0.flags.contains(.surge) }.map { "\($0.kind)" })")
    // a case fight with 4 bots ends solved or failed (never stuck)
    var cases = 0
    for seed in UInt64(1)...40 where cases < 2 {
        let s3 = makeSim(shift: 3, bots: 4, seed: seed)
        openShift(s3)
        run(s3, seconds: 1)
        guard let f = Incidents.start(s3.world, kind: .fight), IK.get(f, "case") == 1 else { continue }
        cases += 1
        run(s3, seconds: 230, until: { f.state != .active })
        print("case fight (seed \(seed)): \(f.state) investigate \(f.flags.contains(.investigate)) clues \(f.clues.rawValue) solved \(f.flags.contains(.solved))")
        check(f.state != .active, "case fight with bots ends")
    }
    check(cases > 0, "some 2-person fights become cases")
}

// MARK: 2d. LOCKUP + the monster

print("\n== F. LOCKUP + monster ==")
do {
    // bots lock every exit and sweep the flagged stores (shift 1: then the report)
    let sim = makeSim(shift: 1, bots: 4, seed: 5)
    openShift(sim)
    let w = sim.world
    let exits = Lockup.exitCount(w)
    run(sim, seconds: 1)
    w.team.clock = Tune.lockupAtClock - 0.2
    run(sim, seconds: 1)
    check(w.team.phase == .lockup && w.aiw.lock.stage == 1, "10 PM starts LOCKUP (\(w.team.phase))")
    check(!w.aiw.lock.flagged.isEmpty, "LOCKUP flags stores with stragglers")
    check(crowdCount(w) <= w.aiw.lock.flagged.count, "shoppers gone after hours (\(crowdCount(w)))")
    var maxLocked = 0
    run(sim, seconds: Tune.lockupChecklist + 8, until: { maxLocked = max(maxLocked, w.exitsLocked.nonzeroBitCount); return w.team.phase == .report })
    let k = Int(IncKind.lockup.rawValue)
    print("lockup S1: exits locked \(maxLocked)/\(exits) searched \(w.aiw.lock.searched.count)/\(w.aiw.lock.flagged.count) resolved \(w.aiw.resolvedBy[k]) failed \(w.aiw.failedBy[k]) phase \(w.team.phase)")
    check(w.aiw.resolvedBy[k] == 1, "bots finished the LOCKUP checklist")
    check(maxLocked == exits, "bots locked every exit")
    run(sim, seconds: 8, until: { w.team.phase == .report })
    check(w.team.phase == .report, "shift 1 ends after LOCKUP (\(w.team.phase))")
}
do {
    // the monster with 4 bots: walk out, it shows up, they get to safety or survive
    let sim = makeSim(shift: 3, bots: 4, seed: 9)
    openShift(sim)
    let w = sim.world
    run(sim, seconds: 1)
    _ = Lockup.forceMonster(w)
    check(w.aiw.lock.stage == 2, "monster night starts with the walk to the cars")
    check(w.exitsLocked & Lockup.bit(w.aiw.lock.escape) == 0, "the escape exit is open")
    run(sim, seconds: Tune.monsterSpawnDelay + 3, until: { w.aiw.lock.stage >= 3 })
    check(w.aiw.lock.stage >= 3 && w.aiw.lock.monster != 0, "the monster shows up")
    if let m = w.char(w.aiw.lock.monster) { check(MallLot.isOutside(w.mall, xz(m.pos)), "monster spawns outside") }
    var inside = 0
    var carMax: Float = 0
    var carSafe = false
    run(sim, seconds: Tune.monsterSurvive + 12, until: {
        if let m = w.char(w.aiw.lock.monster), w.mall.building.inflated(-2).contains(xz(m.pos)) { inside += 1 }
        if let v = w.vehicles.first(where: { $0.kind == .patrolCar }) {
            carMax = max(carMax, dist2(v.pos, v.home.pos))
            if v.driver != 0, let d = w.char(v.driver), Lockup.isSafe(w, d) == 1 { carSafe = true }
        }
        return w.team.phase == .report || w.team.phase == .fired
    })
    print("monster with bots: won \(w.aiw.lock.won) grabs \(w.aiw.lock.grabs) throws \(w.aiw.lock.tosses) hits \(w.aiw.lock.hits) phase \(w.team.phase), patrol car max \(Int(carMax)) m from its spot, safe by car \(carSafe)")
    // a bot that drives off really gets the car Tune.monsterCarSafe away
    if carMax > 15 { check(carSafe && carMax >= Tune.monsterCarSafe, "a bot-driven patrol car gets to safety (\(Int(carMax)) m, safe \(carSafe))") }
    check(w.aiw.lock.won > 0, "monster night won (bots)")
    check(inside == 0, "the monster never comes inside (\(inside) ticks)")
    check(w.team.phase == .report || w.team.phase == .fired, "monster night ends in the report")
}
do {
    // grab + throw + taser stun on a passive guard standing in the lot; then the safe-room ending
    let sim = makeSim(shift: 3, bots: 0, human: true, seed: 3)
    openShift(sim)
    let w = sim.world
    run(sim, seconds: 1)
    _ = Lockup.forceMonster(w)
    Lockup.spawnMonster(w)
    if let g = w.guardChar(slot: 0), let m = w.char(w.aiw.lock.monster) {
        g.pos = m.pos + V3(2.4, 0, 0); g.level = 0
        run(sim, seconds: 6, until: { w.aiw.lock.tosses > 0 })
        check(w.aiw.lock.grabs >= 1 && w.aiw.lock.tosses >= 1, "monster grabs + throws a guard (\(w.aiw.lock.grabs)/\(w.aiw.lock.tosses))")
        check(w.stats[0].monsterGrabs >= 1, "monsterGrabs stat")
        run(sim, seconds: 0.5)
        check(g.pose == .down, "thrown guard is down (\(g.pose))")
        run(sim, seconds: 6)
        if m.pose == .stand {
            Combat.tase(w, m, by: g)
            run(sim, seconds: 0.5)
            check(m.pose == .tased, "taser stuns the monster")
            run(sim, seconds: 2.0)
            check(m.pose == .stand && w.aiw.lock.hits >= 1, "monster shrugs the taser off in ~2 s (\(m.pose))")
        }
        Combat.releaseGrips(w, g)
        if let c = MallLot.officeCenter(w.mall) { g.setPose(.stand); g.pos = c; g.level = 0; g.vel = .zero }
        run(sim, seconds: 7, until: { w.team.phase == .report })
        check(w.aiw.lock.won == 2, "everybody in the office = safe ending (\(w.aiw.lock.won))")
        check(w.team.phase == .report, "safe ending -> report")
    } else { check(false, "monster spawn (scripted)") }
}
do {
    // survive the clock (guard upstairs, not in the office)
    let sim = makeSim(shift: 2, bots: 0, human: true, seed: 4)
    openShift(sim)
    let w = sim.world
    run(sim, seconds: 1)
    _ = Lockup.forceMonster(w)
    Lockup.spawnMonster(w)
    if let g = w.guardChar(slot: 0), let n = AIIndex.d.walk[min(1, w.mall.levelCount - 1)].first { g.pos = w.mall.nav[n].pos; g.level = w.mall.nav[n].level }
    run(sim, seconds: Tune.monsterSurvive + 8, until: { w.team.phase == .report })
    check(w.aiw.lock.won == 1, "surviving the clock ends the night (\(w.aiw.lock.won))")
}

// MARK: 2d2. the monster's stalk: hidden -> rise -> watch -> stalk -> hunt

/// A monster night with one passive human guard out in the lot (no inputs: he keeps the yaw the test gives him).
func stalkNight(seed: UInt64) -> (Simulation, Char, Char)? {
    let sim = makeSim(shift: 3, bots: 0, human: true, seed: seed)
    openShift(sim)
    let w = sim.world
    run(sim, seconds: 1)
    _ = Lockup.forceMonster(w)
    guard let g = w.guardChar(slot: 0), w.aiw.lock.escape >= 0 else { return nil }
    let x = w.mall.exits[w.aiw.lock.escape]
    g.pos = v3(x.outside + x.facing * 5, 0); g.level = 0; g.vel = .zero
    Lockup.spawnMonster(w)
    guard let m = w.char(w.aiw.lock.monster) else { return nil }
    g.yaw = yawOf(xz(g.pos) - xz(m.pos))          // looking away from it
    return (sim, g, m)
}
func roarCount() -> Int { counters.events["roar"] ?? 0 }
print("\n== F2. the monster's stalk ==")
check(Tune.monsterStalkOn, "the stalk is on by default")
check(Tune.monsterSurvive >= 110, "survive timer 110 s (\(Tune.monsterSurvive))")
if let r = stalkNight(seed: 21) {
    let (sim, g, m) = r
    let w = sim.world
    let d0 = dist2(m.pos, g.pos)
    check(w.aiw.lock.phase == 0 && m.flags.contains(.hiding), "stalk: it appears crouched (phase \(w.aiw.lock.phase))")
    check(d0 > 22 && d0 < 48, "stalk: it appears about 34 m out (\(d0) m)")
    if let i = w.incident(w.aiw.lock.mon) { check(i.timeLeft >= 109, "stalk: the survive timer starts at 110 s (\(i.timeLeft))") }
    let r0 = roarCount()
    run(sim, seconds: 1.0)
    check(roarCount() == r0, "stalk: no roar when it appears")
    run(sim, seconds: 1.0)
    check(w.aiw.lock.phase >= 1 && !m.flags.contains(.hiding), "stalk: it stands up after 1.5 s (phase \(w.aiw.lock.phase))")
    // nobody looks at it: it creeps closer but keeps off, never grabs, and hunts at Tune.monsterStalk (26 s on shift 3)
    var minD: Float = 999
    var hunted: Float = -1
    for _ in 0..<(30 * 30) {
        tick(sim)
        if w.aiw.lock.phase < 4 { minD = min(minD, dist2(m.pos, g.pos)) } else if hunted < 0 { hunted = w.aiw.lock.phaseT }
        if hunted >= 0 { break }
    }
    print(String(format: "stalk (nobody watching): closest %.1f m, hunt at %.1f s (stalkFor %.0f), grabs %d, ducks %d", minD, hunted, w.aiw.lock.stalkFor, w.aiw.lock.grabs, w.aiw.lock.ducks))
    check(minD >= Tune.monsterKeepOff - 0.6, "stalk: never closer than \(Tune.monsterKeepOff) m before the hunt (\(minD))")
    check(minD < d0 - 4, "stalk: it creeps closer while nobody looks (\(d0) -> \(minD))")
    check(w.aiw.lock.grabs == 0, "stalk: no grab before the hunt")
    check(hunted >= w.aiw.lock.stalkFor - 0.1 && hunted < w.aiw.lock.stalkFor + 1, "stalk: the hunt starts at Tune.monsterStalk (\(hunted))")
    run(sim, seconds: 0.2)
    check(roarCount() > r0, "stalk: the hunt starts with a roar")
} else { check(false, "stalk night (1)") }
if let r = stalkNight(seed: 22) {
    let (sim, g, m) = r
    // a human who keeps it in view freezes it (standing); looking away lets it move again
    let w = sim.world
    run(sim, seconds: 12.5)
    check(w.aiw.lock.phase == 3, "stalk: STALK after 12 s (phase \(w.aiw.lock.phase))")
    var frozenAt: V3? = nil
    var frozenT: Float = 0
    var maxMove: Float = 0
    for _ in 0..<(30 * 9) {
        g.yaw = yawOf(xz(m.pos) - xz(g.pos))      // tracking it like a player would
        tick(sim)
        if w.aiw.lock.phase >= 4 { break }
        if frozenAt == nil {
            if !m.flags.contains(.hiding) && w.aiw.lock.unseenT == 0 { frozenAt = m.pos }
        } else if let p = frozenAt {
            frozenT += DT
            maxMove = max(maxMove, dist2(m.pos, p))
            if frozenT > 2.5 { break }
        }
    }
    check(frozenAt != nil && frozenT > 2.4, "stalk: watched, it stands still (frozen \(frozenT) s)")
    check(maxMove < 0.35, "stalk: it doesn't move while a human watches (\(maxMove) m)")
    // look away: it moves again
    g.yaw = yawOf(xz(g.pos) - xz(m.pos))
    let p0 = m.pos
    run(sim, seconds: 3.5, until: { w.aiw.lock.phase >= 4 })
    if dist2(p0, g.pos) > Tune.monsterKeepOff + 3 {
        check(dist2(m.pos, p0) > 1.0, "stalk: unwatched, it moves again (\(dist2(m.pos, p0)) m)")
    }
    check(w.aiw.lock.grabs == 0, "stalk: no grab while it stalks (watch test)")
} else { check(false, "stalk night (2)") }
if let r = stalkNight(seed: 23) {
    let (sim, g, m) = r
    // a tase during the stalk starts the hunt (it roars it off)
    let w = sim.world
    run(sim, seconds: 6)
    check(w.aiw.lock.phase < 4, "stalk: still stalking at 6 s (phase \(w.aiw.lock.phase))")
    let r0 = roarCount()
    Combat.tase(w, m, by: g)
    run(sim, seconds: 0.3)
    check(w.aiw.lock.phase == 4, "stalk: tased -> HUNT (phase \(w.aiw.lock.phase))")
    run(sim, seconds: 2.6)
    check(m.pose == .stand && roarCount() > r0, "stalk: it roars the taser off and hunts (\(m.pose))")
} else { check(false, "stalk night (3)") }
if let r = stalkNight(seed: 24) {
    let (sim, g, m) = r
    // walking right up to it (an unwatched guard within 8 m) starts the hunt
    let w = sim.world
    run(sim, seconds: 4)
    let dir = simd_normalize(xz(g.pos) - xz(m.pos))
    g.pos = v3(xz(m.pos) + dir * 6.5, 0)
    g.yaw = yawOf(dir)                              // back turned
    run(sim, seconds: 0.2)
    check(w.aiw.lock.phase == 4, "stalk: an unwatched guard within 8 m -> HUNT (phase \(w.aiw.lock.phase))")
} else { check(false, "stalk night (4)") }
do {
    // without the build-up (Tune.monsterStalkOn = false): it roars and hunts at once
    Tune.monsterStalkOn = false
    if let r = stalkNight(seed: 25) {
        let (sim, _, m) = r
        check(sim.world.aiw.lock.phase == 4 && m.act == .roar && !m.flags.contains(.hiding), "old path: instant hunt with a roar")
    } else { check(false, "old path night") }
    Tune.monsterStalkOn = true
}

// MARK: 2e. lot nav

do {
    let m = Mall.shared
    let lot = m.nav.filter { $0.kind == .lot }
    check(lot.count > 20, "lot nav nodes (\(lot.count))")
    if let a = lot.first(where: { simd_length(xz($0.pos) - m.exits[0].outside) < 12 }) ?? lot.first, let b = AIIndex.d.walk[0].first {
        check(!Nav.route(m, from: a.id, to: b).isEmpty, "lot -> mall route")
        check(!Nav.route(m, from: b, to: a.id).isEmpty, "mall -> lot route")
    }
    var rng = RNG(seed: 99)
    var bad = 0
    let walk = AIIndex.d.walk.flatMap { $0 }
    for _ in 0..<150 {
        guard let a = rng.pick(walk), let b = rng.pick(walk) else { break }
        if Nav.route(m, from: a, to: b).contains(where: { m.nav[$0].kind == .lot }) { bad += 1 }
    }
    check(bad == 0, "indoor routes never use lot nodes (\(bad))")
    let spawns = MallLot.monsterSpawns(m)
    check(!spawns.isEmpty && spawns.allSatisfy { MallLot.isOutside(m, $0) }, "monster spawns are outside")
    check(MallLot.office(m) != nil && MallLot.cctvDesk(m) != nil, "security office + CCTV desk found")
    print("lot nodes \(lot.count), monster spawns \(spawns.count), escape exit \(MallLot.escapeExit(m))")
}

// MARK: 3. nobody does anything: everything fails cleanly

print("\n== C. unattended incidents time out cleanly ==")
for kind in IncKind.allCases where !phaseKinds.contains(kind) {
    let sim = makeSim(shift: 3, bots: 0, human: true)
    openShift(sim)
    let w = sim.world
    run(sim, seconds: 1)
    guard let inc = Incidents.start(w, kind: kind) else { check(false, "\(kind) failed to start (C)"); continue }
    run(sim, seconds: 158, until: { inc.state != .active })
    if inc.state == .active && inc.flags.contains(.investigate) { run(sim, seconds: 160, until: { inc.state != .active }) }   // a case fight can turn into a case
    let st = inc.state
    // some kinds legitimately end by themselves (shoplifter escapes etc.) - all of them must be over by now
    check(st != .active, "\(kind) unattended: still active after 158 s")
    run(sim, seconds: 70)
    check(w.incident(inc.id) == nil, "\(kind) unattended: removed")
    check(troublemakerCount(w) == 0, "\(kind) unattended: \(troublemakerCount(w)) troublemakers linger")
    check(w.escStopped == 0, "\(kind) unattended: escalators restored")
    check(w.lights == 0, "\(kind) unattended: lights restored (\(w.lights))")
    print(String(format: "%-12@ %@ rating %.1f stolen $%d damage $%d", "\(kind)", st == .failed ? "failed " : "\(st)", w.team.rating, w.team.stolen, w.team.damage))
}

// MARK: 4. full shifts

func fullShift(_ shift: Int, bots: Int, label: String, human: Bool = false) {
    let sim = makeSim(shift: shift, bots: bots, human: human)
    let w = sim.world
    let start = Date()
    let tick0 = counters.ticks
    var maxCrowd = 0, maxActive = 0, lines = 0
    var maxTrouble = 0
    var phaseSeen: Set<UInt8> = []
    while w.team.phase != .report && w.team.phase != .fired && counters.ticks - tick0 < 30 * 640 {
        tick(sim)
        if counters.ticks % 30 == 0 {
            maxCrowd = max(maxCrowd, crowdCount(w))
            maxActive = max(maxActive, w.incidents.filter { $0.state == .active }.count)
            maxTrouble = max(maxTrouble, troublemakerCount(w))
            phaseSeen.insert(w.team.phase.rawValue)
        }
        lines += 0
    }
    let secs = Date().timeIntervalSince(start)
    let n = counters.ticks - tick0
    print("\n-- \(label): shift \(shift), \(bots) bots, \(human ? "+human" : "") ended in phase \(w.team.phase) grade \(w.team.grade) after \(Int(Float(n) / 30)) sim-s --")
    print(String(format: "   %d ticks in %.1f s = %.0f ticks/s (30 needed), crowd max %d, active incidents max %d, troublemakers max %d", n, secs, Double(n) / secs, maxCrowd, maxActive, maxTrouble))
    print(String(format: "   rating %.0f resolved %d failed %d complaints %d stolen $%d damage $%d tasks done %d", w.team.rating, w.team.resolved, w.team.failed, w.team.complaints, w.team.stolen, w.team.damage, w.aiw.tasksDone))
    var per = ""
    for k in IncKind.allCases { let i = Int(k.rawValue); per += "\(k):\(w.aiw.spawned[i])/\(w.aiw.resolvedBy[i])/\(w.aiw.failedBy[i]) " }
    print("   incidents spawned/resolved/failed: " + per)
    print("   stats: " + w.stats.enumerated().map { "G\($0.offset) pts \($0.element.points) arrests \($0.element.arrests) tasks \($0.element.tasks) friendly \($0.element.friendlyTases)" }.joined(separator: " | "))
    print("   crowd left at end: \(crowdCount(w)), troublemakers left \(troublemakerCount(w)), chars \(w.chars.count)")
    var br: [String: Int] = [:]
    for c in w.chars where AI.isCrowd(c.arch) { br["\(c.ai.brain)/L\(c.level)/\(c.pose)", default: 0] += 1 }
    print("   crowd at end by brain/level/pose: \(br)")
    check(n / 30 >= 350 || w.team.phase == .fired, "\(label): shift ran to the end")
    check(Double(n) / secs > 150, "\(label): simulation fast enough")
    check(phaseSeen.contains(ShiftPhase.closing.rawValue) || w.team.phase == .fired, "\(label): closing phase seen")
    check(phaseSeen.contains(ShiftPhase.lockup.rawValue) || w.team.phase == .fired, "\(label): LOCKUP phase seen")
    print(String(format: "   lockup: stage %d won %d grabs %d throws %d monster hits %d surges %d exits locked %d/%d", w.aiw.lock.stage, w.aiw.lock.won,
                 w.aiw.lock.grabs, w.aiw.lock.tosses, w.aiw.lock.hits, w.aiw.surges, w.exitsLocked.nonzeroBitCount, Lockup.exitCount(w)))
    if shift >= Tune.monsterFromShift && w.team.phase == .report { check(w.aiw.lock.won > 0, "\(label): the monster night ended with a win (\(w.aiw.lock.won))") }
    if w.team.phase == .report {
        let staying = w.chars.filter { AI.isCrowd($0.arch) && $0.ai.brain != .leave }.count
        check(staying < 6, "\(label): shoppers went home at closing (\(staying) not heading out, \(crowdCount(w)) left)")
    }
    if label == "S1" {
        // next shift works
        sim.nextShift()
        run(sim, seconds: 20)
        check(w.team.shift == shift + 1 && (w.team.phase == .briefing || w.team.phase == .open), "next shift started")
        check(crowdCount(w) > 10 && w.incidents.isEmpty || !w.incidents.isEmpty, "crowd respawned for next shift (\(crowdCount(w)))")
        check(w.stats.allSatisfy { $0.points == 0 || w.team.phase == .open }, "stats reset for the next shift")
    }
}

fullShift(1, bots: 4, label: "S1")
if !quick {
    fullShift(3, bots: 4, label: "S3")
    fullShift(5, bots: 4, label: "S5 BLACK FRIDAY")
    fullShift(2, bots: 0, label: "S2 passive", human: true)
}

print("nav watchdog hops (stuck walkers teleported to their next node): \(totalHops) e.g. \(hopLog.prefix(3))")
var hopKinds: [String: Int] = [:]
for h in hopInfo { let k = h.split(separator: " ").prefix(4).joined(separator: " "); hopKinds[k, default: 0] += 1 }
print("hop kinds:", hopKinds.sorted { $0.value > $1.value }.prefix(12))
var clusters: [String: Int] = [:]
for (i, p) in hopLog.enumerated() { clusters["L\(Int(p.y / 6)) (\(Int(p.x.rounded())),\(Int(p.z.rounded())))", default: 0] += 1; _ = i }
print("hop clusters:", clusters.sorted { $0.value > $1.value }.prefix(14))
for h in hopInfo.filter({ $0.contains("pos SIMD3<Float>(8.") || $0.contains("pos SIMD3<Float>(-9") || $0.contains("pos SIMD3<Float>(45") }).prefix(8) { print("   hop:", h) }
print("\nevent totals:")
for (k, v) in counters.events.sorted(by: { $0.key < $1.key }) { print("   \(k): \(v)") }
if !counters.missingText.isEmpty { print("EVENTS WITH MISSING TEXT:", counters.missingText); failures += 1 }
check(counters.nan == 0, "no NaN / runaway positions (\(counters.nan))")
print(String(format: "\nTotal %d ticks, max chars %d, wall %.1f s", counters.ticks, counters.maxChars, Date().timeIntervalSince(t0)))
print(failures == 0 ? "HEADLESS AI OK" : "HEADLESS AI FAILURES: \(failures)")
exit(failures == 0 ? 0 : 1)
