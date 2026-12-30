import Foundation
import simd

// Smoke test: the mall builds, the nav graph is connected (incl. escalators both ways), locomotion
// can ride an escalator, and the simulation ticks.

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } }

let argKind = CommandLine.arguments.dropFirst().first.flatMap { a in MapKind.allCases.first { "\($0)" == a } } ?? .mall
let t0 = Date()
Mall.use(argKind)
let mall = Mall.shared
print("MAP:", argKind, "-", argKind.title)
check(!mall.guardSpawns.isEmpty, "no guard spawns")
check(!mall.exits.isEmpty, "no exits")
check(mall.stores.contains { $0.kind == .security }, "no SECURITY office")
print(String(format: "Mall built in %.2f s: %d stores, %d solids, %d decor, %d nav nodes, %d escalator lanes",
             Date().timeIntervalSince(t0), mall.stores.count, mall.solids.count, mall.decor.count, mall.nav.count, mall.escalators.count))
let edgeCount = mall.edges.reduce(0) { $0 + $1.count }
print("nav edges:", edgeCount)

// Reachability from the security office
let spawn = mall.guardSpawns[0]
guard let start = mall.nearestNav(xz(spawn.pos), level: 0) else { print("FAIL: no nav near spawn"); exit(1) }
var seen = [Bool](repeating: false, count: mall.nav.count)
var queue = [start]; seen[start] = true
while let n = queue.popLast() { for e in mall.edges[n] where !seen[e.to] { seen[e.to] = true; queue.append(e.to) } }
let reach = seen.filter { $0 }.count
print("reachable from spawn: \(reach)/\(mall.nav.count)")
var unreachable: [String: Int] = [:]
for n in mall.nav where !seen[n.id] {
    let label = "\(n.kind) L\(n.level + 1)" + (n.store >= 0 ? " \(mall.stores[n.store].name)" : "")
    unreachable[label, default: 0] += 1
}
for (k, v) in unreachable.sorted(by: { $0.value > $1.value }).prefix(25) { print("  unreachable: \(k) x\(v)") }
for n in mall.nav where !seen[n.id] && (n.kind == .walk || n.kind == .browse || n.kind == .seat) { print(String(format: "    %@ L%d (%.1f, %.1f)", "\(n.kind)", n.level + 1, n.pos.x, n.pos.z)) }
for s in mall.stores where s.kind != .foodCourt {
    let ok = mall.nav.contains { ($0.kind == .doorOut || $0.kind == .queue) && $0.store == s.index && seen[$0.id] }
    check(ok, "store door unreachable: \(s.name) L\(s.level + 1)")
}
// Back to spawn from everywhere important (one-way escalators)
func routeOK(_ a: V3, _ al: Int, _ b: V3, _ bl: Int, _ what: String) {
    let p = Nav.path(mall, from: a, level: al, to: b, level: bl)
    check(!p.isEmpty, "no path: \(what)")
    if !p.isEmpty { print("path \(what): \(p.count) pts, escalators \(p.filter { $0.esc >= 0 }.map { $0.esc })") }
}
if argKind == .mall {
let cinema = mall.stores.first { $0.kind == .cinema }!
let food = mall.stores.first { $0.kind == .foodCourt }!
let maybes3 = mall.stores.first { $0.kind == .anchor && $0.level == 2 }!
routeOK(spawn.pos, 0, v3(cinema.doorIn, cinema.y), 2, "spawn -> cinema L3")
routeOK(v3(cinema.doorIn, cinema.y), 2, spawn.pos, 0, "cinema L3 -> spawn")
routeOK(spawn.pos, 0, v3(food.rect.center, food.y), 1, "spawn -> food court L2")
routeOK(v3(maybes3.doorIn, maybes3.y), 2, v3(mall.exits[3].outside, 0), 0, "MAYBE'S L3 -> east exit")
}
for x in mall.exits { routeOK(v3(x.inside, 0), 0, v3(x.outside, 0), 0, "exit \(x.name)") }
for x in mall.exits { routeOK(spawn.pos, spawn.level, v3(x.outside, 0), 0, "spawn -> \(x.name)") }
for (i, v) in mall.vehicleSpawns.enumerated() { check(!mall.occBlocked(v.spot.level, xz(v.spot.pos)) || v.kind == .cart, "vehicle spawn \(i) blocked") }

if argKind == .mall {
// Locomotion: walk onto the west up escalator from L1 and ride to L2
var m = Mover(pos: V3(-7.5, 0, -0.8), level: 0)
var rode = false
for _ in 0..<(30 * 20) {
    Locomotion.step(&m, wish: V2(-2.5, 0), jump: false, dt: 1 / 30, mall: mall)
    if m.esc >= 0 { rode = true }
    if m.level == 1 && m.esc < 0 && rode { break }
}
print(String(format: "escalator ride: rode=%@ end level=%d pos=(%.1f, %.1f, %.1f)", rode ? "yes" : "no", m.level + 1, m.pos.x, m.pos.y, m.pos.z))
check(rode && m.level == 1 && abs(m.pos.y - 6) < 0.01, "escalator ride L1 -> L2")

// Walls stop you
var w = Mover(pos: V3(-58, 0, 14), level: 0)
for _ in 0..<60 { Locomotion.step(&w, wish: V2(-6, 0), jump: false, dt: 1 / 30, mall: mall) }
check(w.pos.x > -63.9, "walked through the security office wall: x=\(w.pos.x)")

// Walking off the L3 railing gap? Railing should block at z = -4 (void edge) on L3
var r = Mover(pos: V3(-10, 12, -6), level: 2)
for _ in 0..<60 { Locomotion.step(&r, wish: V2(0, 5), jump: false, dt: 1 / 30, mall: mall) }
check(r.level == 2 && r.pos.z < -3.6, "fell through the L3 railing: z=\(r.pos.z) level=\(r.level)")
}

// Sim ticks
let players = [PlayerInfo(slot: 0, name: "A", look: Look()), PlayerInfo(slot: 1, name: "B", look: Look(), bot: true)]
let sim = Simulation(mall: mall, start: StartInfo(seed: 7, shift: 1, players: players))
let t1 = Date()
for _ in 0..<(30 * 20) { sim.tick(dt: 1 / 30, inputs: [:], actions: []); _ = sim.takeEvents() }
let snap = sim.snapshot()
print(String(format: "20 s sim in %.2f s: %d chars, %d vehicles, phase %@", Date().timeIntervalSince(t1), snap.chars.count, snap.vehs.count, "\(snap.team.phase)"))
print(failures == 0 ? "SMOKE OK" : "SMOKE FAILED (\(failures))")
exit(failures == 0 ? 0 : 1)
