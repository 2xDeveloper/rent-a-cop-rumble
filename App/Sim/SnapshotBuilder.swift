import Foundation
import simd

// World → WorldSnapshot (straight copy).

enum SnapshotBuilder {
    static func build(_ w: World) -> WorldSnapshot {
        var s = WorldSnapshot()
        s.tick = w.tick
        s.time = w.time
        s.team = TeamSnap(shift: UInt8(clamping: w.team.shift), phase: w.team.phase, phaseT: w.team.phaseT,
                          clock: w.team.clock, rating: w.team.rating, stolen: Int32(clamping: w.team.stolen),
                          damage: Int32(clamping: w.team.damage), resolved: UInt16(clamping: w.team.resolved),
                          failed: UInt16(clamping: w.team.failed), complaints: UInt16(clamping: w.team.complaints),
                          grade: UInt8(clamping: w.team.grade), exitsLocked: w.exitsLocked, lights: w.lights)
        s.chars.reserveCapacity(w.chars.count)
        for c in w.chars {
            s.chars.append(CharSnap(id: c.id, arch: c.arch, slot: Int8(clamping: c.slot), seed: c.seed, pos: c.pos, vel: c.vel,
                                    yaw: c.yaw, pitch: c.pitch, level: UInt8(clamping: c.level), pose: c.pose, act: c.act,
                                    poseT: c.poseT, actT: c.actT, speed: c.speed, hold: c.hold, heldBy: c.heldBy, veh: c.veh,
                                    esc: Int8(clamping: c.esc), flags: c.flags, inc: c.inc, partner: c.partner, weapon: c.weapon))
        }
        for v in w.vehicles {
            s.vehs.append(VehSnap(id: v.id, kind: v.kind, pos: v.pos, yaw: v.yaw, speed: v.speed, steer: v.steer,
                                  level: UInt8(clamping: v.level), driver: v.driver, riders: Array(v.riders.prefix(3)), flags: v.flags))
        }
        for i in w.incidents {
            s.incs.append(IncSnap(id: i.id, kind: i.kind, state: i.state, pos: i.pos, level: UInt8(clamping: i.level), t: i.t,
                                  timeLeft: i.timeLeft, store: Int16(clamping: i.store), variant: i.variant,
                                  progress: i.progress, suspects: Array(i.suspects.prefix(4)), spotted: i.spotted,
                                  flags: i.flags, clues: i.clues, assigned: Int8(clamping: i.assigned), witnesses: Array(i.witnesses.prefix(3))))
        }
        for d in w.decals {
            s.decals.append(DecalSnap(id: d.id, kind: d.kind, pos: d.pos, normal: d.normal, size: d.size, amount: d.amount,
                                      level: UInt8(clamping: d.level), seed: d.seed))
        }
        for p in w.props {
            s.props.append(PropSnap(id: p.id, kind: p.kind, pos: p.pos, yaw: p.yaw, level: UInt8(clamping: p.level), heldBy: p.heldBy))
        }
        for slot in w.tasks.keys.sorted() {
            guard let t = w.tasks[slot] else { continue }
            s.tasks.append(TaskSnap(slot: Int8(slot), kind: t.kind, target: t.target, level: UInt8(clamping: t.level),
                                    progress: t.progress, text: t.text, store: Int16(clamping: t.store)))
        }
        s.stats = w.stats
        s.escStopped = w.escStopped
        for slot in 0..<maxPlayers { s.gear[slot] = Weapons.gear(w, slot: slot) }
        return s
    }
}
