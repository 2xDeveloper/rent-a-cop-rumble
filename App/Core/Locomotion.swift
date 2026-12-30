import Foundation
import simd

// Walking/falling/escalator riding for anything with feet. Runs on EVERY phone for its own guard (client-side
// movement) and on the host for NPCs and bot guards, so it must be deterministic and allocation-free.

struct Mover {
    var pos: V3                     // feet
    var vel: V3 = .zero
    var level: Int = 0
    var esc: Int = -1               // escalator lane being ridden
    var grounded: Bool = true
    var radius: Float = Tune.bodyRadius
    var height: Float = Tune.bodyHeight
}

enum Locomotion {
    /// One movement step. `wish` = desired horizontal velocity (m/s, world x/z). `escStopped` = bitmask of stopped lanes.
    static func step(_ m: inout Mover, wish: V2, jump: Bool, dt: Float, mall: Mall,
                     accel: Float = Tune.accel, escStopped: UInt8 = 0, allowEscalators: Bool = true) {
        // Horizontal velocity → wish
        if !(m.pos.x.isFinite && m.pos.z.isFinite && m.pos.y.isFinite) { m.pos = V3(0, 0, 0); m.vel = .zero; m.level = 0; m.esc = -1 }
        let control: Float = m.grounded ? 1 : Tune.airControl
        var hv = V2(m.vel.x, m.vel.z)
        let dv = wish - hv
        // snappy: slowing down / stopping / reversing is quicker than speeding up
        let slowing = simd_length_squared(wish) < simd_length_squared(hv) * 0.8
        let maxDv = accel * control * dt * (slowing ? 1.6 : 1)
        let dl = simd_length(dv)
        hv += dl > maxDv ? dv / dl * maxDv : dv
        m.vel.x = hv.x; m.vel.z = hv.y

        if jump && m.esc >= 0 && m.esc < mall.escalators.count {
            // hop off the escalator belt
            m.esc = -1; m.grounded = false; m.vel.y = Tune.jumpSpeed
        }
        if m.esc >= 0 && m.esc < mall.escalators.count {
            rideEscalator(&m, dt: dt, mall: mall, escStopped: escStopped)
            return
        }
        if jump && m.grounded { m.vel.y = Tune.jumpSpeed; m.grounded = false }

        // Integrate horizontally in small substeps (no tunnelling through 0.3 m walls)
        let travel = simd_length(hv) * dt
        let steps = max(1, Int(ceil(travel / 0.2)))
        let sdt = dt / Float(steps)
        var p = V2(m.pos.x, m.pos.z)
        for _ in 0..<steps {
            p += hv * sdt
            let push = mall.pushOut(&p, level: m.level, y: m.pos.y, height: m.height, radius: m.radius)
            if push != .zero {
                // kill velocity into the wall
                let n = simd_normalize(push)
                let into = simd_dot(hv, n)
                if into < 0 { hv -= n * into }
            }
        }
        m.vel.x = hv.x; m.vel.z = hv.y
        m.pos.x = p.x; m.pos.z = p.y

        // Step onto an escalator from its ends
        if allowEscalators && m.grounded {
            for e in mall.escalators where e.rect.contains(p) {
                let t = e.along(p)
                let atBottom = m.level == e.lower && t < 0.8 && abs(m.pos.y - e.y0) < 0.3
                let atTop = m.level == e.upper && t > e.length - 0.8 && abs(m.pos.y - e.y1) < 0.3
                if atBottom || atTop {
                    m.esc = e.id
                    m.pos.y = e.height(along: t)
                    return
                }
            }
        }

        // Vertical: stand on the floor of this level or fall
        let floorY = Mall.floorY[m.level]
        if m.grounded {
            if mall.hasFloor(m.level, p) && !(m.level == 0 && inFountain(p, mall)) {
                m.pos.y = floorY
                m.vel.y = 0
                return
            }
            m.grounded = false
        }
        m.vel.y -= Tune.gravity * dt
        m.pos.y += m.vel.y * dt
        if let g = mall.groundBelow(p, y: m.pos.y + 0.05, tolerance: 0.05), m.pos.y <= g.y, m.vel.y <= 0 {
            m.pos.y = g.y
            m.vel.y = 0
            m.grounded = true
            m.level = g.level
            if g.esc >= 0 { m.esc = g.esc }
        } else if m.pos.y < -20 {
            m.pos = V3(p.x, 0, p.y); m.level = 0; m.vel = .zero; m.grounded = true   // safety
        }
    }

    static func inFountain(_ p: V2, _ mall: Mall) -> Bool {
        simd_length(p - mall.fountainCenter) < mall.fountainRadius - 0.25
    }

    private static func rideEscalator(_ m: inout Mover, dt: Float, mall: Mall, escStopped: UInt8) {
        let e = mall.escalators[m.esc]
        let running = (escStopped & (1 << UInt8(e.id & 7))) == 0
        let belt = running ? Tune.escalatorSpeed * e.moveSign : 0
        // along-lane velocity = own walking along the axis + the belt; sideways is clamped to the lane
        let alongV = m.vel.x * e.dirX + belt
        var t = e.along(V2(m.pos.x, m.pos.z)) + alongV * dt
        var z = m.pos.z + m.vel.z * dt
        let halfW = e.width / 2 - m.radius * 0.8
        z = clampf(z, e.bottom.y - halfW, e.bottom.y + halfW)
        m.vel.z = 0
        if t < -0.05 {
            m.esc = -1; m.level = e.lower; m.pos = V3(e.bottom.x + e.dirX * t, e.y0, z); m.grounded = true; return
        }
        if t > e.length + 0.05 {
            m.esc = -1; m.level = e.upper; m.pos = V3(e.bottom.x + e.dirX * t, e.y1, z); m.grounded = true; return
        }
        t = clampf(t, -0.05, e.length + 0.05)
        m.pos = V3(e.bottom.x + e.dirX * t, e.height(along: t), z)
        m.level = m.pos.y > (e.y0 + e.y1) * 0.5 ? e.upper : e.lower
        m.vel.y = 0
        m.grounded = true
    }
}
