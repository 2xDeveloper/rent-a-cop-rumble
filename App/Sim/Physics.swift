import Foundation
import simd

// Moves everything that the host owns: NPC + bot-guard walking (Locomotion with c.wish), ragdoll bodies (ballistic,
// bounce, slide, falls between floors over the atrium), held bodies, spills/slips, crowd separation.
// Human guards on their feet (.stand) or driving (.ride) are moved by their own phone (Players.applyInputs).
// Body convention: for .down bodies `pos.y` is the lowest point of the body (the floor when lying, higher in the air).
// Grapple poses (clinch ... backBottom, pinning / pinned) are host-placed by CombatMoves: never moved or separated here.

enum Physics {
    static func tick(_ w: World, dt: Float) {
        for c in w.chars where !c.remove {
            switch c.pose {
            case .stand:
                if c.isGuard && w.isHuman(slot: c.slot) { continue }
                walk(w, c, wish: c.wish, accel: Tune.accel, dt: dt, turn: true)
            case .cuffed:
                var wish = c.wish
                let l = simd_length(wish)
                if l > 2.0 { wish = wish / l * 2.0 }
                walk(w, c, wish: wish, accel: Tune.accel, dt: dt, turn: true)
            case .stagger, .getUp:
                walk(w, c, wish: .zero, accel: 14, dt: dt, turn: false)
            case .tased:
                walk(w, c, wish: .zero, accel: 40, dt: dt, turn: false)
            case .swim:
                let human = c.isGuard && w.isHuman(slot: c.slot)
                walk(w, c, wish: human ? .zero : c.wish * 0.6, accel: 8, dt: dt, turn: !human)
            case .dive:
                let f = c.cb.tackleDir
                walk(w, c, wish: f * (c.cb.sprintDive ? Tune.tackleDiveSpeed : Tune.tackleSpeed), accel: 90, dt: dt, turn: false)
                if simd_length(f) > 0.1 { c.yaw = yawOf(f) }
            case .down:
                stepBody(w, c, dt: dt)
            default: break
            }
        }
        // held bodies dangle in front of their holder (after the holder has moved)
        for c in w.chars where c.pose == .held && !c.remove {
            guard let h = w.char(c.heldBy) else { continue }
            let f = fwd(h.yaw)
            c.pos = V3(h.pos.x + f.x * 0.7, h.pos.y + 0.4, h.pos.z + f.z * 0.7)
            c.vel = h.vel
            c.level = h.level
            c.yaw = wrapAngle(h.yaw + .pi)
            c.speed = 0
        }
        slips(w)
        separate(w)
        carriedProps(w)
    }

    // MARK: - walking

    private static func walk(_ w: World, _ c: Char, wish: V2, accel: Float, dt: Float, turn: Bool) {
        var m = Mover(pos: c.pos, vel: c.vel, level: c.level, esc: c.esc, grounded: c.grounded)
        if c.arch == .kid { m.radius = 0.26; m.height = Tune.bodyHeight * Tune.kidScale }
        Locomotion.step(&m, wish: wish, jump: c.wantJump, dt: dt, mall: w.mall, accel: accel, escStopped: w.escStopped)
        c.wantJump = false
        c.pos = m.pos; c.vel = m.vel; c.level = m.level; c.esc = m.esc; c.grounded = m.grounded
        let hs = simd_length(V2(m.vel.x, m.vel.z))
        c.speed = hs
        if turn && hs > 0.2 { c.yaw = turnToward(c.yaw, yawOf(V2(m.vel.x, m.vel.z)), 8 * dt) }
    }

    // MARK: - ragdoll bodies

    private static func inFountain(_ p: V2, _ mall: Mall) -> Bool {
        simd_length(p - mall.fountainCenter) < mall.fountainRadius - 0.25
    }

    private static func stepBody(_ w: World, _ c: Char, dt: Float) {
        let mall = w.mall
        if !c.cb.air && simd_length_squared(c.vel) < 0.04 {
            c.vel = .zero
            c.speed = 0
            return
        }
        let hv = simd_length(V2(c.vel.x, c.vel.z))
        let steps = min(8, max(1, Int(ceil(max(hv, abs(c.vel.y)) * dt / 0.22))))
        let sdt = dt / Float(steps)
        for _ in 0..<steps {
            let prevY = c.pos.y
            c.vel.y -= Tune.gravity * sdt
            c.pos += c.vel * sdt
            if c.pos.y > c.cb.airMaxY { c.cb.airMaxY = c.pos.y }
            var p = V2(c.pos.x, c.pos.z)
            let lv = Combat.levelAt(max(c.pos.y, prevY - 0.2))
            if !(lv == 0 && inFountain(p, mall)) {
                let push = mall.pushOut(&p, level: lv, y: c.pos.y, height: 0.5, radius: 0.38)
                if push != .zero {
                    let n = simd_normalize(push)
                    let vn = c.vel.x * n.x + c.vel.z * n.y
                    if vn < 0 {
                        c.vel.x -= n.x * vn * 1.35
                        c.vel.z -= n.y * vn * 1.35
                    }
                    c.pos.x = p.x; c.pos.z = p.y
                }
            }
            c.level = lv
            if c.vel.y <= 0 {
                if let g = mall.groundBelow(p, y: prevY + 0.05, tolerance: 0.05), c.pos.y <= g.y {
                    land(w, c, ground: g)
                } else if c.pos.y < -20 {
                    c.pos = V3(c.pos.x, 0, c.pos.z); c.vel = .zero; c.level = 0; c.cb.air = false
                }
            }
            if !c.cb.air {
                // sliding on the floor: friction
                let sp = simd_length(V2(c.vel.x, c.vel.z))
                if sp > 0 {
                    let ns = max(0, sp - 9 * sdt)
                    c.vel.x *= ns / sp; c.vel.z *= ns / sp
                }
                if sp < 0.2 { c.vel = .zero; break }
            }
        }
        c.speed = simd_length(V2(c.vel.x, c.vel.z))
    }

    private static func land(_ w: World, _ c: Char, ground g: Ground) {
        let impact = -c.vel.y
        c.pos.y = g.y
        c.level = g.level
        let fall = c.cb.airMaxY - g.y
        if fall > 1.0 {
            w.emit(.land, a: c.id, pos: c.pos, value: Int32(fall * 100))
            if !g.water && fall > Tune.fallDamageHeight {
                c.cb.downTime = max(c.cb.downTime, 2.4) + 1.0
                c.poseT = 0
                Combat.bumpStat(w, c, \.falls)
            }
            c.cb.airMaxY = g.y
            // thrown suspects over a railing are worth style points
            if c.cb.thrownBy != 0, fall > Tune.fallDamageHeight, c.cb.thrownSuspect, let t = w.char(c.cb.thrownBy), t.isGuard {
                Shift.addPoints(w, slot: t.slot, Tune.pointsStyle, "pop.railing", at: c.pos)
                Combat.bumpStat(w, t, \.railingYeets)
                c.cb.thrownSuspect = false
            }
        }
        if g.water {
            // splash: wet + a short swim
            w.emit(.splash, a: c.id, pos: c.pos)
            c.flags.insert(.wet)
            c.cb.wetT = 15
            c.vel = .zero
            c.cb.air = false
            c.cb.swimT = 1.6
            c.setPose(.swim)
            return
        }
        if impact > 5 {
            c.vel.y = impact * 0.28
            c.vel.x *= 0.8; c.vel.z *= 0.8
        } else {
            c.vel.y = 0
            c.cb.air = false
            c.grounded = true
            if g.esc >= 0 { c.esc = -1 }
        }
    }

    // MARK: - spills

    private static func slips(_ w: World) {
        var any = false
        for d in w.decals where d.kind == .spill && d.amount > 0.25 { any = true; break }
        if !any { return }
        for c in w.chars where !c.remove && c.pose == .stand && c.cb.slipCD <= 0 && c.veh == 0 {
            if c.speed < 3.5 { continue }
            for d in w.decals where d.kind == .spill && d.amount > 0.25 && d.level == c.level {
                if abs(d.pos.y - c.pos.y) > 1.0 { continue }
                let dx = c.pos.x - d.pos.x, dz = c.pos.z - d.pos.z
                let r = max(0.8, d.size * 0.5)
                if dx * dx + dz * dz > r * r { continue }
                c.cb.slipCD = 3
                w.emit(.slip, a: c.id, pos: c.pos)
                Combat.knockCore(w, c, by: nil, impulse: V3(c.vel.x * 0.9, 3.2, c.vel.z * 0.9), time: 2.2, stat: true)
                break
            }
        }
    }

    // MARK: - crowd separation (uniform grid, no per-tick allocation)

    private static let cell: Float = 1.5

    private static func separate(_ w: World) {
        let mall = w.mall
        let gw = Int(mall.site.w / cell) + 2, gh = Int(mall.site.d / cell) + 2
        if w.combat.gridW != gw || w.combat.gridH != gh {
            w.combat.gridW = gw; w.combat.gridH = gh
            w.combat.gridHead = [Int32](repeating: -1, count: gw * gh)
        }
        let n = w.chars.count
        if w.combat.gridNext.count < n { w.combat.gridNext = [Int32](repeating: -1, count: n + 16) }
        for ci in w.combat.gridUsed { w.combat.gridHead[Int(ci)] = -1 }
        w.combat.gridUsed.removeAll(keepingCapacity: true)
        // insert walkers
        for i in 0..<n {
            let c = w.chars[i]
            if !separable(w, c) { continue }
            let cx = min(gw - 1, max(0, Int((c.pos.x - mall.site.minX) / cell)))
            let cz = min(gh - 1, max(0, Int((c.pos.z - mall.site.minZ) / cell)))
            let ci = cz * gw + cx
            if w.combat.gridHead[ci] < 0 { w.combat.gridUsed.append(Int32(ci)) }
            w.combat.gridNext[i] = w.combat.gridHead[ci]
            w.combat.gridHead[ci] = Int32(i)
        }
        for i in 0..<n {
            let c = w.chars[i]
            if !separable(w, c) { continue }
            let cx = min(gw - 1, max(0, Int((c.pos.x - mall.site.minX) / cell)))
            let cz = min(gh - 1, max(0, Int((c.pos.z - mall.site.minZ) / cell)))
            let ri: Float = c.arch == .kid ? 0.24 : 0.3
            for dz in -1...1 {
                let z = cz + dz
                if z < 0 || z >= gh { continue }
                for dx in -1...1 {
                    let x = cx + dx
                    if x < 0 || x >= gw { continue }
                    var j = w.combat.gridHead[z * gw + x]
                    while j >= 0 {
                        let jj = Int(j)
                        j = w.combat.gridNext[jj]
                        if jj <= i { continue }          // each pair once
                        let o = w.chars[jj]
                        if o.level != c.level || abs(o.pos.y - c.pos.y) > 1 { continue }
                        let rj: Float = o.arch == .kid ? 0.24 : 0.3
                        let ddx = o.pos.x - c.pos.x, ddz = o.pos.z - c.pos.z
                        let d2 = ddx * ddx + ddz * ddz
                        let minD = ri + rj
                        if d2 >= minD * minD { continue }
                        let d = d2.squareRoot()
                        let nx: Float, nz: Float
                        if d > 0.001 { nx = ddx / d; nz = ddz / d } else { nx = 1; nz = 0 }
                        let push = minD - d
                        let cMoves = !(c.isGuard && w.isHuman(slot: c.slot))
                        let oMoves = !(o.isGuard && w.isHuman(slot: o.slot))
                        if !cMoves && !oMoves { continue }
                        let cs: Float = cMoves ? (oMoves ? 0.5 : 1) : 0
                        let os: Float = oMoves ? (cMoves ? 0.5 : 1) : 0
                        if cMoves { nudge(w, c, -nx * push * cs, -nz * push * cs) }
                        if oMoves { nudge(w, o, nx * push * os, nz * push * os) }
                    }
                }
            }
        }
    }

    private static func separable(_ w: World, _ c: Char) -> Bool {
        if c.remove || c.esc >= 0 { return false }
        switch c.pose {
        case .stand, .stagger, .cuffed: return true
        default: return false
        }
    }

    private static func nudge(_ w: World, _ c: Char, _ dx: Float, _ dz: Float) {
        var p = V2(c.pos.x + dx, c.pos.z + dz)
        w.mall.pushOut(&p, level: c.level, y: c.pos.y, radius: c.arch == .kid ? 0.26 : Tune.bodyRadius)
        if w.mall.hasFloor(c.level, p) { c.pos.x = p.x; c.pos.z = p.y }
    }

    // MARK: - carried props

    private static func carriedProps(_ w: World) {
        for p in w.props where p.heldBy != 0 {
            guard let h = w.char(p.heldBy) else { p.heldBy = 0; continue }
            let f = fwd(h.yaw)
            p.pos = V3(h.pos.x + f.x * 0.45, h.pos.y + 1.0, h.pos.z + f.z * 0.45)
            p.level = h.level
            p.yaw = h.yaw
        }
    }
}
