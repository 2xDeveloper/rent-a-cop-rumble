import Foundation
import simd

// Airport route checks: every gate/shop/seat reachable from the security spawn, both directions through the
// escalators and the TSA checkpoint, exits, vehicle spawns on free floor.
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } }
Mall.use(.airport)
let mall = Mall.shared
let spawn = mall.guardSpawns[0]
func path(_ a: V3, _ al: Int, _ b: V3, _ bl: Int) -> [NavPoint]? {
    let p = Nav.path(mall, from: a, level: al, to: b, level: bl)
    return p.isEmpty ? nil : p
}
func route(_ a: V3, _ al: Int, _ b: V3, _ bl: Int, _ what: String) {
    if let p = path(a, al, b, bl) { print("route \(what): \(p.count) pts, esc \(p.filter { $0.esc >= 0 }.map { $0.esc })") } else { check(false, "no route: \(what)") }
}
for s in mall.stores where s.kind != .foodCounter && s.kind != .foodCourt {
    route(spawn.pos, 0, v3(s.doorIn, s.y), s.level, "spawn -> \(s.name)")
    route(v3(s.doorIn, s.y), s.level, v3(mall.exits[0].outside, 0), 0, "\(s.name) -> exit 0")
}
for s in mall.stores where s.kind == .foodCounter { route(spawn.pos, 0, v3(s.doorOut, s.y), 1, "spawn -> \(s.name)") }
for (i, s) in mall.seats.enumerated() where s.level == 1 && i % 7 == 0 { route(spawn.pos, 0, s.pos, 1, "spawn -> seat \(i)") }
for x in mall.exits { route(v3(x.outside, 0), 0, v3(mall.stores.first { $0.name == "GATE A8" }!.doorIn, 6), 1, "\(x.name) outside -> gate A8") }
// every nav node is reachable
guard let start = mall.nearestNav(xz(spawn.pos), level: 0) else { exit(1) }
var seen = [Bool](repeating: false, count: mall.nav.count)
var q = [start]; seen[start] = true
while let n = q.popLast() { for e in mall.edges[n] where !seen[e.to] { seen[e.to] = true; q.append(e.to) } }
var bad: [String: Int] = [:]
for n in mall.nav where !seen[n.id] { bad["\(n.kind) L\(n.level + 1)", default: 0] += 1 }
print("unreachable nodes:", bad)
check(bad.isEmpty, "unreachable nav nodes")
// reverse: can every node get back to an exit (L2 -> L1 down escalators)
var back = [Bool](repeating: false, count: mall.nav.count)
var rev = [[Int]](repeating: [], count: mall.nav.count)
for (a, es) in mall.edges.enumerated() { for e in es { rev[e.to].append(a) } }
var q2: [Int] = mall.nav.filter { $0.kind == .exitOut }.map { $0.id }
for i in q2 { back[i] = true }
while let n = q2.popLast() { for p in rev[n] where !back[p] { back[p] = true; q2.append(p) } }
check(!mall.nav.contains { !back[$0.id] }, "some nodes cannot reach an exit")
for (i, v) in mall.vehicleSpawns.enumerated() { check(!mall.occBlocked(v.spot.level, xz(v.spot.pos)), "vehicle spawn \(i) blocked") }
for (i, g) in mall.guardSpawns.enumerated() { check(!mall.occBlocked(0, xz(g.pos)), "guard spawn \(i) blocked") }
print("stores:", mall.stores.count, "decor:", mall.decor.count, "seats:", mall.seats.count, "kiosks:", mall.kiosks.count, "wallSpots:", mall.wallSpots.count)
// walk up the west escalator
var m = Mover(pos: V3(-7.5, 0, -0.8), level: 0)
var rode = false
for _ in 0..<(30 * 20) {
    Locomotion.step(&m, wish: V2(-2.5, 0), jump: false, dt: 1 / 30, mall: mall)
    if m.esc >= 0 { rode = true }
    if m.level == 1 && m.esc < 0 && rode { break }
}
check(rode && m.level == 1 && abs(m.pos.y - 6) < 0.01, "escalator ride L1 -> L2")
// the divider wall blocks walking from the check-in hall into the shops
var w = Mover(pos: V3(-30, 6, -10), level: 1)
for _ in 0..<90 { Locomotion.step(&w, wish: V2(0, -6), jump: false, dt: 1 / 30, mall: mall) }
check(w.pos.z > -15.3, "walked through the divider wall: z=\(w.pos.z)")
print(failures == 0 ? "AIRPORT OK" : "AIRPORT FAILED (\(failures))")
exit(failures == 0 ? 0 : 1)
