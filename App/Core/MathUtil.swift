import Foundation
import simd

// Shared math. Meters; x east, z south, y up. V2 is (x, z) on the ground plane.
typealias V2 = SIMD2<Float>
typealias V3 = SIMD3<Float>

@inline(__always) func clampf(_ v: Float, _ lo: Float, _ hi: Float) -> Float { min(max(v, lo), hi) }
@inline(__always) func lerpf(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) func saturate(_ v: Float) -> Float { min(max(v, 0), 1) }
@inline(__always) func smooth01(_ t: Float) -> Float { let x = saturate(t); return x * x * (3 - 2 * x) }

/// Moves `v` toward `target` by at most `step`.
@inline(__always) func approach(_ v: Float, _ target: Float, _ step: Float) -> Float {
    v < target ? min(v + step, target) : max(v - step, target)
}

/// Wraps an angle to (-pi, pi].
@inline(__always) func wrapAngle(_ a: Float) -> Float {
    var x = a.truncatingRemainder(dividingBy: 2 * .pi)
    if x <= -.pi { x += 2 * .pi } else if x > .pi { x -= 2 * .pi }
    return x
}

/// Turns angle `a` toward `b` by at most `step` (shortest way).
@inline(__always) func turnToward(_ a: Float, _ b: Float, _ step: Float) -> Float {
    let d = wrapAngle(b - a)
    return wrapAngle(a + clampf(d, -step, step))
}

/// Forward direction (horizontal) for a yaw. Yaw 0 faces -z (north). Matches SceneKit `eulerAngles.y = yaw`.
@inline(__always) func fwd(_ yaw: Float) -> V3 { V3(-sin(yaw), 0, -cos(yaw)) }
@inline(__always) func fwd2(_ yaw: Float) -> V2 { V2(-sin(yaw), -cos(yaw)) }
/// Right direction (horizontal) for a yaw.
@inline(__always) func right2(_ yaw: Float) -> V2 { V2(cos(yaw), -sin(yaw)) }
/// Yaw that faces a horizontal direction (x, z).
@inline(__always) func yawOf(_ d: V2) -> Float { atan2(-d.x, -d.y) }
@inline(__always) func yawOf(_ d: V3) -> Float { atan2(-d.x, -d.z) }
/// Full 3D look direction for yaw + pitch (pitch > 0 looks up).
@inline(__always) func lookDir(yaw: Float, pitch: Float) -> V3 {
    let c = cos(pitch)
    return V3(-sin(yaw) * c, sin(pitch), -cos(yaw) * c)
}

@inline(__always) func xz(_ v: V3) -> V2 { V2(v.x, v.z) }
@inline(__always) func v3(_ p: V2, _ y: Float) -> V3 { V3(p.x, y, p.y) }
@inline(__always) func dist2(_ a: V3, _ b: V3) -> Float { simd_length(V2(a.x - b.x, a.z - b.z)) }

/// Deterministic fast RNG (SplitMix64). Host-side randomness must come from here so tests are reproducible.
struct RNG {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    /// 0 ..< 1
    mutating func float() -> Float { Float(next() >> 40) / Float(1 << 24) }
    mutating func range(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * float() }
    mutating func int(_ n: Int) -> Int { n <= 0 ? 0 : Int(next() % UInt64(n)) }
    mutating func chance(_ p: Float) -> Bool { float() < p }
    mutating func pick<T>(_ a: [T]) -> T? { a.isEmpty ? nil : a[int(a.count)] }
    mutating func u32() -> UInt32 { UInt32(truncatingIfNeeded: next()) }
}

/// Stable hash for seeds (looks, variants).
@inline(__always) func hash32(_ x: UInt32) -> UInt32 {
    var h = x &* 0x9E3779B1
    h ^= h >> 15; h = h &* 0x85EBCA77; h ^= h >> 13; h = h &* 0xC2B2AE3D; h ^= h >> 16
    return h
}
/// 0..<1 from a seed and a salt (deterministic per character/prop).
@inline(__always) func hashf(_ seed: UInt32, _ salt: UInt32) -> Float {
    Float(hash32(seed ^ (salt &* 0x27D4EB2F)) >> 8) / Float(1 << 24)
}
