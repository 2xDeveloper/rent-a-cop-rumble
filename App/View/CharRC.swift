import Foundation
import simd

// Binary asset readers: .rcmesh (skinned character / static prop, 3 LODs) and .rcclip (30 fps mocap on the
// canonical 52-bone skeleton). Layout: docs/ASSET_FORMAT.md.
// The files go flat in the bundle (App/Resources/Characters, Clips, Props).

enum CharRes {
    /// Bundle URL of a shipped asset (flat bundle first, then the resource sub-folders).
    static func url(_ name: String, _ ext: String) -> URL? {
        if let u = Bundle.main.url(forResource: name, withExtension: ext) { return u }
        for d in ["Characters", "Clips", "Props", "Resources/Characters", "Resources/Clips", "Resources/Props"] {
            if let u = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: d) { return u }
        }
        return nil
    }
    static func path(_ file: String) -> String? {
        let ns = file as NSString
        return url(ns.deletingPathExtension, ns.pathExtension)?.path
    }
}

/// Little-endian cursor over raw bytes (bounds-checked; a short read sets `bad`).
struct RCCursor {
    let raw: UnsafeRawBufferPointer
    var p: Int
    var bad = false
    init(_ raw: UnsafeRawBufferPointer, _ p: Int) { self.raw = raw; self.p = p }
    mutating func take<T>(_ t: T.Type) -> T? {
        let n = MemoryLayout<T>.size
        guard p >= 0, p + n <= raw.count else { bad = true; return nil }
        let v = raw.loadUnaligned(fromByteOffset: p, as: T.self)
        p += n
        return v
    }
    mutating func u8() -> UInt8 { take(UInt8.self) ?? 0 }
    mutating func u16() -> UInt16 { take(UInt16.self) ?? 0 }
    mutating func i16() -> Int16 { take(Int16.self) ?? 0 }
    mutating func u32() -> UInt32 { take(UInt32.self) ?? 0 }
    mutating func f32() -> Float { take(Float.self) ?? 0 }
    mutating func v3() -> V3 { let x = f32(), y = f32(), z = f32(); return V3(x, y, z) }
    mutating func str() -> String {
        let n = Int(u8())
        guard p + n <= raw.count else { bad = true; return "" }
        let s = String(decoding: UnsafeRawBufferPointer(rebasing: raw[p..<(p + n)]), as: UTF8.self)
        p += n
        return s
    }
}

struct RCBone {
    var name: String
    var parent: Int          // index in this file's bone table, -1 = Hips
    var canon: Int           // canonical index 0...51
    var t: V3                // rest local translation
    var q: simd_quatf        // rest local rotation
    var invBind: simd_float4x4
}

struct RCSubmesh { var material: Int; var start: Int; var count: Int }

struct RCLod {
    var vertexCount: Int
    var indexCount: Int
    var indexSize: Int
    var positions: Data
    var normals: Data
    var uvs: Data
    var joints: Data?        // u8 x4 per vertex
    var weights: Data?       // u8 x4 per vertex (sum 255)
    var indices: Data
    var submeshes: [RCSubmesh]
}

/// A parsed .rcmesh file (characters: boneCount 22 or 52; static props: 0 bones).
final class RCMeshFile {
    var kind = 0             // 0 guard, 1 npc, 2 monster, 3 other
    var lite = false
    var height: Float = 1.7
    var hipHeight: Float = 0.93
    var bboxMin = V3.zero, bboxMax = V3.zero
    var materialCount = 2
    var bones: [RCBone] = []
    var textures: [(role: Int, lod: Int, file: String)] = []
    var lods: [RCLod] = []

    static func load(_ name: String) -> RCMeshFile? {
        guard let u = CharRes.url(name, "rcmesh"), let d = try? Data(contentsOf: u, options: .mappedIfSafe) else { return nil }
        return parse(d)
    }

    static func parse(_ d: Data) -> RCMeshFile? {
        let m = RCMeshFile()
        let ok: Bool = d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard raw.count >= 64 else { return false }
            var c = RCCursor(raw, 0)
            let magic = [c.u8(), c.u8(), c.u8(), c.u8()]
            guard magic == [0x52, 0x43, 0x4D, 0x31] else { return false }            // "RCM1"
            guard c.u16() == 1 else { return false }
            let flags = c.u16()
            m.lite = flags & 2 != 0
            m.kind = Int(c.u8())
            let nlod = Int(c.u8()), ntex = Int(c.u8())
            m.materialCount = Int(c.u8())
            let nbone = Int(c.u16())
            _ = c.u16()
            m.height = c.f32(); m.hipHeight = c.f32()
            m.bboxMin = c.v3(); m.bboxMax = c.v3()
            let boneOff = Int(c.u32()), texOff = Int(c.u32()), lodOff = Int(c.u32()), total = Int(c.u32())
            guard total == raw.count, !c.bad else { return false }
            c.p = boneOff
            for _ in 0..<nbone {
                let name = c.str()
                let parent = Int(c.i16())
                let canon = Int(c.u8()); _ = c.u8()
                let t = c.v3()
                let qx = c.f32(), qy = c.f32(), qz = c.f32(), qw = c.f32()
                var cols = [Float](repeating: 0, count: 16)
                for i in 0..<16 { cols[i] = c.f32() }
                let ib = simd_float4x4(SIMD4<Float>(cols[0], cols[1], cols[2], cols[3]), SIMD4<Float>(cols[4], cols[5], cols[6], cols[7]),
                                       SIMD4<Float>(cols[8], cols[9], cols[10], cols[11]), SIMD4<Float>(cols[12], cols[13], cols[14], cols[15]))
                m.bones.append(RCBone(name: name, parent: parent, canon: canon, t: t, q: simd_normalize(simd_quatf(ix: qx, iy: qy, iz: qz, r: qw)), invBind: ib))
            }
            c.p = texOff
            for _ in 0..<ntex {
                let role = Int(c.u8()), lod = Int(c.u8())
                m.textures.append((role, lod, c.str()))
            }
            c.p = lodOff
            for _ in 0..<nlod {
                let vc = Int(c.u32()), ic = Int(c.u32())
                let isz = Int(c.u8()), nsub = Int(c.u8()); _ = c.u16()
                var offs = [Int](repeating: 0, count: 6)
                for i in 0..<6 { offs[i] = Int(c.u32()) }
                var subs: [RCSubmesh] = []
                for _ in 0..<nsub {
                    let mat = Int(c.u8()); _ = c.u8(); _ = c.u8(); _ = c.u8()
                    let st = Int(c.u32()), cnt = Int(c.u32())
                    subs.append(RCSubmesh(material: mat, start: st, count: cnt))
                }
                guard !c.bad, isz == 2 || isz == 4 else { return false }
                func slice(_ off: Int, _ len: Int) -> Data? {
                    guard off > 0, off + len <= raw.count else { return nil }
                    return Data(UnsafeRawBufferPointer(rebasing: raw[off..<(off + len)]))
                }
                guard let pos = slice(offs[0], vc * 12), let nor = slice(offs[1], vc * 12), let uv = slice(offs[2], vc * 8),
                      let ix = slice(offs[5], ic * isz) else { return false }
                m.lods.append(RCLod(vertexCount: vc, indexCount: ic, indexSize: isz, positions: pos, normals: nor, uvs: uv,
                                    joints: offs[3] > 0 ? slice(offs[3], vc * 4) : nil, weights: offs[4] > 0 ? slice(offs[4], vc * 4) : nil,
                                    indices: ix, submeshes: subs))
            }
            return !c.bad
        }
        return ok && !m.lods.isEmpty ? m : nil
    }
}

struct ClipPair {
    var partner: String
    var offset: V3            // partner model origin in this character's model space (m)
    var yaw: Float            // partner heading relative to mine (rad)
    var applyRoot: Bool
}

/// A parsed .rcclip: local bone rotations (snorm16 quats, frame-major, 52 canonical tracks), hips offsets (in hip
/// heights), optional root track, events. Shared by every character (one copy in memory).
final class RCClip {
    let id: String
    var loop = false
    var inPlace = false
    var frames = 1
    var bones = 52
    var duration: Float = 0
    var groundSpeed: Float = 0
    var rot: [Int16] = []
    var hips: [V3] = []
    var root: [SIMD4<Float>]? = nil
    var events: [(frame: Int, name: String)] = []
    var pair: ClipPair? = nil
    /// Mean horizontal hips offset (hip heights) for clips whose body travels away from the origin (pair alignment).
    var center = V3.zero
    /// Gait cycles in a locomotion loop (= step_l events) and the frame of the first step_l (phase alignment).
    var cycles = 1
    var stepFrame = 0
    /// Hips height fix (m) for clips captured off the floor (laying_moan).
    var hipsY: Float = 0

    init(id: String) { self.id = id }

    static func load(_ id: String) -> RCClip? {
        guard let u = CharRes.url("clip_" + id, "rcclip"), let d = try? Data(contentsOf: u) else { return nil }
        return parse(d, id: id)
    }

    static func parse(_ d: Data, id: String) -> RCClip? {
        let c = RCClip(id: id)
        let ok: Bool = d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard raw.count >= 48 else { return false }
            var r = RCCursor(raw, 0)
            let magic = [r.u8(), r.u8(), r.u8(), r.u8()]
            guard magic == [0x52, 0x43, 0x43, 0x31] else { return false }            // "RCC1"
            guard r.u16() == 1 else { return false }
            let flags = r.u16()
            _ = r.u16()
            let F = Int(r.u16()), B = Int(r.u16()), E = Int(r.u16())
            c.duration = r.f32(); c.groundSpeed = r.f32(); _ = r.f32()
            _ = r.u32()
            let rotOff = Int(r.u32()), hipsOff = Int(r.u32()), rootOff = Int(r.u32()), evOff = Int(r.u32())
            guard F > 0, B == 52, !r.bad else { return false }
            c.loop = flags & 1 != 0
            c.inPlace = flags & 2 != 0
            c.frames = F; c.bones = B
            let nq = F * B * 4
            guard rotOff + nq * 2 <= raw.count, hipsOff + F * 12 <= raw.count else { return false }
            c.rot = [Int16](repeating: 0, count: nq)
            c.rot.withUnsafeMutableBytes { dst in
                dst.copyMemory(from: UnsafeRawBufferPointer(rebasing: raw[rotOff..<(rotOff + nq * 2)]))
            }
            var hc = RCCursor(raw, hipsOff)
            c.hips.reserveCapacity(F)
            for _ in 0..<F { c.hips.append(hc.v3()) }
            if flags & 4 != 0 && rootOff > 0 && rootOff + F * 16 <= raw.count {
                var rc = RCCursor(raw, rootOff)
                var a: [SIMD4<Float>] = []
                a.reserveCapacity(F)
                for _ in 0..<F { let x = rc.f32(), y = rc.f32(), z = rc.f32(), w = rc.f32(); a.append(SIMD4<Float>(x, y, z, w)) }
                c.root = a
            }
            var ec = RCCursor(raw, evOff)
            for _ in 0..<E {
                let f = Int(ec.u16())
                c.events.append((f, ec.str()))
            }
            return !hc.bad
        }
        guard ok else { return nil }
        let steps = c.events.filter { $0.name == "step_l" }
        c.cycles = max(1, steps.count)
        c.stepFrame = steps.first?.frame ?? 0
        return c
    }

    /// Local rotation of canonical bone k at integer frame f.
    @inline(__always) func q(_ f: Int, _ k: Int) -> simd_quatf {
        let i = (f * bones + k) * 4
        return simd_quatf(ix: Float(rot[i]), iy: Float(rot[i + 1]), iz: Float(rot[i + 2]), r: Float(rot[i + 3]))
    }

    /// Frame pair + blend for time t (seconds). Loops wrap, one-shots clamp.
    @inline(__always) func frameAt(_ t: Float, loop lp: Bool) -> (Int, Int, Float) {
        var x = t * 30
        if lp {
            let n = Float(frames)
            x = x.truncatingRemainder(dividingBy: n)
            if x < 0 { x += n }
            let f0 = min(Int(x), frames - 1)
            return (f0, (f0 + 1) % frames, x - Float(f0))
        }
        x = clampf(x, 0, Float(frames - 1))
        let f0 = min(Int(x), frames - 1)
        return (f0, min(f0 + 1, frames - 1), x - Float(f0))
    }

    /// Root track (x, 0, z, yaw) at time t, zero when the clip has none.
    func rootAt(_ t: Float) -> SIMD4<Float> {
        guard let r = root else { return .zero }
        let (f0, f1, a) = frameAt(t, loop: false)
        return r[f0] + (r[f1] - r[f0]) * a
    }

    var playLength: Float { loop ? Float(frames) / 30 : Float(max(frames - 1, 1)) / 30 }
}
