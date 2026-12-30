import SceneKit
import UIKit

// The shared PBR material vocabulary for the whole mall.
// Real CC0 photo textures live in App/Resources/Textures (tex_<name>_col/nrm/rgh.jpg, see CREDITS.md);
// every material falls back to a flat PBR color if its files are missing.
// Materials are cached and shared: never mutate a returned material; ask for a new MatID instead.
// Textured materials expect UVs in METERS divided by `MatLib.tile(id)` (MallShell's mesh builder does that);
// SCNBox-style 0...1 UVs also work, the texture just stretches over the face.

enum MatID: String, CaseIterable {
    // floors
    case terrazzo, tileWhite, tileDark, marble, woodFloor, carpet, carpetCinema, concrete, asphalt, rubberPlay, sidewalk
    // walls / ceilings
    case plaster, plasterDark, ceiling, brick, woodPanel, tileWall, stone
    // metal
    case chrome, brushedSteel, blackMetal, gold, aluminum
    // glass
    case glass, glassDark, mirror
    // fabric / soft
    case fabricRed, fabricBlue, fabricGray, leather, mattress
    // plastic / painted
    case plasticWhite, plasticBlack, plasticRed, plasticYellow, plasticBlue, plasticGreen, paintWhite, paintDark
    // wood
    case woodLight, woodDark
    // nature
    case water, foliage, bark, soil, grass
    // light / screens
    case lightPanel, neonPink, neonBlue, neonWhite, screen, screenOff
    // misc
    case paper, cardboard, rubber, carPaint
}

enum MatLib {
    private static var cache: [String: SCNMaterial] = [:]
    private static var images: [String: UIImage] = [:]
    private static let lock = NSRecursiveLock()

    private struct Spec {
        var tex: String? = nil          // tex_<name>_*.jpg
        var tint: UInt32? = nil         // recolors the photo (keeps its detail)
        var color: UInt32               // flat color / fallback
        var rough: CGFloat
        var metal: CGFloat = 0
        var tile: Float = 2             // meters per texture repeat
        var rghScale: CGFloat = 1
        var nrmScale: CGFloat = 1
    }

    private static func spec(_ id: MatID) -> Spec {
        switch id {
        case .terrazzo: return Spec(tex: "terrazzo", tint: 0x9A8E79, color: 0xB8B0A4, rough: 0.2, tile: 1.6, rghScale: 0.85, nrmScale: 0.35)
        case .tileWhite: return Spec(tex: "tilewhite", tint: 0xBAB6AE, color: 0xCFCBC4, rough: 0.2, tile: 2.4, rghScale: 0.9, nrmScale: 0.7)
        case .tileDark: return Spec(tex: "tilewhite", tint: 0x3C3F48, color: 0x3A3A40, rough: 0.3, tile: 2.4, rghScale: 0.5, nrmScale: 0.7)
        case .marble: return Spec(tex: "marble", color: 0x222225, rough: 0.12, tile: 3.0, rghScale: 0.5)
        case .woodFloor: return Spec(tex: "woodfloor", color: 0xB98A5A, rough: 0.5, tile: 2.2, rghScale: 0.8)
        case .woodLight: return Spec(tex: "wood", tint: 0xD9B47F, color: 0xB98A5A, rough: 0.5, tile: 1.6)
        case .woodDark, .woodPanel: return Spec(tex: "wood", color: 0x5C3B22, rough: 0.5, tile: 1.6)
        case .carpet: return Spec(tex: "carpet", color: 0x6A6A72, rough: 0.95, tile: 2.0, nrmScale: 1.2)
        case .carpetCinema: return Spec(tex: "carpet", tint: 0x6E1422, color: 0x7A1420, rough: 0.95, tile: 2.0, nrmScale: 1.2)
        case .fabricGray: return Spec(tex: "fabric", color: 0x6A6A72, rough: 0.95, tile: 0.6)
        case .fabricRed: return Spec(tex: "fabric", tint: 0xA3202E, color: 0x7A1420, rough: 0.95, tile: 0.6)
        case .fabricBlue: return Spec(tex: "fabric", tint: 0x2B4C9B, color: 0x24407A, rough: 0.95, tile: 0.6)
        case .concrete: return Spec(tex: "concrete", color: 0x9A9A96, rough: 0.85, tile: 3.0)
        case .sidewalk: return Spec(tex: "sidewalk", color: 0x9A9A96, rough: 0.85, tile: 3.0)
        case .asphalt: return Spec(tex: "asphalt", color: 0x2E2E30, rough: 0.9, tile: 3.0)
        case .rubberPlay: return Spec(color: 0x3D8FD1, rough: 0.8)
        case .plaster, .ceiling: return Spec(tex: "plaster", tint: 0xD2C8B6, color: 0xD9D6CF, rough: 0.8, tile: 2.5, rghScale: 0.9, nrmScale: 0.7)
        case .paintWhite: return Spec(color: 0xD9D6CF, rough: 0.8)
        case .plasterDark: return Spec(tex: "plaster", tint: 0x2A2C33, color: 0x34363D, rough: 0.7, tile: 2.5, nrmScale: 0.5)
        case .paintDark: return Spec(color: 0x4A4A50, rough: 0.8)
        case .brick: return Spec(tex: "brick", color: 0x9A4A32, rough: 0.9, tile: 1.6)
        case .tileWall: return Spec(tex: "tilewhite", color: 0xE0E0DA, rough: 0.3, tile: 1.6, rghScale: 0.6)
        case .stone: return Spec(tex: "concrete", tint: 0xB7AFA3, color: 0x8A8580, rough: 0.7, tile: 2.0)
        case .chrome: return Spec(color: 0xE6E6E8, rough: 0.06, metal: 1)
        case .brushedSteel, .aluminum:
            return Spec(tex: "metal", tint: 0xC8CACE, color: 0xB8B8BC, rough: 0.35, metal: 1, tile: 1.0, rghScale: 1.2, nrmScale: 0.4)
        case .blackMetal: return Spec(color: 0x1A1A1C, rough: 0.4, metal: 0.8)
        case .gold: return Spec(color: 0xD4AF37, rough: 0.25, metal: 1)
        case .glass, .mirror: return Spec(color: 0xC8DDE8, rough: 0.05)
        case .glassDark: return Spec(color: 0x203040, rough: 0.05)
        case .leather: return Spec(color: 0x3A2418, rough: 0.55)
        case .mattress: return Spec(color: 0xF4F1EA, rough: 0.9)
        case .plasticWhite, .paper: return Spec(color: 0xF2F2F2, rough: 0.5)
        case .plasticBlack, .rubber, .screenOff: return Spec(color: 0x151515, rough: 0.5)
        case .plasticRed: return Spec(color: 0xD32F2F, rough: 0.45)
        case .plasticYellow: return Spec(color: 0xF2C230, rough: 0.45)
        case .plasticBlue: return Spec(color: 0x1E5FBF, rough: 0.45)
        case .plasticGreen: return Spec(color: 0x2E9E4E, rough: 0.45)
        case .water: return Spec(color: 0x5FA8C8, rough: 0.04)
        case .foliage, .grass: return Spec(color: 0x3E7A2E, rough: 0.8, tile: 6)
        case .bark, .soil: return Spec(color: 0x4A3220, rough: 0.9)
        case .lightPanel, .neonWhite: return Spec(color: 0xFFFFFF, rough: 0.5)
        case .neonPink: return Spec(color: 0xFF3DA8, rough: 0.5)
        case .neonBlue: return Spec(color: 0x3DB8FF, rough: 0.5)
        case .screen: return Spec(color: 0x2060C0, rough: 0.2)
        case .cardboard: return Spec(color: 0xB08A5A, rough: 0.9)
        case .carPaint: return Spec(color: 0x8A1A1A, rough: 0.25, metal: 0.6)
        }
    }

    /// Meters per texture repeat for a MatID (UVs are meters / tile).
    static func tile(_ id: MatID) -> Float { spec(id).tile }

    // MARK: textures

    /// A bundled texture image (tex_<name>_<kind>.jpg), cached; nil if the file is missing.
    static func image(_ name: String, _ kind: String) -> UIImage? {
        let key = "\(name)_\(kind)"
        lock.lock(); defer { lock.unlock() }
        if let i = images[key] { return i }
        let file = "tex_\(key)"
        var path = Bundle.main.path(forResource: file, ofType: "jpg")
        if path == nil { path = Bundle.main.path(forResource: file, ofType: "jpg", inDirectory: "Textures") }
        if path == nil { path = Bundle.main.path(forResource: file, ofType: "jpg", inDirectory: "Resources/Textures") }
        guard let p = path, let img = UIImage(contentsOfFile: p) else { return nil }
        images[key] = img
        return img
    }

    private static func tintedImage(_ name: String, _ hex: UInt32) -> UIImage? {
        let key = "\(name)_tint\(hex)"
        lock.lock(); defer { lock.unlock() }
        if let i = images[key] { return i }
        guard let base = image(name, "col") else { return nil }
        let size = base.size
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let r = UIGraphicsImageRenderer(size: size, format: fmt)
        let out = r.image { ctx in
            // recolor: fill with the color, then let the photo modulate it (overlay + soft light keep its detail)
            uiColor(hex).setFill()
            ctx.cgContext.fill(CGRect(origin: .zero, size: size))
            base.draw(in: CGRect(origin: .zero, size: size), blendMode: .overlay, alpha: 1)
            base.draw(in: CGRect(origin: .zero, size: size), blendMode: .softLight, alpha: 0.5)
        }
        images[key] = out
        return out
    }

    private static func setTex(_ p: SCNMaterialProperty, _ img: Any?) {
        p.contents = img
        p.wrapS = .repeat
        p.wrapT = .repeat
        p.mipFilter = .linear
        p.minificationFilter = .linear
        p.magnificationFilter = .linear
        p.maxAnisotropy = 8
    }

    // MARK: materials

    static func get(_ id: MatID) -> SCNMaterial {
        lock.lock(); defer { lock.unlock() }
        if let m = cache[id.rawValue] { return m }
        let s = spec(id)
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.name = id.rawValue
        var textured = false
        if let t = s.tex {
            let col: UIImage? = s.tint != nil ? tintedImage(t, s.tint!) : image(t, "col")
            if let col = col {
                textured = true
                setTex(m.diffuse, col)
                if let n = image(t, "nrm") { setTex(m.normal, n); m.normal.intensity = s.nrmScale }
                if let r = image(t, "rgh") { setTex(m.roughness, r); m.roughness.intensity = s.rghScale } else { m.roughness.contents = s.rough }
            }
        }
        if !textured {
            m.diffuse.contents = uiColor(s.tint ?? s.color)
            m.roughness.contents = s.rough
        }
        m.metalness.contents = s.metal
        if id == .terrazzo { m.diffuse.intensity = 0.68 } else if id == .tileWhite { m.diffuse.intensity = 0.80 }
        switch id {
        case .lightPanel, .neonWhite, .neonPink, .neonBlue, .screen:
            m.lightingModel = .constant
            m.diffuse.contents = uiColor(s.color)
            m.emission.contents = uiColor(s.color)
            m.emission.intensity = 1.4
        case .ceiling:
            m.emission.contents = uiColor(0x2A2824)    // a faint self-glow only (real shading on the ceiling)
            m.emission.intensity = 1
        case .glass, .mirror:
            m.diffuse.contents = uiColor(0xBFD9E6, alpha: id == .mirror ? 0.9 : 0.16)
            m.roughness.contents = id == .mirror ? 0.02 : 0.04
            m.metalness.contents = id == .mirror ? 1.0 : 0.15
            m.isDoubleSided = true
            m.writesToDepthBuffer = id == .mirror
        case .glassDark:
            m.diffuse.contents = uiColor(0x18242F, alpha: 0.5)
            m.roughness.contents = 0.04
            m.metalness.contents = 0.2
            m.isDoubleSided = true
            m.writesToDepthBuffer = false
        case .water:
            m.diffuse.contents = uiColor(0x3E9FC4, alpha: 0.55)
            m.roughness.contents = 0.03
            m.metalness.contents = 0.1
            setTex(m.normal, MatProc.rippleNormal())
            m.normal.contentsTransform = SCNMatrix4MakeScale(2, 2, 1)
            m.normal.intensity = 0.9
            m.isDoubleSided = true
            m.writesToDepthBuffer = false
        default: break
        }
        cache[id.rawValue] = m
        return m
    }

    /// Ceiling light panels per level: the "day" set and the every-third "night" set that stays on after hours
    /// . Same look as `.lightPanel`; separate materials so NightLook can switch rows off. Cached.
    static func lightPanel(level: Int, night: Bool) -> SCNMaterial {
        let key = "panel\(max(0, min(2, level)))" + (night ? "n" : "d")
        lock.lock(); defer { lock.unlock() }
        if let m = cache[key] { return m }
        let m = (get(.lightPanel).copy() as? SCNMaterial) ?? SCNMaterial()
        m.name = key
        cache[key] = m
        return m
    }

    /// Every per-level panel material made so far (NightLook dims them).
    static var lightPanels: [SCNMaterial] {
        lock.lock(); defer { lock.unlock() }
        return cache.filter { $0.key.hasPrefix("panel") }.map { $0.value }
    }

    /// A MatID's photo texture recolored to `hex` (cached).
    static func tint(_ id: MatID, _ hex: UInt32) -> SCNMaterial {
        let key = "t\(id.rawValue)_\(hex)"
        lock.lock(); defer { lock.unlock() }
        if let m = cache[key] { return m }
        let s = spec(id)
        let m = (get(id).copy() as? SCNMaterial) ?? SCNMaterial()
        if let t = s.tex, let img = tintedImage(t, hex) { setTex(m.diffuse, img) } else { m.diffuse.contents = uiColor(hex) }
        cache[key] = m
        return m
    }

    /// A plain colored PBR material (cached by color/roughness/metalness).
    static func color(_ hex: UInt32, rough: CGFloat = 0.6, metal: CGFloat = 0) -> SCNMaterial {
        let key = "c\(hex)_\(Int(rough * 100))_\(Int(metal * 100))"
        lock.lock(); defer { lock.unlock() }
        if let m = cache[key] { return m }
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = uiColor(hex)
        m.roughness.contents = rough
        m.metalness.contents = metal
        cache[key] = m
        return m
    }

    /// A glowing material (signs, light strips). Bloom picks it up.
    static func emissive(_ hex: UInt32, intensity: CGFloat = 1) -> SCNMaterial {
        let key = "e\(hex)_\(Int(intensity * 100))"
        lock.lock(); defer { lock.unlock() }
        if let m = cache[key] { return m }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = uiColor(hex)
        m.emission.contents = uiColor(hex)
        m.emission.intensity = intensity
        cache[key] = m
        return m
    }

    /// The floor material for a store's interior.
    static func floorMat(for s: Store) -> SCNMaterial {
        switch s.kind {
        case .clothing: return get(s.variant % 2 == 0 ? .woodFloor : .carpet)
        case .shoes: return get(.carpet)
        case .electronics, .phone: return get(.tileWhite)
        case .games, .arcade: return tint(.carpet, s.kind == .arcade ? 0x2A1840 : 0x22262E)
        case .toys: return tint(.tileWhite, 0xBFD8F0)
        case .books, .music, .gifts: return get(.woodFloor)
        case .sports: return tint(.concrete, 0x6A6E78)
        case .beauty, .jewelry: return get(.marble)
        case .candy: return tint(.tileWhite, 0xF6C6DA)
        case .pets, .eyewear, .foodCounter, .restroom: return get(.tileWhite)
        case .furniture: return tint(.carpet, 0xB0A090)
        case .foodCourt: return get(.tileWhite)
        case .cinema: return get(.carpetCinema)
        case .anchor: return s.variant == 0 ? get(.marble) : (s.variant == 1 ? get(.carpet) : get(.woodFloor))
        case .security: return get(.concrete)
        case .lounge: return get(.carpet)
        case .dutyFree, .pharmacy, .liquor, .newsstand, .cafe, .customerService: return get(.tileWhite)
        default: return get(.tileWhite)       // open supermarket/airport areas
        }
    }

    /// Meters per texture repeat for a floor material from `floorMat(for:)` (all use the same table).
    static func floorTile(for s: Store) -> Float {
        switch s.kind {
        case .clothing: return s.variant % 2 == 0 ? tile(.woodFloor) : tile(.carpet)
        case .shoes, .games, .arcade, .furniture: return tile(.carpet)
        case .electronics, .phone, .toys, .candy, .pets, .eyewear, .foodCounter, .restroom, .foodCourt: return tile(.tileWhite)
        case .books, .music, .gifts: return tile(.woodFloor)
        case .sports, .security: return tile(.concrete)
        case .beauty, .jewelry: return tile(.marble)
        case .cinema: return tile(.carpetCinema)
        case .anchor: return s.variant == 0 ? tile(.marble) : (s.variant == 1 ? tile(.carpet) : tile(.woodFloor))
        case .lounge: return tile(.carpet)
        default: return tile(.tileWhite)
        }
    }
}
