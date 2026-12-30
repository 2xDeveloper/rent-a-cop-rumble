import SceneKit
import UIKit

// The building: floors/ceilings per level, outer + store walls, storefront facades with name signs, atrium
// railings + bridges, escalators (moving belts), columns, the skylight roof + dome, fountain water, entrance
// doors, the parking lot ground + sky, and ALL lighting/environment.
// Everything is built from `Mall` data (stores, solids, slabs, voids, escalators, exits) so it matches collision.
// Files: MallShell (state + orchestration), MallShellBuild (floors, ceilings, walls, railings, columns, exterior),
// MallShellStores (storefronts, signs, curtain wall, entrance doors), MallShellEsc (escalators, skylight, fountain),
// MallShellLight (lighting, sky, clock, per-frame animation).

final class DoorRig {
    let left = SCNNode(), right = SCNNode()
    var center = V2.zero
    var axis = V3(0, 0, 1)
    var out = V3(1, 0, 0)
    var leaf: Float = 1
    var open: Float = 0
}

final class MallShellNode {
    let node = SCNNode()
    let mall: Mall
    let quality: GraphicsQuality

    var meshes: [String: MSMesh] = [:]
    // animation state
    var belts: [SCNMaterial?] = Array(repeating: nil, count: 8)
    var beltDir: [Float] = Array(repeating: 1, count: 8)
    var beltPhase: [Float] = Array(repeating: 0, count: 8)
    var doors: [DoorRig] = []
    var waterMat: SCNMaterial?
    var jets: [SCNNode] = []
    var signMats: [SCNMaterial] = []
    // lighting
    weak var scene: SCNScene?
    let sun = SCNNode()
    var fills: [SCNNode] = []
    var clock: Float = -1000
    var skyBucket = -1000
    // what the clock / install set, so the night look (NightLook) can replace or multiply it
    // without compounding; while `nightHold` / `skyHold` are on, setClock only updates these bases.
    var keyLight: SCNNode? = nil
    var keyBase: CGFloat = 420
    var keyColor: UIColor = uiColor(0xFFF4E6)
    var sunBase: CGFloat = 800
    var sunColor: UIColor = .white
    var envBase: CGFloat = 0.55
    var fogColor: UIColor = .gray
    var fogColorKey: UInt32 = 0
    var skyFaces: [UIImage] = []
    // the sky cube faces are drawn on a background queue (~15 ms of CPU: a render-thread hitch every 4 game minutes);
    // update() applies them when ready
    let skyLock = NSLock()
    var skyBusy = false
    var skyReady: (faces: [UIImage], fog: UInt32)? = nil
    var nightHold = false
    var skyHold = false
    var signLevel: CGFloat = 0.35
    var signMul: CGFloat = 1 { didSet { if abs(signMul - oldValue) > 0.001 { applySigns() } } }
    func applySigns() { for sm in signMats { sm.emission.intensity = signLevel * signMul } }

    init(mall: Mall, quality: GraphicsQuality) {
        self.mall = mall
        self.quality = quality
        node.name = "mallShell"
        if mall.kind == .supermarket { buildSuperShell() } else if mall.kind == .airport { buildAirportShell() } else {
        buildFloors()
        buildCeilings()
        buildWalls()
        buildFascia()
        buildRailings()
        buildColumns()
        buildStorefronts()
        buildCurtainWall()
        buildDoors()
        buildEscalators()
        buildSkylight()
        buildFountain()
        buildExterior()
        buildRoof()
        if mall.kind == .mall { buildPolish(); buildContactAO() }
        }
        for (key, mesh) in meshes.sorted(by: { $0.key < $1.key }) {
            mesh.build(into: node, name: key, category: key == "ext" ? 3 : 1)
        }
    }

    // MARK: mesh chunks (per level x 4 bands along x, plus the exterior)

    func mesh(_ lv: Int, _ x: Float) -> MSMesh {
        let band = x < -32 ? 0 : (x < 0 ? 1 : (x < 32 ? 2 : 3))
        return meshNamed("L\(lv)_\(band)")
    }

    func meshNamed(_ k: String) -> MSMesh {
        if let m = meshes[k] { return m }
        let m = MSMesh()
        meshes[k] = m
        return m
    }

    var ext: MSMesh { meshNamed("ext") }

    // convenient materials
    var plaster: SCNMaterial { MatLib.get(.plaster) }
    var plasterTile: Float { MatLib.tile(.plaster) }
    var dark: SCNMaterial { MatLib.get(.blackMetal) }
    var steel: SCNMaterial { MatLib.get(.brushedSteel) }
    var chrome: SCNMaterial { MatLib.get(.chrome) }
    var glass: SCNMaterial { MatLib.get(.glass) }
    var marbleM: SCNMaterial { MatLib.get(.marble) }

    /// Horizontal floor-like rectangle split into <= 16 m cells so each lands in the right chunk.
    func flo(_ lv: Int, _ r: Rect, y: Float, _ m: SCNMaterial, tile: Float, down: Bool = false) {
        let c: Float = 16
        var x = r.minX
        while x < r.maxX - 0.001 {
            let x1 = min(r.maxX, (floor(x / c) + 1) * c)
            var z = r.minZ
            while z < r.maxZ - 0.001 {
                let z1 = min(r.maxZ, (floor(z / c) + 1) * c)
                let mm = mesh(lv, (x + x1) * 0.5)
                if down {
                    mm.quad(V3(x, y, z), V3(x1, y, z), V3(x1, y, z1), V3(x, y, z1), n: V3(0, -1, 0), m, tile: tile)
                } else {
                    mm.quad(V3(x, y, z1), V3(x1, y, z1), V3(x1, y, z), V3(x, y, z), n: V3(0, 1, 0), m, tile: tile)
                }
                z = z1
            }
            x = x1
        }
    }
}
