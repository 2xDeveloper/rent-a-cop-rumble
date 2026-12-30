import SceneKit
import UIKit
import simd

// Static (0-bone) .rcmesh props: the patrol car body + one wheel, the pistol and the taser. props.json names their
// pivots (VehSeats reads the car's seats and steering wheel). Format: docs/ASSET_FORMAT.md. The files are not part of
// this repo (see CREDITS.md). Callers: VehCarNode for the patrol car, CharMeshNode for the hand props.
// Every function returns a fresh clone (or nil while the file is missing -> callers keep their procedural fallback).
// The geometry (3 LODs via SCNLevelOfDetail, PBR base / normal / roughness) is built once and shared by the clones.
enum PropModels {
    /// Patrol car body without wheels. Origin = ground point midway between the hubs, faces -Z, left side -X.
    static func patrolCarBody() -> SCNNode? { node("prop_patrol_car", lod1: 14, lod2: 40) }
    /// One patrol car wheel. Origin = hub, axle along X, outer face -X (right-side wheels: rotate 180 deg about +Y).
    static func patrolCarWheel() -> SCNNode? { node("prop_patrol_car_wheel", lod1: 10, lod2: 28, texFrom: "prop_patrol_car") }
    /// Pistol / taser. Origin = palm point on the grip, barrel -Z, top +Y.
    static func pistol() -> SCNNode? { node("prop_pistol", lod1: 4, lod2: 12) }
    static func taser() -> SCNNode? { node("prop_taser", lod1: 4, lod2: 12) }
    /// Named pivots from props.json in the prop's local space (e.g. "seat_driver", "wheel_FL", "door_driver",
    /// "steeringWheel"). Prop: "prop_patrol_car" / "patrol_car" / "pistol" / "taser".
    static func pivot(_ prop: String, _ name: String) -> SIMD3<Float>? {
        let id = prop.hasPrefix("prop_") ? prop : "prop_" + prop
        return pivots()[id]?[name]
    }

    // MARK: cache

    private static let lock = NSLock()
    private static var protos: [String: SCNNode] = [:]
    private static var missing: Set<String> = []
    private static var pivotTable: [String: [String: SIMD3<Float>]]? = nil

    private static func node(_ id: String, lod1: Float, lod2: Float, texFrom: String? = nil) -> SCNNode? {
        lock.lock()
        if let p = protos[id] { lock.unlock(); return p.clone() }
        if missing.contains(id) { lock.unlock(); return nil }
        lock.unlock()
        guard let f = RCMeshFile.load(id), let g = build(f, texFrom: texFrom, lod1: lod1, lod2: lod2) else {
            lock.lock(); missing.insert(id); lock.unlock()
            return nil
        }
        let n = SCNNode(geometry: g)
        n.name = id
        n.castsShadow = id == "prop_patrol_car"
        lock.lock()
        if let other = protos[id] { lock.unlock(); return other.clone() }
        protos[id] = n
        lock.unlock()
        return n.clone()
    }

    private static func build(_ f: RCMeshFile, texFrom: String?, lod1: Float, lod2: Float) -> SCNGeometry? {
        var geos: [SCNGeometry] = []
        for l in f.lods {
            guard l.vertexCount > 0 else { continue }
            let src = [
                SCNGeometrySource(data: l.positions, semantic: .vertex, vectorCount: l.vertexCount, usesFloatComponents: true,
                                  componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
                SCNGeometrySource(data: l.normals, semantic: .normal, vectorCount: l.vertexCount, usesFloatComponents: true,
                                  componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
                SCNGeometrySource(data: l.uvs, semantic: .texcoord, vectorCount: l.vertexCount, usesFloatComponents: true,
                                  componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0, dataStride: 8)]
            guard l.indexCount >= 3, l.indices.count >= l.indexCount * l.indexSize else { continue }
            let el = SCNGeometryElement(data: l.indices, primitiveType: .triangles, primitiveCount: l.indexCount / 3,
                                        bytesPerIndex: l.indexSize)
            geos.append(SCNGeometry(sources: src, elements: [el]))
        }
        guard let g0 = geos.first else { return nil }
        let m = material(f, texFrom: texFrom)
        for g in geos { g.materials = [m] }
        var lods: [SCNLevelOfDetail] = []
        if geos.count > 1 { lods.append(SCNLevelOfDetail(geometry: geos[1], worldSpaceDistance: CGFloat(lod1))) }
        if geos.count > 2 { lods.append(SCNLevelOfDetail(geometry: geos[2], worldSpaceDistance: CGFloat(lod2))) }
        g0.levelsOfDetail = lods
        return g0
    }

    private static func material(_ f: RCMeshFile, texFrom: String?) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        var files: [Int: String] = [:]
        for t in f.textures where files[t.role] == nil { files[t.role] = t.file }
        if files.isEmpty, let other = texFrom {
            // the wheel shares the car's JPEGs
            files[0] = other + "_base.jpg"; files[1] = other + "_nrm.jpg"; files[2] = other + "_rough.jpg"
        }
        func img(_ r: Int) -> UIImage? { files[r].flatMap { CharRes.path($0) }.flatMap { UIImage(contentsOfFile: $0) } }
        m.diffuse.contents = img(0) ?? UIColor(white: 0.5, alpha: 1)
        m.diffuse.mipFilter = .linear
        if let n = img(1) { m.normal.contents = n; m.normal.mipFilter = .linear; m.normal.intensity = 0.9 }
        if let r = img(2) { m.roughness.contents = r; m.roughness.mipFilter = .linear } else { m.roughness.contents = NSNumber(value: 0.5) }
        m.metalness.contents = NSNumber(value: 0)
        return m
    }

    private static func pivots() -> [String: [String: SIMD3<Float>]] {
        lock.lock()
        if let p = pivotTable { lock.unlock(); return p }
        lock.unlock()
        var out: [String: [String: SIMD3<Float>]] = [:]
        if let u = CharRes.url("props", "json"), let d = try? Data(contentsOf: u),
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            func v3(_ a: Any?) -> SIMD3<Float>? {
                guard let a = a as? [NSNumber], a.count == 3 else { return nil }
                return SIMD3<Float>(a[0].floatValue, a[1].floatValue, a[2].floatValue)
            }
            for (id, any) in obj {
                guard let e = any as? [String: Any] else { continue }
                var t: [String: SIMD3<Float>] = [:]
                for (k, v) in e {
                    if let p = v3(v) { t[k] = p; continue }
                    if let sub = v as? [String: Any] {
                        let prefix: String
                        switch k {
                        case "wheelHubs": prefix = "wheel_"
                        case "seats": prefix = "seat_"
                        case "doors": prefix = "door_"
                        default: prefix = k + "_"
                        }
                        for (sk, sv) in sub { if let p = v3(sv) { t[prefix + sk] = p } }
                    }
                }
                out[id] = t
            }
        }
        lock.lock(); pivotTable = out; lock.unlock()
        return out
    }
}
