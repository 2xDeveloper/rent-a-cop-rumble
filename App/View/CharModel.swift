import SceneKit
import UIKit
import simd

// Character runtime: skinned characters in <name>.rcmesh (skinned mesh, bones, LODs, head submesh) + mocap clips in
// clip_<id>.rcclip (30 fps local quaternions on ONE canonical skeleton + Hips translation + events).
// Format: docs/ASSET_FORMAT.md. The files go in App/Resources/Characters/ and App/Resources/Clips/ (flat in the bundle);
// they are not part of this repo (see CREDITS.md). CharacterNode uses the procedural body when a model is missing.
// CharModel = one loaded .rcmesh (geometry per LOD + skin streams + rest skeleton + lazily created PBR materials),
// cached and shared; CharRig (CharRig.swift) is the per-character instance (bone nodes + 3 skinned LOD nodes).

enum CharModelName {
    /// Model file stem for a playable guard, by wire value: 0 TINY TERRY, 1 LUKE WARM, 2 DEPUTY DEB, 3 SGT. NACHO.
    static let guardModels = ["chr_terry", "chr_luke", "chr_deb", "chr_nacho"]
    static func guardModel(_ c: GuardCharacter) -> String { guardModels[Int(c.rawValue) % guardModels.count] }

    /// NPC model ids per archetype. Missing files fall back to
    /// the next candidate, then to the procedural body. Santa / mannequin / figure / food workers reuse a model with a
    /// look variant (CharLookVariant); kid, cop, mascot and the raccoon stay procedural.
    static func npcModels(_ arch: Archetype) -> [String] {
        switch arch {
        case .shopper: return ["npc_womanA", "npc_womanB", "npc_manA", "npc_flannel", "npc_student", "npc_oldman"]
        case .parent: return ["npc_womanA", "npc_manA", "npc_womanB"]
        case .angryGuest: return ["npc_guest"]
        case .influencer: return ["npc_student"]
        case .mallWalker: return ["npc_womanB", "npc_oldman", "npc_womanA"]
        case .elder: return ["npc_oldman"]
        case .drunk: return ["npc_manA", "npc_flannel"]
        case .brawler: return ["npc_flannel", "npc_worker", "npc_manA"]
        case .teen: return ["npc_teen", "npc_student"]
        case .pickpocket: return ["npc_shoplifter", "npc_teen"]
        case .thief: return ["npc_shoplifter"]
        case .skater: return ["npc_teen"]
        case .tagger: return ["npc_teen", "npc_shoplifter"]
        case .clerk: return ["npc_worker", "npc_womanB"]
        case .smasher: return ["npc_worker"]
        case .foodWorker: return ["npc_student", "npc_womanA", "npc_manA", "npc_teen"]     // + visor + apron (.food)
        case .lotionGuy: return ["npc_manA"]
        case .monster: return ["mon_parking"]
        case .santa: return ["npc_oldman"]
        case .mannequin: return ["npc_womanA", "npc_manA"]
        case .figure: return ["npc_shoplifter"]
        default: return []      // kid, cop, raccoon, mascot: procedural
        }
    }

    /// Model file stem for an NPC (deterministic from archetype + seed, same on every phone), nil = procedural.
    static func npcModel(arch: Archetype, seed: UInt32) -> String? {
        let list = npcModels(arch)
        if list.isEmpty { return nil }
        let start = Int(hash32(seed &+ 0x51ED) % UInt32(list.count))
        for i in 0..<list.count {
            let n = list[(start + i) % list.count]
            if CharModel.exists(n) { return n }
        }
        return nil
    }

    /// Every model the game may show (background warm-up order: guards first).
    static let all = ["chr_terry", "chr_luke", "chr_deb", "chr_nacho", "npc_womanA", "npc_womanB", "npc_manA", "npc_flannel",
                      "npc_student", "npc_teen", "npc_oldman", "npc_worker", "npc_shoplifter", "npc_guest", "mon_parking"]
}

/// Material variants for archetypes without a model of their own.
enum CharLookVariant: Int {
    case normal = 0, santa, mannequin, figure, food

    static func of(_ arch: Archetype) -> CharLookVariant {
        switch arch {
        case .santa: return .santa
        case .mannequin: return .mannequin
        case .figure: return .figure
        case .foodWorker: return .food
        default: return .normal
        }
    }
}

/// A loaded .rcmesh (shared by every character that uses it).
final class CharModel {
    let name: String
    let kind: Int
    let lite: Bool
    let height: Float
    let hipHeight: Float
    let boneCount: Int
    let parent: [Int]
    let canon: [Int]
    let restT: [V3]
    let restQ: [simd_quatf]
    let restWorldP: [V3]
    let restWorldQ: [simd_quatf]
    let invBind: [NSValue]
    /// canonical index (0...51) -> bone index in this model (-1 when the model lacks it, e.g. lite fingers)
    let local: [Int]
    let geos: [SCNGeometry]
    let skinW: [SCNGeometrySource]
    let skinJ: [SCNGeometrySource]
    let subMat: [[Int]]               // per LOD: material slot of each geometry element
    let lodCount: Int
    private let texFiles: [(role: Int, lod: Int, file: String)]
    private let matLock = NSLock()
    private var mats: [Int: [SCNMaterial]] = [:]

    /// Canonical bone indices (docs/ASSET_FORMAT.md).
    enum B {
        static let hips = 0, spine = 1, spine1 = 2, spine2 = 3, neck = 4, head = 5
        static let lShoulder = 6, lArm = 7, lFore = 8, lHand = 9, lMiddle1 = 16
        static let rShoulder = 25, rArm = 26, rFore = 27, rHand = 28, rMiddle1 = 35
        static let lUpLeg = 44, lLeg = 45, lFoot = 46, lToe = 47, rUpLeg = 48, rLeg = 49, rFoot = 50, rToe = 51
        static let count = 52
        /// Finger bones (canonical) = 10...24 and 29...43.
        static func isFinger(_ k: Int) -> Bool { (k >= 10 && k <= 24) || (k >= 29 && k <= 43) }
    }

    private init?(name: String, file f: RCMeshFile) {
        guard !f.bones.isEmpty, f.bones.count <= 64, f.bones[0].parent < 0 else { return nil }
        self.name = name
        kind = f.kind
        lite = f.lite
        height = f.height
        hipHeight = max(f.hipHeight, 0.2)
        boneCount = f.bones.count
        parent = f.bones.map { $0.parent }
        canon = f.bones.map { $0.canon }
        restT = f.bones.map { $0.t }
        restQ = f.bones.map { $0.q }
        var wp = [V3](repeating: .zero, count: f.bones.count)
        var wq = [simd_quatf](repeating: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), count: f.bones.count)
        for (i, b) in f.bones.enumerated() {
            if b.parent < 0 || b.parent >= i { wp[i] = b.t; wq[i] = b.q }
            else { wp[i] = wp[b.parent] + wq[b.parent].act(b.t); wq[i] = simd_normalize(wq[b.parent] * b.q) }
        }
        restWorldP = wp
        restWorldQ = wq
        invBind = f.bones.map { NSValue(scnMatrix4: SCNMatrix4($0.invBind)) }
        var loc = [Int](repeating: -1, count: B.count)
        for (i, b) in f.bones.enumerated() where b.canon >= 0 && b.canon < B.count { loc[b.canon] = i }
        local = loc
        var gs: [SCNGeometry] = [], ws: [SCNGeometrySource] = [], js: [SCNGeometrySource] = [], sm: [[Int]] = []
        for (li, l) in f.lods.enumerated() {
            guard let gm = CharModel.geometry(l, tangents: li < 2 && CharTune.tangents), let w = l.weights, let j = l.joints else { return nil }
            let (g, mats) = gm
            let (sw, sj) = CharModel.skinSources(w, j, count: l.vertexCount, bones: f.bones.count)
            gs.append(g); ws.append(sw); js.append(sj); sm.append(mats)
        }
        geos = gs; skinW = ws; skinJ = js; subMat = sm
        lodCount = gs.count
        texFiles = f.textures
        if lodCount == 0 { return nil }
    }

    // MARK: cache

    private static let lock = NSLock()
    private static var cache: [String: CharModel] = [:]
    private static var missing: Set<String> = []
    private static var loading: Set<String> = []
    private static var existsCache: [String: Bool] = [:]

    /// Cached load from the bundle (nil = missing / bad file -> procedural fallback). Thread safe; a model that the
    /// background warm-up is building right now is waited for instead of being built twice.
    static func named(_ name: String) -> CharModel? {
        while true {
            lock.lock()
            if let m = cache[name] { lock.unlock(); return m }
            if missing.contains(name) { lock.unlock(); return nil }
            if loading.contains(name) { lock.unlock(); usleep(2000); continue }
            loading.insert(name)
            lock.unlock()
            break
        }
        var m: CharModel? = nil
        if let f = RCMeshFile.load(name) { m = CharModel(name: name, file: f) }
        lock.lock()
        loading.remove(name)
        if let m = m { cache[name] = m } else { missing.insert(name) }
        lock.unlock()
        return m
    }

    /// True when the .rcmesh is in the app bundle (cheap check, no load).
    static func exists(_ name: String) -> Bool {
        lock.lock()
        if let e = existsCache[name] { lock.unlock(); return e }
        lock.unlock()
        let e = CharRes.url(name, "rcmesh") != nil
        lock.lock(); existsCache[name] = e; lock.unlock()
        return e
    }

    private static var warmed = false
    /// Background warm-up of every model + the common clips (first CharacterNode / harness / customize calls it).
    static func warmUp() {
        lock.lock()
        if warmed { lock.unlock(); return }
        warmed = true
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async {
            CharClipLib.preload(["idle", "idle_alert", "walk", "jog", "run", "sprint", "walk_back", "strafe_l", "strafe_r", "fight_idle",
                                 "jab", "cross", "hook_l", "uppercut", "body_shot", "hit_head", "hit_body", "getup_back", "getup_front"])
            for n in CharModelName.all { _ = named(n) }
            CharClipLib.preload(["talk", "phone_talk", "texting", "text_walk", "yell", "sneak", "goofy_run", "run_look_back", "terrified",
                                 "electrocuted", "sit", "drive", "passenger", "pistol_idle", "taser_aim", "block", "mount_top", "mount_bottom"])
            CharClipLib.preload(CharClipLib.allIds())
        }
    }

    // MARK: geometry

    private static func geometry(_ l: RCLod, tangents: Bool) -> (SCNGeometry, [Int])? {
        let vc = l.vertexCount
        guard vc > 0 else { return nil }
        var sources: [SCNGeometrySource] = [
            SCNGeometrySource(data: l.positions, semantic: .vertex, vectorCount: vc, usesFloatComponents: true, componentsPerVector: 3,
                              bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
            SCNGeometrySource(data: l.normals, semantic: .normal, vectorCount: vc, usesFloatComponents: true, componentsPerVector: 3,
                              bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
            SCNGeometrySource(data: l.uvs, semantic: .texcoord, vectorCount: vc, usesFloatComponents: true, componentsPerVector: 2,
                              bytesPerComponent: 4, dataOffset: 0, dataStride: 8)]
        if tangents, let t = tangentData(l) {
            sources.append(SCNGeometrySource(data: t, semantic: .tangent, vectorCount: vc, usesFloatComponents: true, componentsPerVector: 4,
                                             bytesPerComponent: 4, dataOffset: 0, dataStride: 16))
        }
        var els: [SCNGeometryElement] = []
        var mats: [Int] = []
        let isz = l.indexSize
        let subs = l.submeshes.isEmpty ? [RCSubmesh(material: 0, start: 0, count: l.indexCount)] : l.submeshes
        for s in subs {
            guard s.count >= 3, s.start >= 0, (s.start + s.count) * isz <= l.indices.count else { continue }
            let d = l.indices.subdata(in: (s.start * isz)..<((s.start + s.count) * isz))
            els.append(SCNGeometryElement(data: d, primitiveType: .triangles, primitiveCount: s.count / 3, bytesPerIndex: isz))
            mats.append(s.material)
        }
        if els.isEmpty { return nil }
        return (SCNGeometry(sources: sources, elements: els), mats)
    }

    /// Per-vertex tangents (xyz + handedness w) from positions, normals and UVs (the files have no tangent stream).
    static func tangentData(_ l: RCLod) -> Data? {
        let vc = l.vertexCount, ic = l.indexCount
        var tan = [V3](repeating: .zero, count: vc)
        var bit = [V3](repeating: .zero, count: vc)
        var out = [Float](repeating: 0, count: vc * 4)
        let ok: Bool = l.positions.withUnsafeBytes { (pr: UnsafeRawBufferPointer) -> Bool in
            l.uvs.withUnsafeBytes { (ur: UnsafeRawBufferPointer) -> Bool in
                l.normals.withUnsafeBytes { (nr: UnsafeRawBufferPointer) -> Bool in
                    l.indices.withUnsafeBytes { (ir: UnsafeRawBufferPointer) -> Bool in
                        guard pr.count >= vc * 12, ur.count >= vc * 8, nr.count >= vc * 12, ir.count >= ic * l.indexSize else { return false }
                        func P(_ i: Int) -> V3 { V3(pr.loadUnaligned(fromByteOffset: i * 12, as: Float.self), pr.loadUnaligned(fromByteOffset: i * 12 + 4, as: Float.self), pr.loadUnaligned(fromByteOffset: i * 12 + 8, as: Float.self)) }
                        func U(_ i: Int) -> SIMD2<Float> { SIMD2<Float>(ur.loadUnaligned(fromByteOffset: i * 8, as: Float.self), ur.loadUnaligned(fromByteOffset: i * 8 + 4, as: Float.self)) }
                        func I(_ k: Int) -> Int { l.indexSize == 2 ? Int(ir.loadUnaligned(fromByteOffset: k * 2, as: UInt16.self)) : Int(ir.loadUnaligned(fromByteOffset: k * 4, as: UInt32.self)) }
                        var k = 0
                        while k + 2 < ic {
                            let a = I(k), b = I(k + 1), c = I(k + 2)
                            k += 3
                            guard a < vc, b < vc, c < vc else { continue }
                            let p0 = P(a), p1 = P(b), p2 = P(c)
                            let w0 = U(a), w1 = U(b), w2 = U(c)
                            let e1 = p1 - p0, e2 = p2 - p0
                            let d1 = w1 - w0, d2 = w2 - w0
                            let r = d1.x * d2.y - d2.x * d1.y
                            if abs(r) < 1e-12 { continue }
                            let f = 1 / r
                            let t = (e1 * d2.y - e2 * d1.y) * f
                            let s = (e2 * d1.x - e1 * d2.x) * f
                            tan[a] += t; tan[b] += t; tan[c] += t
                            bit[a] += s; bit[b] += s; bit[c] += s
                        }
                        for i in 0..<vc {
                            let n = V3(nr.loadUnaligned(fromByteOffset: i * 12, as: Float.self), nr.loadUnaligned(fromByteOffset: i * 12 + 4, as: Float.self), nr.loadUnaligned(fromByteOffset: i * 12 + 8, as: Float.self))
                            var t = tan[i] - n * simd_dot(n, tan[i])
                            let len = simd_length(t)
                            if len < 1e-8 {
                                let ax: V3 = abs(n.x) < 0.9 ? V3(1, 0, 0) : V3(0, 1, 0)
                                t = simd_normalize(simd_cross(ax, n))
                            } else { t /= len }
                            var w: Float = simd_dot(simd_cross(n, t), bit[i]) < 0 ? -1 : 1
                            if CharTune.tangentFlip { w = -w }
                            out[i * 4] = t.x; out[i * 4 + 1] = t.y; out[i * 4 + 2] = t.z; out[i * 4 + 3] = w
                        }
                        return true
                    }
                }
            }
        }
        return ok ? Data(bytes: out, count: out.count * 4) : nil
    }

    private static func skinSources(_ w: Data, _ j: Data, count vc: Int, bones: Int) -> (SCNGeometrySource, SCNGeometrySource) {
        var wf = [Float](repeating: 0, count: vc * 4)
        var ji = [UInt16](repeating: 0, count: vc * 4)
        w.withUnsafeBytes { (wr: UnsafeRawBufferPointer) in
            j.withUnsafeBytes { (jr: UnsafeRawBufferPointer) in
                let n = min(vc * 4, min(wr.count, jr.count))
                for i in 0..<n {
                    let jv = Int(jr[i])
                    ji[i] = UInt16(jv < bones ? jv : 0)
                    wf[i] = jv < bones ? Float(wr[i]) / 255 : 0
                }
            }
        }
        let sw = SCNGeometrySource(data: Data(bytes: wf, count: wf.count * 4), semantic: .boneWeights, vectorCount: vc, usesFloatComponents: true,
                                   componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
        let sj = SCNGeometrySource(data: Data(bytes: ji, count: ji.count * 2), semantic: .boneIndices, vectorCount: vc, usesFloatComponents: false,
                                   componentsPerVector: 4, bytesPerComponent: 2, dataOffset: 0, dataStride: 8)
        return (sw, sj)
    }

    // MARK: materials

    /// [body, head] PBR materials of a LOD (+ look variant), created on first use (textures load lazily, so LOD0's
    /// 1024 maps are only decoded for characters that come close).
    func materials(lod: Int, variant: CharLookVariant) -> [SCNMaterial] {
        let key = lod * 8 + (variant == .food ? 0 : variant.rawValue)     // food = normal maps + props
        matLock.lock(); defer { matLock.unlock() }
        if let m = mats[key] { return m }
        func tex(_ role: Int) -> UIImage? {
            // this LOD's map, else a shared one (255), else the nearest finer LOD's map
            var best: String? = nil
            for t in texFiles where t.role == role && (t.lod == lod || t.lod == 255) { best = t.file; break }
            if best == nil && role == 0 { for t in texFiles where t.role == 0 && t.lod < lod { best = t.file } }
            guard let f = best, let p = CharRes.path(f) else { return nil }
            return UIImage(contentsOfFile: p)
        }
        let base = tex(0), nrm = tex(1), rough = tex(2)
        func make(_ head: Bool) -> SCNMaterial {
            let m = SCNMaterial()
            m.lightingModel = .physicallyBased
            m.diffuse.contents = base ?? UIColor(white: 0.6, alpha: 1)
            m.diffuse.mipFilter = .linear
            m.diffuse.wrapS = .clamp; m.diffuse.wrapT = .clamp
            if let n = nrm {
                m.normal.contents = n
                m.normal.intensity = CharTune.normalIntensity
                m.normal.mipFilter = .linear
            }
            if let r = rough { m.roughness.contents = r; m.roughness.mipFilter = .linear } else { m.roughness.contents = NSNumber(value: head ? 0.6 : 0.72) }
            m.metalness.contents = NSNumber(value: 0)
            m.isDoubleSided = head && lod == 0            // hair shells
            switch variant {
            case .normal, .food: break
            case .santa:
                if !head { m.shaderModifiers = [.surface: CharModel.santaSurface] }
            case .mannequin:
                m.diffuse.contents = UIColor(red: 0.86, green: 0.82, blue: 0.76, alpha: 1)
                m.roughness.contents = NSNumber(value: 0.32)
                m.normal.intensity = 0.35
            case .figure:
                m.multiply.contents = UIColor(white: 0.18, alpha: 1)
                m.roughness.contents = NSNumber(value: 0.85)
            }
            return m
        }
        let out = [make(false), make(true)]
        mats[key] = out
        return out
    }

    /// Recolors the body texture into a red suit with white fur trim (skin tones stay).
    private static let santaSurface = """
    #pragma body
    float3 c = _surface.diffuse.rgb;
    float l = dot(c, float3(0.299, 0.587, 0.114));
    bool skin = c.r > c.g && c.g > c.b && (c.r - c.b) > 0.12 && c.r > 0.35 && (c.r - c.g) > 0.06;
    if (!skin) {
        float3 red = float3(0.62, 0.035, 0.03) * (0.55 + l * 1.6);
        _surface.diffuse.rgb = mix(red, float3(0.93, 0.92, 0.9), smoothstep(0.7, 0.85, l));
    }
    """

    // MARK: skeleton helpers

    /// Model-space joint positions + rotations for a pose of canonical local rotations (+ hips offset in metres).
    func fk(_ q: (Int) -> simd_quatf, hips: V3) -> (p: [V3], q: [simd_quatf]) {
        var wp = [V3](repeating: .zero, count: boneCount)
        var wq = [simd_quatf](repeating: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), count: boneCount)
        for i in 0..<boneCount {
            let lq = q(canon[i])
            let pi = parent[i]
            if pi < 0 || pi >= i { wp[i] = restT[i] + hips; wq[i] = lq }
            else { wp[i] = wp[pi] + wq[pi].act(restT[i]); wq[i] = simd_normalize(wq[pi] * lq) }
        }
        return (wp, wq)
    }

    /// FK of a clip frame (model space).
    func fk(clip c: RCClip, frame f: Int) -> (p: [V3], q: [simd_quatf]) {
        let fr = max(0, min(f, c.frames - 1))
        return fk({ k in simd_normalize(c.q(fr, k)) }, hips: c.hips[fr] * hipHeight)
    }

    func has(_ k: Int) -> Bool { k >= 0 && k < B.count && local[k] >= 0 }
}

/// Character look + performance numbers.
enum CharTune {
    static let normalIntensity: CGFloat = 0.85
    /// Own tangent stream (else SceneKit derives the tangent frame); -chartan / -chartanflip to compare.
    static let tangents = DevArgs.has("-chartan") || DevArgs.has("-chartanflip")
    static let tangentFlip = DevArgs.has("-chartanflip")
    static let lod1Dist: Float = 9
    static let lod2Dist: Float = 22
    static let fingerDist: Float = 7          // finger bones update only closer than this
    static let halfRateDist: Float = 18       // animate every 2nd frame beyond this
    static let quarterRateDist: Float = 34    // every 4th frame beyond this
}
