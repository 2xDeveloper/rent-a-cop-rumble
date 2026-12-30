import SceneKit
import UIKit
import simd

// Body part geometry for characters, built per Look from lofts and cached.
// Local frames (meters, models face -z): hips node origin = pelvis joint; torso pivot 0.14 above it (waist);
// head pivot (neck base) 0.43 above the torso pivot; arms hang from shoulders along -y; legs hang from the hips.

enum CD {
    static let hipsY: Float = 0.865
    static let torsoY: Float = 0.14
    static let neckY: Float = 0.43
    static let shoulderY: Float = 0.37
    static let thigh: Float = 0.46
    static let shin: Float = 0.34
    static let upperArm: Float = 0.30
    static let foreArm: Float = 0.27
    static let headC: Float = 0.145
    static let reach: Float = 0.795           // max hip-to-ankle distance used by the leg solver
}

struct CharAssets {
    var pelvis: SCNGeometry
    var torso: SCNGeometry
    var head: SCNGeometry
    var upperL: SCNGeometry
    var upperR: SCNGeometry
    var foreL: SCNGeometry
    var foreR: SCNGeometry
    var thigh: SCNGeometry
    var shin: SCNGeometry
    var costumeHead: SCNGeometry?
    var shoulderX: Float
    var headScale: Float
    var hipX: Float = 0.095
    var skin: CharSkin.Built? = nil
}

struct CharRaccoonAssets {
    var body: SCNGeometry
    var head: SCNGeometry
    var tail: SCNGeometry
    var leg: SCNGeometry
}

private struct CStyle {
    var arch: Archetype
    var look: Look
    var slot: UInt32
    var guardish: Bool
    var top: TopStyle
    var bottom: BottomStyle
    var skin: UInt32 = 0
    var hair: UInt32 = 0
    var shirt: UInt32 = 0
    var pants: UInt32 = 0
    var shoe: UInt32 = 0
    var hat: UInt32 = 0
    var cw: Float = 0.195
    var ww: Float = 0.165
    var d: Float = 0.12
    var limb: Float = 1
    var legS: Float = 1
    var belly: Float = 0
    var hs: Float = 1
    var mascot: Bool = false
    var sleeve: Float = 0.15
}

enum CharParts {
    private static let lock = NSLock()
    private static var humanCache: [String: CharAssets] = [:]
    private static var raccoon: CharRaccoonAssets?
    private static var shared: [String: SCNGeometry] = [:]

    private static func skinMat(_ h: UInt32) -> SCNMaterial { MatLib.color(h, rough: 0.55) }
    private static func clothMat(_ h: UInt32) -> SCNMaterial { MatLib.color(h, rough: 0.85) }
    private static func hairMat(_ h: UInt32) -> SCNMaterial { MatLib.color(h, rough: 0.45) }
    private static func shoeMat(_ h: UInt32) -> SCNMaterial { MatLib.color(h, rough: 0.55) }
    private static func metalMat(_ h: UInt32) -> SCNMaterial { MatLib.color(h, rough: 0.3, metal: 1) }

    static func blend(_ a: UInt32, _ b: UInt32, _ t: Float) -> UInt32 {
        func ch(_ s: Int) -> UInt32 {
            let x = Float((a >> UInt32(s)) & 0xFF), y = Float((b >> UInt32(s)) & 0xFF)
            return UInt32(max(0, min(255, x + (y - x) * t)))
        }
        return (ch(16) << 16) | (ch(8) << 8) | ch(0)
    }

    // MARK: humanoid

    static func humanoid(arch: Archetype, look: Look, slotColor: UInt32) -> CharAssets {
        let key = "\(arch.rawValue)_\(look.skin)_\(look.hair)_\(look.hairColor)_\(look.facial)_\(look.body)_\(look.hat)_\(look.glasses)_\(look.top)_\(look.topColor)_\(look.bottom)_\(look.bottomColor)_\(look.shoeColor)_\(slotColor)"
        lock.lock()
        if let a = humanCache[key] { lock.unlock(); return a }
        lock.unlock()
        let a = buildHumanoid(arch: arch, look: look, slotColor: slotColor)
        lock.lock(); humanCache[key] = a; lock.unlock()
        return a
    }

    private static func style(arch: Archetype, look: Look, slotColor: UInt32) -> CStyle {
        let guardish = arch == .officer || arch == .cop
        let top = guardish ? TopStyle.uniform : (TopStyle(rawValue: look.top) ?? .tee)
        let bottom = BottomStyle(rawValue: look.bottom) ?? .jeans
        var s = CStyle(arch: arch, look: look, slot: slotColor, guardish: guardish, top: top, bottom: bottom)
        s.skin = Look.skins[Int(look.skin) % Look.skins.count]
        s.hair = Look.hairColors[Int(look.hairColor) % Look.hairColors.count]
        let cl = Look.cloth
        if arch == .officer { s.shirt = Look.uniformShirt; s.pants = Look.uniformPants; s.shoe = 0x0E0E10; s.hat = 0x1D2A44 }
        else if arch == .cop { s.shirt = 0x14181F; s.pants = 0x101216; s.shoe = 0x0A0A0C; s.hat = 0x14181F }
        else {
            s.shirt = cl[Int(look.topColor) % cl.count]
            s.pants = cl[Int(look.bottomColor) % cl.count]
            s.shoe = cl[Int(look.shoeColor) % cl.count]
            s.hat = cl[(Int(look.topColor) + 5) % cl.count]
        }
        if top == .apron { s.shirt = 0xEDEDEA }
        switch BodyType(rawValue: look.body) ?? .average {
        case .skinny: s.cw = 0.17; s.ww = 0.14; s.d = 0.10; s.limb = 0.84; s.legS = 0.86
        case .average: break
        case .buff: s.cw = 0.235; s.ww = 0.17; s.d = 0.135; s.limb = 1.24; s.legS = 1.12
        case .chunky: s.cw = 0.225; s.ww = 0.22; s.d = 0.165; s.limb = 1.12; s.legS = 1.14; s.belly = 0.12
        }
        if arch == .kid { s.hs = 1.3 }
        if arch == .mascot { s.mascot = true; s.hat = 0; s.top = .mascotSuit }
        switch s.top {
        case .tank, .dress: s.sleeve = 0
        case .tee, .polo, .uniform, .apron: s.sleeve = 0.15
        case .jersey: s.sleeve = 0.18
        default: s.sleeve = 0.40
        }
        if s.mascot { s.sleeve = 0.40 }
        return s
    }

    private static func buildHumanoid(arch: Archetype, look: Look, slotColor: UInt32) -> CharAssets {
        let s = style(arch: arch, look: look, slotColor: slotColor)
        let shX = s.mascot ? 0.37 : s.cw + 0.025
        var costume: SCNGeometry? = nil
        if s.mascot { costume = mascotHead() }
        let hx: Float
        switch BodyType(rawValue: look.body) ?? .average {
        case .skinny: hx = 0.086
        case .average: hx = 0.095
        case .buff: hx = 0.108
        case .chunky: hx = 0.112
        }
        var a = CharAssets(pelvis: pelvis(s), torso: s.mascot ? mascotTorso(s) : torso(s), head: head(s),
                           upperL: upperArm(s, side: 0), upperR: upperArm(s, side: 1),
                           foreL: foreArm(s, side: 0), foreR: foreArm(s, side: 1),
                           thigh: thigh(s), shin: shin(s), costumeHead: costume, shoulderX: shX, headScale: s.hs)
        a.hipX = hx
        if !s.mascot && !DevArgs.has("-noskin") {
            let r = CharSkin.restOffsets(shoulderX: shX, hipX: hx)
            let parts: [CharSkin.PartIn] = [
                .init(geo: a.pelvis, bone: 0, off: r[0]), .init(geo: a.torso, bone: 1, off: r[1]), .init(geo: a.head, bone: 2, off: r[2]),
                .init(geo: a.upperL, bone: 3, off: r[3]), .init(geo: a.upperR, bone: 4, off: r[4]),
                .init(geo: a.foreL, bone: 5, off: r[5]), .init(geo: a.foreR, bone: 6, off: r[6]),
                .init(geo: a.thigh, bone: 7, off: r[7]), .init(geo: a.thigh, bone: 8, off: r[8]),
                .init(geo: a.shin, bone: 9, off: r[9]), .init(geo: a.shin, bone: 10, off: r[10])]
            a.skin = CharSkin.merge(parts)
        }
        return a
    }

    // MARK: torso

    private static func torso(_ s: CStyle) -> SCNGeometry {
        // materials: 0 shirt, 1 skin, 2 gold, 3 black, 4 white/trim, 5 back text, 6 accent
        let isCop = s.arch == .cop
        var accent: UInt32 = blend(s.shirt, 0xFFFFFF, 0.35)
        if s.guardish { accent = 0xC8A030 }
        let mats: [SCNMaterial] = [clothMat(s.shirt), skinMat(s.skin), metalMat(0xD4AF37), MatLib.color(0x101012, rough: 0.5),
                                   clothMat(0xF2F2F2), CharTex.backText(isCop ? "POLICE" : "SECURITY"), clothMat(accent)]
        let b = CharMeshBuilder(materials: 7)
        let w = s.ww, c = s.cw, d = s.d, bl = s.belly
        let rings: [CMRing] = [
            CMRing(y: -0.04, rx: w * 0.92, rz: d * (0.85 + bl)),
            CMRing(y: 0.02, rx: w, rz: d * (0.97 + bl)),
            CMRing(y: 0.15, rx: lerpf(w, c, 0.4), rz: d * (1.0 + bl * 0.7)),
            CMRing(y: 0.29, rx: c, rz: d * 1.03),
            CMRing(y: 0.37, rx: c * 0.99, rz: d * 0.96),
            CMRing(y: 0.42, rx: c * 0.66, rz: d * 0.8),
            CMRing(y: 0.452, rx: c * 0.25, rz: d * 0.45),
            CMRing(y: 0.462, rx: 0.002, rz: 0.002)]
        b.loft(rings, segs: 14, exp: 2.5, mat: 0)
        b.loft(CMShape.box(y0: 0.38, y1: 0.52, rx: 0.052, rz: 0.054), segs: 8, mat: 1)
        switch s.top {
        case .hoodie:
            b.loft(CMShape.sphere(rx: 0.11, ry: 0.07, rz: 0.08), segs: 10, mat: 0, xf: CMXf.make(0, 0.45, d * 0.75))
        case .polo, .buttonUp:
            for sx in [Float(-1), Float(1)] {
                b.loft(CMShape.sphere(rx: 0.05, ry: 0.016, rz: 0.04), segs: 8, mat: 4, xf: CMXf.make(sx * 0.05, 0.445, -0.055, rz: sx * -0.5))
            }
        case .suit:
            for sx in [Float(-1), Float(1)] {
                b.loft(CMShape.sphere(rx: 0.05, ry: 0.016, rz: 0.04), segs: 8, mat: 4, xf: CMXf.make(sx * 0.05, 0.445, -0.055, rz: sx * -0.5))
            }
            b.loft(CMShape.box(y0: 0.08, y1: 0.42, rx: 0.02, rz: 0.008, cz: -d * 1.0), segs: 6, exp: 3, mat: 6)
        case .cardigan:
            b.loft(CMShape.box(y0: 0.02, y1: 0.44, rx: 0.05, rz: 0.02, cz: -d * 1.0), segs: 8, exp: 3, mat: 4)
        case .tracksuit:
            b.loft(CMShape.box(y0: 0.02, y1: 0.45, rx: 0.008, rz: 0.006, cz: -d * 1.03), segs: 6, exp: 3, mat: 4)
        case .jersey:
            b.loft(CMShape.tube(y0: 0.22, y1: 0.28, rx: c * 1.0 + 0.004, rz: d * 1.04 + 0.004), segs: 14, exp: 2.5, mat: 4)
        case .apron:
            b.loft(CMShape.box(y0: 0.0, y1: 0.40, rx: c * 0.82, rz: 0.012, cz: -(d * 1.04)), segs: 10, exp: 4, mat: 6)
            b.loft(CMShape.box(y0: 0.05, y1: 0.12, rx: 0.06, rz: 0.012, cz: -(d * 1.04 + 0.012)), segs: 8, exp: 4, mat: 0)
        case .uniform:
            // gold badge (wearer's left chest = -x), shoulder radio + antenna, SECURITY on the back
            b.loft(CMShape.sphere(rx: 0.03, ry: 0.036, rz: 0.008), segs: 8, mat: 2, xf: CMXf.make(-0.085, 0.30, -d * 1.0 - 0.004))
            b.loft(CMShape.box(y0: -0.04, y1: 0.04, rx: 0.026, rz: 0.018, cx: 0.105, cz: -(d * 0.9)), segs: 8, exp: 4, mat: 3, xf: CMXf.make(0, 0.33, 0))
            b.loft(CMShape.capsule(y0: 0, y1: 0.09, rb: 0.004, rt: 0.004, n: 2), segs: 5, mat: 3, xf: CMXf.make(0.115, 0.40, -(d * 0.85)))
            b.loft(CMShape.box(y0: 0.0, y1: 0.012, rx: c * 0.7, rz: 0.01, cz: -d * 1.02), segs: 10, exp: 4, mat: 3, xf: CMXf.make(0, 0.36, 0))
            b.quad(center: V3(0, 0.29, d * 1.03 + 0.004), right: V3(0.14, 0, 0), up: V3(0, 0.038, 0), mat: 5, xf: CMXf())
        default: break
        }
        return b.build(mats)
    }

    private static func mascotTorso(_ s: CStyle) -> SCNGeometry {
        // 0 sausage, 1 bun, 2 mustard, 3 skin
        let mats: [SCNMaterial] = [MatLib.color(0xB5361F, rough: 0.4), MatLib.color(0xE3B567, rough: 0.8), MatLib.color(0xF5D020, rough: 0.35), skinMat(s.skin)]
        let b = CharMeshBuilder(materials: 4)
        b.loft(CMShape.capsule(y0: -0.52, y1: 0.36, rb: 0.27, rt: 0.27, sx: 1.05, sz: 0.85, n: 5), segs: 16, exp: 2, mat: 0, xf: CMXf.make(0, 0, -0.02))
        b.loft(CMShape.capsule(y0: -0.46, y1: 0.30, rb: 0.31, rt: 0.31, sx: 1.12, sz: 0.9, n: 5), segs: 16, exp: 2, mat: 1, xf: CMXf.make(0, 0, 0.13))
        for i in 0..<7 {
            let y = -0.38 + Float(i) * 0.11
            let x: Float = i % 2 == 0 ? -0.1 : 0.1
            b.loft(CMShape.sphere(rx: 0.075, ry: 0.024, rz: 0.03, n: 4), segs: 8, mat: 2, xf: CMXf.make(x, y, -0.235, rz: i % 2 == 0 ? 0.3 : -0.3))
        }
        b.loft(CMShape.box(y0: 0.34, y1: 0.52, rx: 0.052, rz: 0.054), segs: 8, mat: 3)
        return b.build(mats)
    }

    private static func mascotHead() -> SCNGeometry {
        let b = CharMeshBuilder(materials: 2)
        let cy = CD.headC
        b.loft(CMShape.sphere(rx: 0.215, ry: 0.26, rz: 0.21, n: 10), segs: 18, mat: 0, xf: CMXf.make(0, cy + 0.02, 0.015),
               keep: { p in !(p.z < -0.08 && abs(p.x) < 0.135 && p.y > -0.15 && p.y < 0.2) })
        for i in 0..<5 {
            let a = Float(i) * 0.6 - 1.2
            b.loft(CMShape.sphere(rx: 0.04, ry: 0.02, rz: 0.04, n: 3), segs: 6, mat: 1, xf: CMXf.make(sin(a) * 0.12, cy + 0.22 + 0.04 * cos(a), -0.05 - 0.03 * cos(a)))
        }
        return b.build([MatLib.color(0xB5361F, rough: 0.4), MatLib.color(0xF5D020, rough: 0.35)])
    }

    // MARK: pelvis + legs

    private static func pelvis(_ s: CStyle) -> SCNGeometry {
        // 0 bottoms, 1 belt, 2 buckle, 3 holster, 4 yellow, 5 silver, 6 skirt
        let skirtHex: UInt32 = s.top == .dress ? s.shirt : s.pants
        let mats: [SCNMaterial] = [clothMat(s.pants), MatLib.color(0x0C0C0E, rough: 0.5), metalMat(0xD4AF37), MatLib.color(0x121214, rough: 0.5),
                                   MatLib.color(0xF2C230, rough: 0.4), metalMat(0xC8C8CC), clothMat(skirtHex)]
        let b = CharMeshBuilder(materials: 7)
        let w = s.ww + 0.012, d = s.d
        let rings: [CMRing] = [
            CMRing(y: -0.10, rx: w * 0.85, rz: d * 0.8), CMRing(y: -0.03, rx: w * 1.04, rz: d * (0.95 + s.belly * 0.5)),
            CMRing(y: 0.06, rx: w * 1.0, rz: d * (1.0 + s.belly * 0.5)), CMRing(y: 0.14, rx: w * 0.92, rz: d * 0.92),
            CMRing(y: 0.175, rx: w * 0.5, rz: d * 0.5), CMRing(y: 0.18, rx: 0.002, rz: 0.002)]
        let skirt = s.top == .dress || s.bottom == .skirt
        b.loft(rings, segs: 12, exp: 2.4, mat: skirt ? 6 : 0)
        if skirt {
            let len: Float = s.top == .dress ? 0.46 : 0.30
            let sk: [CMRing] = [CMRing(y: 0.13, rx: w * 0.9, rz: d * 0.9), CMRing(y: 0.0, rx: w * 1.3, rz: d * 1.25),
                                CMRing(y: -len * 0.5, rx: w * 1.55, rz: d * 1.5), CMRing(y: -len, rx: w * 1.8, rz: d * 1.72)]
            b.loft(sk, segs: 14, exp: 2, mat: 6)
        }
        if s.guardish {
            b.loft(CMShape.tube(y0: 0.055, y1: 0.115, rx: w * 1.0 + 0.008, rz: d * 1.0 + 0.008), segs: 12, exp: 2.4, mat: 1)
            b.loft(CMShape.box(y0: 0.07, y1: 0.105, rx: 0.022, rz: 0.006, cz: -(d + 0.012)), segs: 6, exp: 4, mat: 2)
            // taser holster on the right hip, cuff pouch on the left
            b.loft(CMShape.box(y0: -0.09, y1: 0.07, rx: 0.026, rz: 0.042, cx: w + 0.02, cz: -0.01), segs: 8, exp: 4, mat: 3)
            b.loft(CMShape.box(y0: 0.07, y1: 0.092, rx: 0.022, rz: 0.036, cx: w + 0.02, cz: -0.01), segs: 8, exp: 4, mat: 4)
            b.loft(CMShape.box(y0: -0.02, y1: 0.07, rx: 0.018, rz: 0.04, cx: -(w + 0.016), cz: 0.0), segs: 8, exp: 4, mat: 5)
        }
        return b.build(mats)
    }

    private static func legMats(_ s: CStyle) -> (bottom: UInt32, bareLegs: Bool) {
        let bare = s.bottom == .skirt || s.top == .dress
        return (s.pants, bare)
    }

    private static func thigh(_ s: CStyle) -> SCNGeometry {
        let (bot, bare) = legMats(s)
        let b = CharMeshBuilder(materials: 2)
        let r = 0.088 * s.legS
        let shorts = s.bottom == .shorts
        if bare || shorts { b.loft(CMShape.capsule(y0: -CD.thigh, y1: 0.04, rb: r * 0.8, rt: r, n: 3), segs: 10, mat: 1) }
        if !bare {
            if shorts {
                b.loft(CMShape.capsule(y0: 0.04 - 0.26, y1: 0.04, rb: r * 0.9 + 0.006, rt: r + 0.006, n: 3), segs: 10, mat: 0)
            } else {
                b.loft(CMShape.capsule(y0: -CD.thigh, y1: 0.04, rb: r * 0.8, rt: r, n: 3), segs: 10, mat: 0)
            }
        }
        return b.build([clothMat(bot), skinMat(s.skin)])
    }

    private static func shin(_ s: CStyle) -> SCNGeometry {
        let (bot, bare) = legMats(s)
        // 0 bottoms, 1 skin, 2 shoe, 3 sole, 4 boot
        let b = CharMeshBuilder(materials: 5)
        let r = 0.064 * s.legS
        if bare || s.bottom == .shorts {
            b.loft(CMShape.capsule(y0: -CD.shin, y1: 0.03, rb: r * 0.82, rt: r, n: 3), segs: 10, mat: 1)
        } else {
            b.loft(CMShape.capsule(y0: -CD.shin + 0.04, y1: 0.03, rb: r * 0.86, rt: r, n: 3), segs: 10, mat: 0)
        }
        if s.guardish {
            b.loft(CMShape.box(y0: -0.36, y1: -0.17, rx: r * 0.85 + 0.008, rz: r * 0.85 + 0.008), segs: 10, exp: 2.2, mat: 4)
        }
        let fr = 0.052 * s.legS + 0.004
        b.loft(CMShape.box(y0: -0.395, y1: -0.30, rx: fr, rz: 0.135, cz: -0.07), segs: 12, exp: 3.4, mat: 2)
        b.loft(CMShape.box(y0: -0.41, y1: -0.385, rx: fr + 0.004, rz: 0.14, cz: -0.07), segs: 12, exp: 3.4, mat: 3)
        return b.build([clothMat(bot), skinMat(s.skin), shoeMat(s.shoe), MatLib.color(0xEDEDEA, rough: 0.7), MatLib.color(s.guardish ? 0x0E0E10 : s.shoe, rough: 0.5)])
    }

    // MARK: arms

    private static func upperArm(_ s: CStyle, side: Int) -> SCNGeometry {
        // 0 sleeve, 1 skin, 2 armband
        let sleeveHex: UInt32 = s.mascot ? 0xE3B567 : s.shirt
        let b = CharMeshBuilder(materials: 3)
        let r = 0.06 * s.limb
        if s.sleeve < 0.36 { b.loft(CMShape.capsule(y0: -CD.upperArm, y1: 0.045, rb: r * 0.86, rt: r, n: 3), segs: 10, mat: 1) }
        if s.sleeve > 0 {
            let l = min(s.sleeve, 0.345)
            b.loft(CMShape.capsule(y0: 0.045 - l, y1: 0.045, rb: r * 0.88 + (s.sleeve < 0.36 ? 0.004 : 0), rt: r + (s.sleeve < 0.36 ? 0.004 : 0), n: 3), segs: 10, mat: 0)
        }
        if side == 0 && s.slot != 0 && s.guardish {
            b.loft(CMShape.tube(y0: -0.095, y1: -0.04, rx: r * 0.95 + 0.012, rz: r * 0.95 + 0.012), segs: 10, mat: 2)
        }
        return b.build([clothMat(sleeveHex), skinMat(s.skin), MatLib.color(s.slot == 0 ? 0xFFC53D : s.slot, rough: 0.5)])
    }

    private static func foreArm(_ s: CStyle, side: Int) -> SCNGeometry {
        // 0 sleeve, 1 skin / glove, 2 watch
        let sleeveHex: UInt32 = s.mascot ? 0xE3B567 : s.shirt
        let skinHex: UInt32 = s.mascot ? 0xF4F4F4 : s.skin
        let b = CharMeshBuilder(materials: 3)
        let r = 0.048 * s.limb
        if s.sleeve >= 0.4 {
            b.loft(CMShape.capsule(y0: -0.22, y1: 0.02, rb: r * 0.9, rt: r, n: 3), segs: 10, mat: 0)
            b.loft(CMShape.capsule(y0: -CD.foreArm, y1: -0.2, rb: r * 0.8, rt: r * 0.8, n: 3), segs: 10, mat: 1)
        } else {
            b.loft(CMShape.capsule(y0: -CD.foreArm, y1: 0.02, rb: r * 0.86, rt: r, n: 3), segs: 10, mat: 1)
        }
        // mitten hand + thumb
        let hs = 0.8 + 0.2 * s.limb
        b.loft(CMShape.sphere(rx: 0.043 * hs, ry: 0.058, rz: 0.03 * hs, n: 5), segs: 10, mat: 1, xf: CMXf.make(0, -0.318, 0))
        let inward: Float = side == 0 ? 1 : -1
        b.loft(CMShape.capsule(y0: 0, y1: 0.03, rb: 0.015, rt: 0.014, n: 2), segs: 6, mat: 1,
               xf: CMXf.along(V3(inward * 0.03, -0.295, -0.022), V3(inward * 0.045, -0.335, -0.05)))
        if s.guardish && side == 0 {
            b.loft(CMShape.tube(y0: -0.255, y1: -0.225, rx: r * 0.86 + 0.006, rz: r * 0.86 + 0.006), segs: 8, mat: 2)
        }
        return b.build([clothMat(sleeveHex), skinMat(skinHex), MatLib.color(0x151515, rough: 0.4)])
    }

    // MARK: head

    private static func head(_ s: CStyle) -> SCNGeometry {
        // 0 skin, 1 hair, 2 hat, 3 hat accent, 4 frame, 5 lens, 6 stubble, 7 gold
        let look = s.look
        let hairHex = s.hair
        let hatMain: UInt32
        let hatAcc: UInt32
        switch HatStyle(rawValue: look.hat) ?? .none {
        case .campaign: hatMain = 0x7A6638; hatAcc = 0x2B2118
        case .beanie: hatMain = s.hat; hatAcc = blend(s.hat, 0xFFFFFF, 0.5)
        case .headband: hatMain = 0xF2F2F2; hatAcc = 0xD8343A
        default: hatMain = s.hat; hatAcc = blend(s.hat, 0x000000, 0.35)
        }
        let mats: [SCNMaterial] = [skinMat(s.skin), hairMat(hairHex), clothMat(hatMain), clothMat(hatAcc), MatLib.color(0x18181A, rough: 0.4, metal: 0.3),
                                   MatLib.color(0x2A3440, rough: 0.1, metal: 0.4), MatLib.color(blend(s.skin, hairHex, 0.45), rough: 0.7), metalMat(0xD4AF37)]
        let b = CharMeshBuilder(materials: 8)
        b.globalScale = s.hs
        let cy = CD.headC
        func ell(_ c: V3, _ r: V3, _ mat: Int, n: Int = 6, segs: Int = 10, keep: ((V3) -> Bool)? = nil, rx: Float = 0, rz: Float = 0) {
            b.loft(CMShape.sphere(rx: r.x, ry: r.y, rz: r.z, n: n), segs: segs, mat: mat, xf: CMXf.make(c.x, c.y, c.z, rx: rx, rz: rz), keep: keep)
        }
        func cap(_ a: V3, _ c: V3, _ r: Float, _ mat: Int) {
            let len = simd_length(c - a)
            b.loft(CMShape.capsule(y0: 0, y1: len, rb: r, rt: r, n: 2), segs: 6, mat: mat, xf: CMXf.along(a, c))
        }
        // skull, jaw, nose, ears
        ell(V3(0, cy, 0), V3(0.128, 0.148, 0.14), 0, n: 8, segs: 16)
        ell(V3(0, cy - 0.075, -0.03), V3(0.10, 0.085, 0.10), 0, n: 5, segs: 12)
        ell(V3(0, cy - 0.02, -0.14), V3(0.02, 0.026, 0.03), 0, n: 4, segs: 8)
        ell(V3(-0.13, cy, 0.0), V3(0.018, 0.036, 0.026), 0, n: 4, segs: 8)
        ell(V3(0.13, cy, 0.0), V3(0.018, 0.036, 0.026), 0, n: 4, segs: 8)
        if s.mascot { return b.build(mats) }
        // hair
        let hairKeep: (V3) -> Bool = { p in p.y > -0.03 && (p.z > -0.03 || p.y > 0.075) }
        func hairCap(_ sc: Float, _ yoff: Float = 0.004) {
            ell(V3(0, cy + yoff, 0.006), V3(0.133 * sc, 0.152 * sc, 0.145 * sc), 1, n: 8, segs: 16, keep: hairKeep)
        }
        switch HairStyle(rawValue: look.hair) ?? .short {
        case .bald: break
        case .buzz: hairCap(1.012)
        case .short: hairCap(1.05)
        case .curly:
            hairCap(1.05)
            for i in 0..<9 {
                let a = Float(i) / 9 * 2 * Float.pi
                let up: Float = i % 3 == 0 ? 0.11 : 0.075
                ell(V3(sin(a) * 0.1, cy + up + 0.05, cos(a) * 0.1 + 0.01), V3(0.045, 0.04, 0.045), 1, n: 3, segs: 6)
            }
            ell(V3(0, cy + 0.16, 0.0), V3(0.06, 0.04, 0.06), 1, n: 3, segs: 6)
        case .afro:
            ell(V3(0, cy + 0.07, 0.015), V3(0.195, 0.19, 0.185), 1, n: 8, segs: 16, keep: { p in p.y > -0.07 && (p.z > -0.06 || p.y > 0.09) })
        case .mohawk:
            hairCap(1.012)
            b.loft(CMShape.box(y0: cy + 0.1, y1: cy + 0.215, rx: 0.016, rz: 0.115, cz: 0.0), segs: 8, exp: 3, mat: 1)
        case .ponytail:
            hairCap(1.05)
            cap(V3(0, cy + 0.07, 0.13), V3(0, cy - 0.1, 0.21), 0.035, 1)
        case .long:
            hairCap(1.06)
            ell(V3(0, cy - 0.1, 0.075), V3(0.15, 0.23, 0.09), 1, n: 6, segs: 12, keep: { p in p.z > 0.0 })
            ell(V3(-0.128, cy - 0.06, 0.02), V3(0.03, 0.15, 0.06), 1, n: 4, segs: 8)
            ell(V3(0.128, cy - 0.06, 0.02), V3(0.03, 0.15, 0.06), 1, n: 4, segs: 8)
        case .bun:
            hairCap(1.05)
            ell(V3(0, cy + 0.17, 0.05), V3(0.055, 0.055, 0.055), 1, n: 4, segs: 8)
        case .mullet:
            hairCap(1.05)
            ell(V3(0, cy - 0.08, 0.085), V3(0.105, 0.14, 0.06), 1, n: 5, segs: 10, keep: { p in p.z > -0.01 })
        case .spiky:
            hairCap(1.03)
            for i in 0..<8 {
                let a = Float(i) / 8 * 2 * Float.pi
                let dir = simd_normalize(V3(sin(a) * 0.7, 0.75, cos(a) * 0.7))
                let base = V3(0, cy + 0.02, 0) + V3(dir.x * 0.14, dir.y * 0.15, dir.z * 0.14)
                b.loft(CMShape.cone(y0: 0, y1: 0.09, r: 0.032), segs: 6, mat: 1, xf: CMXf.along(base, base + dir * 0.09))
            }
            b.loft(CMShape.cone(y0: 0, y1: 0.1, r: 0.034), segs: 6, mat: 1, xf: CMXf.along(V3(0, cy + 0.15, 0), V3(0, cy + 0.25, 0)))
        case .sidePart:
            hairCap(1.05)
            ell(V3(0.04, cy + 0.12, -0.1), V3(0.09, 0.035, 0.05), 1, n: 4, segs: 8, rz: -0.25)
        }
        // facial hair
        let mouthWindow: (V3) -> Bool = { p in p.z < -0.04 && p.y > -0.075 && abs(p.x) < 0.05 }
        switch FacialHair(rawValue: look.facial) ?? .none {
        case .none: break
        case .stubble:
            ell(V3(0, cy, 0), V3(0.1315, 0.1515, 0.1435), 6, n: 8, segs: 16, keep: { p in p.y < -0.012 && p.z < 0.03 && !mouthWindow(p) })
        case .mustache:
            ell(V3(0, cy - 0.036, -0.134), V3(0.05, 0.013, 0.016), 1, n: 3, segs: 8)
        case .goatee:
            ell(V3(0, cy - 0.105, -0.115), V3(0.03, 0.04, 0.025), 1, n: 4, segs: 8)
            ell(V3(0, cy - 0.036, -0.134), V3(0.04, 0.011, 0.014), 1, n: 3, segs: 8)
        case .beard:
            ell(V3(0, cy, 0), V3(0.136, 0.156, 0.148), 1, n: 8, segs: 16, keep: { p in p.y < -0.025 && p.z < 0.04 && !mouthWindow(p) })
            ell(V3(0, cy - 0.036, -0.134), V3(0.05, 0.013, 0.016), 1, n: 3, segs: 8)
            ell(V3(0, cy - 0.14, -0.075), V3(0.07, 0.05, 0.055), 1, n: 4, segs: 10)
        case .chinstrap:
            ell(V3(0, cy, 0), V3(0.1335, 0.1535, 0.1455), 1, n: 8, segs: 16, keep: { p in p.y < -0.075 && p.y > -0.15 && p.z < 0.03 && !(abs(p.x) < 0.045 && p.z < -0.06) })
        }
        // hats
        switch HatStyle(rawValue: look.hat) ?? .none {
        case .none: break
        case .cap:
            ell(V3(0, cy + 0.025, 0.004), V3(0.139, 0.152, 0.15), 2, n: 8, segs: 16, keep: { p in p.y > -0.015 })
            b.loft(CMShape.box(y0: cy + 0.055, y1: cy + 0.068, rx: 0.115, rz: 0.085, cz: -0.17), segs: 12, exp: 2.6, mat: 3)
            if s.guardish {
                b.loft(CMShape.sphere(rx: 0.026, ry: 0.03, rz: 0.008, n: 4), segs: 8, mat: 7, xf: CMXf.make(0, cy + 0.11, -0.151))
            }
        case .campaign:
            b.loft(CMShape.box(y0: cy + 0.1, y1: cy + 0.26, rx: 0.1, rz: 0.108, cz: 0.0), segs: 14, exp: 2.6, mat: 2)
            b.loft(CMShape.tube(y0: cy + 0.1, y1: cy + 0.155, rx: 0.106, rz: 0.114), segs: 14, exp: 2.6, mat: 3)
            b.loft(CMShape.box(y0: cy + 0.1, y1: cy + 0.112, rx: 0.255, rz: 0.255, cz: -0.015), segs: 16, exp: 2, mat: 2)
            b.loft(CMShape.sphere(rx: 0.1, ry: 0.03, rz: 0.108, n: 3), segs: 14, mat: 2, xf: CMXf.make(0, cy + 0.26, 0))
            b.loft(CMShape.sphere(rx: 0.02, ry: 0.024, rz: 0.006, n: 3), segs: 8, mat: 7, xf: CMXf.make(0, cy + 0.13, -0.116))
        case .beanie:
            ell(V3(0, cy + 0.03, 0.004), V3(0.141, 0.16, 0.152), 2, n: 8, segs: 16, keep: { p in p.y > -0.03 })
            b.loft(CMShape.tube(y0: cy + 0.03, y1: cy + 0.075, rx: 0.143, rz: 0.154), segs: 16, mat: 3)
            ell(V3(0, cy + 0.19, 0.004), V3(0.03, 0.03, 0.03), 3, n: 3, segs: 8)
        case .headband:
            b.loft(CMShape.tube(y0: cy + 0.075, y1: cy + 0.115, rx: 0.1315, rz: 0.1435), segs: 16, mat: 2)
        }
        // glasses
        let gl = GlassesStyle(rawValue: look.glasses) ?? .none
        if gl != .none {
            let exp: Float = gl == .nerd ? 5 : 2.4
            let lr: Float = gl == .aviators ? 0.046 : (gl == .round ? 0.036 : 0.042)
            let lh: Float = gl == .aviators ? 0.042 : (gl == .round ? 0.036 : 0.032)
            for sx in [Float(-1), Float(1)] {
                b.loft(CMShape.box(y0: -0.0035, y1: 0.0035, rx: lr + 0.005, rz: lh + 0.005), segs: 14, exp: exp, mat: 4, xf: CMXf.make(sx * 0.052, cy + 0.025, -0.1305, rx: Float.pi / 2))
                b.loft(CMShape.box(y0: -0.0035, y1: 0.0035, rx: lr, rz: lh), segs: 14, exp: exp, mat: 5, xf: CMXf.make(sx * 0.052, cy + 0.025, -0.1345, rx: Float.pi / 2))
                cap(V3(sx * 0.098, cy + 0.03, -0.095), V3(sx * 0.127, cy + 0.03, 0.0), 0.004, 4)
            }
            b.loft(CMShape.box(y0: -0.003, y1: 0.003, rx: 0.016, rz: 0.005), segs: 6, exp: 3, mat: 4, xf: CMXf.make(0, cy + 0.035, -0.13, rx: Float.pi / 2))
        }
        return b.build(mats)
    }

    // MARK: raccoon

    static func raccoonAssets() -> CharRaccoonAssets {
        lock.lock()
        if let r = raccoon { lock.unlock(); return r }
        lock.unlock()
        let fur = MatLib.color(0x8C8C92, rough: 0.9), dark = MatLib.color(0x26262A, rough: 0.8), belly = MatLib.color(0xD6D2CA, rough: 0.9)
        // body: capsule along z centered at the origin
        let bb = CharMeshBuilder(materials: 3)
        bb.loft(CMShape.capsule(y0: -0.16, y1: 0.16, rb: 0.105, rt: 0.11, sx: 1, sz: 0.95, n: 4), segs: 12, mat: 0, xf: CMXf.make(0, 0, 0, rx: Float.pi / 2))
        bb.loft(CMShape.capsule(y0: -0.12, y1: 0.12, rb: 0.055, rt: 0.055, n: 3), segs: 8, mat: 1, xf: CMXf.make(0, 0.075, 0, rx: Float.pi / 2))
        bb.loft(CMShape.capsule(y0: -0.1, y1: 0.08, rb: 0.07, rt: 0.07, n: 3), segs: 8, mat: 2, xf: CMXf.make(0, -0.06, -0.02, rx: Float.pi / 2))
        let body = bb.build([fur, dark, belly])
        // head (face decal lives on a child cap scaled 0.6)
        let hb = CharMeshBuilder(materials: 3)
        hb.loft(CMShape.sphere(rx: 0.08, ry: 0.082, rz: 0.086, n: 6), segs: 12, mat: 0)
        hb.loft(CMShape.sphere(rx: 0.035, ry: 0.03, rz: 0.055, n: 4), segs: 8, mat: 2, xf: CMXf.make(0, -0.022, -0.085))
        hb.loft(CMShape.sphere(rx: 0.016, ry: 0.013, rz: 0.012, n: 3), segs: 6, mat: 1, xf: CMXf.make(0, -0.008, -0.138))
        for sx in [Float(-1), Float(1)] {
            hb.loft(CMShape.sphere(rx: 0.03, ry: 0.034, rz: 0.012, n: 3), segs: 8, mat: 0, xf: CMXf.make(sx * 0.058, 0.08, 0.0, rz: sx * -0.3))
            hb.loft(CMShape.sphere(rx: 0.016, ry: 0.02, rz: 0.012, n: 3), segs: 6, mat: 1, xf: CMXf.make(sx * 0.058, 0.082, -0.006, rz: sx * -0.3))
        }
        let head = hb.build([fur, dark, belly])
        // tail: ringed, arcing back and up
        let tb = CharMeshBuilder(materials: 2)
        var prev = V3(0, 0, 0)
        for i in 0..<7 {
            let t = Float(i + 1) / 7
            let next = V3(0, 0.02 + 0.2 * t * t + 0.04 * t, 0.07 + 0.34 * t)
            let len = simd_length(next - prev)
            let r: Float = 0.045 - 0.012 * t
            tb.loft(CMShape.capsule(y0: 0, y1: len, rb: r, rt: r, n: 2), segs: 8, mat: i % 2 == 0 ? 0 : 1, xf: CMXf.along(prev, next))
            prev = next
        }
        let tail = tb.build([fur, dark])
        let lb = CharMeshBuilder(materials: 1)
        lb.loft(CMShape.capsule(y0: -0.15, y1: 0.0, rb: 0.03, rt: 0.034, n: 3), segs: 8, mat: 0)
        lb.loft(CMShape.sphere(rx: 0.034, ry: 0.02, rz: 0.04, n: 3), segs: 8, mat: 0, xf: CMXf.make(0, -0.17, -0.012))
        let leg = lb.build([dark])
        let r = CharRaccoonAssets(body: body, head: head, tail: tail, leg: leg)
        lock.lock(); raccoon = r; lock.unlock()
        return r
    }

    // MARK: shared small geometry

    /// Curved face decal patch for a head (radii match the human head ellipsoid, slightly outside).
    static func faceCap() -> SCNGeometry {
        sharedGeometry("facecap") {
            let nx = 12, ny = 10
            let rx: Float = 0.1325, ry: Float = 0.1525, rz: Float = 0.1445
            var verts: [SCNVector3] = [], norms: [SCNVector3] = [], uvs: [CGPoint] = []
            for j in 0...ny {
                for i in 0...nx {
                    let u = Float(i) / Float(nx), v = Float(j) / Float(ny)
                    let az = (u - 0.5) * 1.9
                    let el = (0.5 - v) * 1.5
                    let x = -rx * sin(az) * cos(el), y = ry * sin(el), z = -rz * cos(az) * cos(el)
                    verts.append(SCNVector3(x, y, z))
                    let n = simd_normalize(V3(x / (rx * rx), y / (ry * ry), z / (rz * rz)))
                    norms.append(SCNVector3(n.x, n.y, n.z))
                    uvs.append(CGPoint(x: CGFloat(u), y: CGFloat(v)))
                }
            }
            var ix: [UInt16] = []
            for j in 0..<ny {
                for i in 0..<nx {
                    let a = UInt16(j * (nx + 1) + i), b = UInt16(j * (nx + 1) + i + 1)
                    let c = UInt16((j + 1) * (nx + 1) + i + 1), d = UInt16((j + 1) * (nx + 1) + i)
                    // front faces -z; counter-clockwise seen from outside
                    ix.append(contentsOf: [a, d, c, a, c, b])
                }
            }
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms), SCNGeometrySource(textureCoordinates: uvs)],
                                elements: [SCNGeometryElement(indices: ix, primitiveType: .triangles)])
            return g
        }
    }

    static func skateboard() -> SCNGeometry {
        sharedGeometry("skateboard") {
            let b = CharMeshBuilder(materials: 3)
            b.loft(CMShape.box(y0: 0.07, y1: 0.092, rx: 0.1, rz: 0.4), segs: 12, exp: 3.2, mat: 0)
            b.loft(CMShape.box(y0: 0.092, y1: 0.095, rx: 0.095, rz: 0.39), segs: 12, exp: 3.2, mat: 2)
            for sz in [Float(-1), Float(1)] {
                b.loft(CMShape.box(y0: 0.05, y1: 0.07, rx: 0.075, rz: 0.012, cz: sz * 0.27), segs: 6, exp: 4, mat: 2)
                for sx in [Float(-1), Float(1)] {
                    b.loft(CMShape.box(y0: -0.015, y1: 0.015, rx: 0.036, rz: 0.036), segs: 10, exp: 2, mat: 1, xf: CMXf.make(sx * 0.1, 0.04, sz * 0.27, rz: Float.pi / 2))
                }
            }
            return b.build([MatLib.color(0x3D6BD6, rough: 0.5), MatLib.color(0xF2F2F2, rough: 0.5), MatLib.color(0x1A1A1C, rough: 0.9)])
        }
    }

    static func blobGeometry() -> SCNGeometry {
        sharedGeometry("blob") {
            let p = SCNPlane(width: 1.0, height: 1.0)
            return p
        }
    }

    static func markerGeometry() -> SCNGeometry {
        sharedGeometry("marker") { SCNPlane(width: 0.34, height: 0.34) }
    }

    static func tagGeometry() -> SCNGeometry {
        sharedGeometry("tag") { SCNPlane(width: 1.0, height: 0.25) }
    }

    /// Hand-held props, modeled in forearm space (grip at the hand, y = -0.34, barrel toward -y).
    static func prop(_ name: String) -> SCNGeometry {
        sharedGeometry("prop_" + name) {
            let b = CharMeshBuilder(materials: 4)
            let mats: [SCNMaterial] = [MatLib.color(0xF2C230, rough: 0.4), MatLib.color(0x151515, rough: 0.5), MatLib.color(0xE8E8EC, rough: 0.35, metal: 0.6), MatLib.color(0xB5541E, rough: 0.7)]
            switch name {
            case "taser":
                b.loft(CMShape.box(y0: 0, y1: 0.2, rx: 0.026, rz: 0.03, cz: -0.012), segs: 8, exp: 4, mat: 0, xf: CMXf.make(0, -0.30, 0, rx: Float.pi))
                b.loft(CMShape.box(y0: 0, y1: 0.06, rx: 0.028, rz: 0.032, cz: -0.012), segs: 8, exp: 4, mat: 1, xf: CMXf.make(0, -0.50, 0, rx: Float.pi))
                b.loft(CMShape.box(y0: 0, y1: 0.016, rx: 0.029, rz: 0.033, cz: -0.012), segs: 8, exp: 4, mat: 1, xf: CMXf.make(0, -0.40, 0, rx: Float.pi))
                b.loft(CMShape.box(y0: 0, y1: 0.07, rx: 0.02, rz: 0.022), segs: 8, exp: 4, mat: 1, xf: CMXf.make(0, -0.36, 0.045))
            case "phone":
                b.loft(CMShape.box(y0: -0.006, y1: 0.006, rx: 0.075, rz: 0.038), segs: 8, exp: 4, mat: 1, xf: CMXf.make(0, -0.37, 0))
            case "spray":
                b.loft(CMShape.box(y0: 0, y1: 0.13, rx: 0.028, rz: 0.028), segs: 10, exp: 2, mat: 2, xf: CMXf.make(0, -0.45, 0, rx: Float.pi))
                b.loft(CMShape.box(y0: 0, y1: 0.03, rx: 0.016, rz: 0.016), segs: 8, exp: 2, mat: 1, xf: CMXf.make(0, -0.58, 0, rx: Float.pi))
            case "food":
                b.loft(CMShape.sphere(rx: 0.06, ry: 0.014, rz: 0.045, n: 4), segs: 10, mat: 3, xf: CMXf.make(0, -0.36, -0.02))
                b.loft(CMShape.sphere(rx: 0.014, ry: 0.016, rz: 0.012, n: 3), segs: 6, mat: 2, xf: CMXf.make(0.02, -0.37, -0.02))
            case "bag":
                b.loft(CMShape.box(y0: -0.36, y1: -0.62, rx: 0.1, rz: 0.06), segs: 10, exp: 5, mat: 0, xf: CMXf.make(0, 0, 0.0))
                b.loft(CMShape.tube(y0: -0.36, y1: -0.30, rx: 0.02, rz: 0.01), segs: 6, mat: 1)
            case "cuffs":
                for sx in [Float(-1), Float(1)] {
                    b.loft(CMShape.box(y0: -0.012, y1: 0.012, rx: 0.036, rz: 0.036), segs: 12, exp: 2, mat: 2, xf: CMXf.make(sx * 0.05, -0.37, 0, rz: Float.pi / 2))
                }
            default: break
            }
            return b.build(mats)
        }
    }

    /// Mop: modeled in TORSO space (hands in front of the belly, head on the floor).
    static func mop() -> SCNGeometry {
        sharedGeometry("mop") {
            let b = CharMeshBuilder(materials: 3)
            let a = V3(0.02, 0.45, -0.28), c = V3(0.02, -1.0, -0.95)
            let len = simd_length(c - a)
            b.loft(CMShape.capsule(y0: 0, y1: len, rb: 0.012, rt: 0.012, n: 2), segs: 6, mat: 0, xf: CMXf.along(a, c))
            b.loft(CMShape.box(y0: -0.03, y1: 0.03, rx: 0.12, rz: 0.06), segs: 8, exp: 3, mat: 1, xf: CMXf.make(0.02, -1.01, -0.97))
            b.loft(CMShape.box(y0: 0.0, y1: 0.05, rx: 0.13, rz: 0.07), segs: 8, exp: 3, mat: 2, xf: CMXf.make(0.02, -1.03, -0.97, rx: Float.pi))
            return b.build([MatLib.color(0xB5936A, rough: 0.6), MatLib.color(0xE8E4D6, rough: 0.95), MatLib.color(0x2F7DE1, rough: 0.5)])
        }
    }

    private static func sharedGeometry(_ key: String, _ make: () -> SCNGeometry) -> SCNGeometry {
        lock.lock()
        if let g = shared[key] { lock.unlock(); return g }
        lock.unlock()
        let g = make()
        lock.lock(); shared[key] = g; lock.unlock()
        return g
    }
}
