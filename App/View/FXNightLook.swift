import SceneKit
import UIKit
import simd

// The LIGHTING of the night. NightFX owns the scares (flashlight,
// eyes, lamps, blackouts, night camera post); its capture() / applyLights() hand the light state to this class:
//  - after hours = rows of dead ceiling panels with every third one on (per-level panel materials, MatLib.lightPanel),
//    store signs x 0.35, screens x 0.2, other glows x 0.35, the fills at 22 % (hidden on a dark floor), the key light
//    low and cold, the moon never dimmed inside (tier S: through the skylights; A/B: the dome fill turns moonlight)
//  - a night light-environment cube, swapped in while the screen is dark (a blackout / flicker frame) so the GPU's
//    one-time pre-filtering hitch is never seen
//  - fog that is LIGHTER than the dark objects (silhouettes read against it) and a night sky whose horizon IS the fog;
//    the renderer pulls the far clip in to the fog's end
//  - red EXIT signs over every exit (always on, like a real mall) + a red emergency glow on the wall at night
// Writes happen only when a value changes; colors are cached (no per-frame allocation in the steady state).
// GameRenderer creates it, adds `node` and hands it to NightFX (`night.look`).

final class NightLook {
    let node = SCNNode()
    private let mall: Mall
    private let quality: GraphicsQuality

    // captured once (first night frame)
    private var captured = false
    private var fills: [(node: SCNNode, base: CGFloat, color: UIColor, dome: Bool)] = []
    private var glows: [(mat: SCNMaterial, base: CGFloat, screen: Bool)] = []
    private var ceilingBase: CGFloat = 1
    private var dayEnv: Any? = nil
    private let nightEnv: [UIImage]
    private var envNight = false
    private var envWaitT: Float = 0
    private let nightSky: [UIImage]
    private var skyNight = false

    // smoothed state (0...1)
    private var ah: Float = 0          // after hours (LOCKUP / bit 7)
    private var dk: Float = 0          // my floor dark
    private var lot: Float = 0         // outside at night
    /// 0 = day look, 1 = full night look (the renderer adds the NIGHT BRIGHTNESS exposure with it, zFar follows fogEnd).
    private(set) var nightK: Float = 0
    private(set) var fogEnd: Float = 430

    // last written values
    private var lastPanels: [Float] = [-1, -1, -1, -1, -1, -1]
    private var lastShared: Float = -1
    private var lastCeil: Float = -1
    private var lastGlow: (Float, Float) = (-1, -1)
    private var lastSign: Float = -1
    private var lastFogStep = -1
    private var lastExit: Float = -1
    private var exitGlow: SCNNode? = nil
    private var lightsNight = false
    private var keyState = -1          // 0 day, 1 after hours / dark, 2 lot: the key light's color

    // cached colors
    private static let keyCold = uiColor(0xBFD0FF)
    private static let keyLot = uiColor(0x8FA6FF)
    private static let moonFill = uiColor(0x6F8AD9)
    private static let moon = uiColor(0x7F98E6)
    private static let panelCold = uiColor(0xEAF2FF)
    private var fogColors: [UIColor] = []      // 33 steps from the day fog to the current night fog, rebuilt on change
    private var fogColorsKey: (UInt32, Int) = (0xFFFFFFFF, -1)
    private static let fogAfter: (Float, Float, Float) = (0x0C / 255.0, 0x0F / 255.0, 0x16 / 255.0)
    private static let fogDark: (Float, Float, Float) = (0x0A / 255.0, 0x0D / 255.0, 0x14 / 255.0)
    private static let fogLot: (Float, Float, Float) = (0x15 / 255.0, 0x1B / 255.0, 0x27 / 255.0)

    init(mall: Mall, quality: GraphicsQuality) {
        self.mall = mall
        self.quality = quality
        node.name = "nightLook"
        nightEnv = MatProc.envCubeNight()
        nightSky = MatProc.nightSkyCube(horizon: 0x151B27, zenith: 0x05070D)
        buildExits()
    }

    // MARK: capture

    /// Once, on the first frame: the shell's lights and every glowing material of the building + props.
    func capture(scene: SCNScene, shell: MallShellNode) {
        guard !captured else { return }
        captured = true
        for n in shell.fills {
            guard let l = n.light else { continue }
            fills.append((n, l.intensity, (l.color as? UIColor) ?? .white, mall.kind == .mall && n.simdPosition.y > 15))
        }
        ceilingBase = MatLib.get(.ceiling).emission.intensity
        dayEnv = scene.lightingEnvironment.contents
        var skip = Set<ObjectIdentifier>()
        for m in MatLib.lightPanels + shell.signMats + [MatLib.get(.lightPanel), MatLib.get(.ceiling)] { skip.insert(ObjectIdentifier(m)) }
        var screens = Set<ObjectIdentifier>()
        for (k, m) in PK.texCache where k.hasPrefix("sc|") { screens.insert(ObjectIdentifier(m)) }
        var seen = Set<ObjectIdentifier>()
        let roots = [shell.node, scene.rootNode.childNode(withName: "mallProps", recursively: false)].compactMap { $0 }
        for r in roots {
            r.enumerateHierarchy { n, _ in
                guard let g = n.geometry else { return }
                for m in g.materials where m.lightingModel == .constant && m.emission.contents != nil && m.emission.intensity > 0.05 {
                    let id = ObjectIdentifier(m)
                    if skip.contains(id) || !seen.insert(id).inserted { continue }
                    glows.append((m, m.emission.intensity, screens.contains(id)))
                }
            }
        }
    }

    // MARK: per frame

    /// From NightFX.applyLights every frame. `cut` = NightFX's flicker / blackout multiplier (1 = normal, ~0 = black).
    func apply(scene: SCNScene, shell: MallShellNode, afterHours: Bool, lights: UInt8, myDark: Bool, outside: Bool,
               fogMix: Float, cut cutIn: Float, dt: Float) {
        guard captured else { return }
        let cut = clampf(cutIn, 0, 1)
        // smoothed states (lights die quickly, come back slower; same feel as NightFX's dim)
        func ease(_ v: inout Float, _ on: Bool) { v = approach(v, on ? 1 : 0, dt * (on ? 1.6 : 0.9)) }
        ease(&ah, afterHours && !(outside && afterHours))
        ease(&dk, myDark)
        ease(&lot, afterHours && outside)
        let night = max(ah, max(dk, lot))
        nightK = night

        // ceiling panels, per level: day set off after hours, the 1-in-3 night set at 0.9 / 1.4, both off when dark
        for lv in 0..<3 {
            let dark = lights & (UInt8(1) << UInt8(lv)) != 0
            let a = max(ah, lot)
            var dayK = 1 - a
            var nightK = lerpf(1, 0.9 / 1.4, a)
            if dark { dayK = 0; nightK = 0 }
            setPanel(lv * 2, dayK * cut, night: false, cold: false)
            setPanel(lv * 2 + 1, nightK * cut, night: true, cold: a > 0.5)
        }
        // other maps' own panels share .lightPanel: dimmed to 25 % after hours
        let shared = lerpf(1, 0.25, max(ah, lot)) * (1 - dk) * cut
        if abs(shared - lastShared) > 0.01 {
            lastShared = shared
            let m = MatLib.get(.lightPanel)
            m.emission.intensity = CGFloat(1.4 * shared)
            m.diffuse.intensity = CGFloat(0.16 + 0.84 * min(1, shared))
        }
        // the ceiling's own faint glow
        let ceil = lerpf(1, 0.1, max(ah, lot)) * (1 - dk) * cut
        if abs(ceil - lastCeil) > 0.01 {
            lastCeil = ceil
            MatLib.get(.ceiling).emission.intensity = ceilingBase * CGFloat(ceil)
        }
        // prop glows: screens / menus x 0.2, signs / neon / strips x 0.35 after hours; x 0.05 on a dark floor
        let gs = lerpf(lerpf(1, 0.2, max(ah, lot)), 0.05, dk) * cut
        let gg = lerpf(lerpf(1, 0.35, max(ah, lot)), 0.05, dk) * cut
        if abs(gs - lastGlow.0) > 0.01 || abs(gg - lastGlow.1) > 0.01 {
            lastGlow = (gs, gg)
            for g in glows { g.mat.emission.intensity = g.base * CGFloat(g.screen ? gs : gg) }
        }
        // store name signs (the shell owns their clock level; NightLook only multiplies)
        let sign = lerpf(lerpf(1, 0.35, max(ah, lot)), 0.1, dk) * cut
        if abs(sign - lastSign) > 0.01 { lastSign = sign; shell.signMul = CGFloat(sign) }

        // EXIT signs stay on (blackouts still cut them); the red wall glow only at night
        if abs(cut + night * 10 - lastExit) > 0.01 {
            lastExit = cut + night * 10
            exitGlow?.isHidden = night < 0.05
            exitGlow?.opacity = CGFloat(night * cut)
        }

        // lights: fills x 0.22 after hours, hidden on a dark floor, x 0.15 in the lot; on tiers A/B the dome fill becomes
        // the moonlight (0.55 x, blue); the key light low + cold
        let nightColors = night > 0.5
        for f in fills {
            var m = lerpf(1, f.dome && quality != .high ? 0.55 : 0.22, ah)
            m = lerpf(m, f.dome && quality != .high ? 0.4 : 0, dk)
            m = lerpf(m, 0.15, lot)
            let k = m * cut
            let hide = k < 0.06
            if f.node.isHidden != hide && (hide || k > 0.08) { f.node.isHidden = hide }
            f.node.light?.intensity = f.base * CGFloat(k)
            if nightColors != lightsNight && f.dome && quality != .high { f.node.light?.color = nightColors ? NightLook.moonFill : f.color }
        }
        if let kn = shell.keyLight, let kl = kn.light {
            var m = lerpf(1, 0.25, ah)
            m = lerpf(m, 0.08, dk)
            m = lerpf(m, 220 / 420, lot)
            kl.intensity = shell.keyBase * CGFloat(m * cut)
            let ks = nightColors ? (lot > 0.5 ? 2 : 1) : 0
            if ks != keyState { keyState = ks; kl.color = ks == 2 ? NightLook.keyLot : (ks == 1 ? NightLook.keyCold : shell.keyColor) }
        }
        // the moon: never dimmed inside at night (320, blue); the shell sets the day sun by the clock (and leaves the
        // light alone while nightHold is on)
        if shell.nightHold != nightColors { shell.nightHold = nightColors }
        if let sl = shell.sun.light {
            sl.intensity = CGFloat(lerpf(Float(shell.sunBase), 320, night) * cut)
            if nightColors != lightsNight { sl.color = nightColors ? NightLook.moon : shell.sunColor }
        }
        lightsNight = nightColors

        // environment: the night cube (black ceiling, every third panel lit, moonlit skylight, near-black walls with
        // an EXIT glow), swapped while the screen is dark (or after 1.5 s without a dark frame); intensity by state
        let wantNight = afterHours || myDark
        if wantNight != envNight {
            envWaitT += dt
            if cut < 0.25 || envWaitT > 1.5 {
                envNight = wantNight
                envWaitT = 0
                scene.lightingEnvironment.contents = wantNight ? nightEnv : dayEnv
            }
        } else { envWaitT = 0 }
        var envI = Float(shell.envBase)
        if envNight {
            envI = 0.35
            envI = lerpf(envI, 0.12, dk)
            envI = lerpf(envI, 0.25, lot)
        }
        scene.lightingEnvironment.intensity = CGFloat(envI * max(0.035, cut))

        // fog: lighter than the dark objects, so silhouettes read against it (after hours 12-75 m 0x0C0F16 exp 1.5,
        // my floor dark 3-30 m 0x0A0D14 1.6, the lot at night 7-58 m 0x151B27 2.0)
        _ = fogMix
        var fs: Float = 160, fe: Float = 430, fx: Float = 1
        fs = lerpf(fs, 12, ah); fe = lerpf(fe, 75, ah); fx = lerpf(fx, 1.5, ah)
        fs = lerpf(fs, 3, dk); fe = lerpf(fe, 30, dk); fx = lerpf(fx, 1.6, dk)
        fs = lerpf(fs, 7, lot); fe = lerpf(fe, 58, lot); fx = lerpf(fx, 2.0, lot)
        fogEnd = fe
        scene.fogStartDistance = CGFloat(fs)
        scene.fogEndDistance = CGFloat(fe)
        scene.fogDensityExponent = CGFloat(fx)
        let fa = max(ah, max(dk, lot))
        let colKey = dk > 0.5 ? 1 : (lot > 0.5 ? 2 : 0)
        if fogColorsKey.0 != shell.fogColorKey || fogColorsKey.1 != colKey {
            fogColorsKey = (shell.fogColorKey, colKey)
            let col = colKey == 1 ? NightLook.fogDark : (colKey == 2 ? NightLook.fogLot : NightLook.fogAfter)
            fogColors = NightLook.ramp(from: shell.fogColor, to: col)
            lastFogStep = -1
        }
        let step = Int((fa * 32).rounded())
        if step != lastFogStep, step >= 0, step < fogColors.count {
            lastFogStep = step
            scene.fogColor = fogColors[step]
        }
        // the night sky (horizon = the lot fog) while the night fog is on; the shell keeps its day sky meanwhile
        let wantSky = fa > 0.5
        if wantSky != skyNight {
            skyNight = wantSky
            shell.skyHold = wantSky
            scene.background.contents = wantSky ? nightSky : shell.skyFaces
        }
    }

    private func setPanel(_ i: Int, _ v: Float, night: Bool, cold: Bool) {
        let key = v + (cold ? 10 : 0)
        guard abs(key - lastPanels[i]) > 0.01 else { return }
        let wasCold = lastPanels[i] >= 10
        lastPanels[i] = key
        let m = MatLib.lightPanel(level: i / 2, night: night)
        m.emission.intensity = CGFloat(1.4 * v)
        m.diffuse.intensity = CGFloat(0.16 + 0.84 * min(1, v))
        if cold != wasCold { m.emission.contents = cold ? NightLook.panelCold : UIColor.white }
    }

    /// 33 fog colors from `a` to `b` (built only when the day fog color or the night state changes).
    private static func ramp(from a: UIColor, to b: (Float, Float, Float)) -> [UIColor] {
        var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0, al: CGFloat = 0
        a.getRed(&r, green: &g, blue: &bl, alpha: &al)
        return (0...32).map { i in
            let t = CGFloat(i) / 32
            return UIColor(red: r + (CGFloat(b.0) - r) * t, green: g + (CGFloat(b.1) - g) * t, blue: bl + (CGFloat(b.2) - bl) * t, alpha: 1)
        }
    }

    // MARK: EXIT signs

    private func buildExits() {
        guard !mall.exits.isEmpty else { return }
        let signs = SCNNode()
        let glow = SCNNode()
        let face = NightLook.exitMaterial()
        let side = MatLib.color(0x2A2D33, rough: 0.5, metal: 0.4)
        let gm = SCNMaterial()
        gm.lightingModel = .constant
        gm.diffuse.contents = NightLook.glowImage()
        gm.blendMode = .add
        gm.writesToDepthBuffer = false
        gm.isDoubleSided = true
        for (i, x) in mall.exits.enumerated() where i < 8 {
            let c = x.door.center - x.facing * 0.32
            let yaw = yawOf(x.facing)
            let box = SCNBox(width: 0.62, height: 0.22, length: 0.08, chamferRadius: 0.01)
            box.materials = [face, side, face, side, side, side]
            let n = SCNNode(geometry: box)
            n.simdPosition = V3(c.x, 3.82, c.y)
            n.eulerAngles.y = yaw
            signs.addChildNode(n)
            let p = SCNPlane(width: 1.1, height: 0.75)
            p.firstMaterial = gm
            let g = SCNNode(geometry: p)
            let gc = x.door.center - x.facing * 0.26
            g.simdPosition = V3(gc.x, 3.7, gc.y)
            g.eulerAngles.y = yaw + .pi
            glow.addChildNode(g)
        }
        let s = signs.flattenedClone()
        s.name = "exitSigns"
        s.castsShadow = false
        node.addChildNode(s)
        let g = glow.flattenedClone()
        g.name = "exitGlow"
        g.renderingOrder = 40
        g.castsShadow = false
        g.isHidden = true
        node.addChildNode(g)
        exitGlow = g
    }

    private static func exitMaterial() -> SCNMaterial {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let w: CGFloat = 256, h: CGFloat = 92
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { ctx in
            uiColor(0xC8180C).setFill()
            ctx.cgContext.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let st = NSMutableParagraphStyle()
            st.alignment = .center
            let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 62, weight: .heavy), .foregroundColor: UIColor.white,
                                                    .paragraphStyle: st, .kern: 6]
            ("EXIT" as NSString).draw(in: CGRect(x: 0, y: 8, width: w, height: h), withAttributes: a)
        }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = img
        m.emission.contents = img
        m.emission.intensity = 1.8
        return m
    }

    private static func glowImage() -> UIImage {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let s: CGFloat = 128
        return UIGraphicsImageRenderer(size: CGSize(width: s, height: s), format: fmt).image { ctx in
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                               colors: [UIColor(red: 1, green: 0.16, blue: 0.08, alpha: 0.25).cgColor,
                                        UIColor(red: 1, green: 0.16, blue: 0.08, alpha: 0).cgColor] as CFArray, locations: [0, 1])
            if let g = g {
                ctx.cgContext.drawRadialGradient(g, startCenter: CGPoint(x: s / 2, y: s * 0.42), startRadius: 0,
                                                 endCenter: CGPoint(x: s / 2, y: s * 0.42), endRadius: s * 0.5, options: [])
            }
        }
    }
}
