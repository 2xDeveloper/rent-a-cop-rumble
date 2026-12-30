import SceneKit
import UIKit
import simd

// Procedural textures for the mall shell: water ripples, escalator tread belt, the image-based-lighting
// environment cube and the sky cube.

enum MatProc {
    /// Tiling water-ripple normal map.
    static func rippleNormal(size: Int = 128) -> UIImage {
        var px = [UInt8](repeating: 255, count: size * size * 4)
        let waves: [(Float, Float, Float, Float)] = [(2, 1, 0.5, 0.0), (1, 3, 0.35, 1.7), (4, 2, 0.22, 3.1), (3, -4, 0.16, 0.6), (6, 5, 0.08, 2.2)]
        let tau = 2 * Float.pi
        for y in 0..<size {
            for x in 0..<size {
                let fx = Float(x) / Float(size), fy = Float(y) / Float(size)
                var dx: Float = 0, dy: Float = 0
                for w in waves {
                    let c = cos(tau * (w.0 * fx + w.1 * fy) + w.3) * w.2 * tau
                    dx += c * w.0
                    dy += c * w.1
                }
                let n = simd_normalize(V3(-dx * 0.06, -dy * 0.06, 1))
                let i = (y * size + x) * 4
                px[i] = UInt8(clampf(n.x * 0.5 + 0.5, 0, 1) * 255)
                px[i + 1] = UInt8(clampf(n.y * 0.5 + 0.5, 0, 1) * 255)
                px[i + 2] = UInt8(clampf(n.z * 0.5 + 0.5, 0, 1) * 255)
            }
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        let img: CGImage? = px.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            return ctx.makeImage()
        }
        if let i = img { return UIImage(cgImage: i) }
        return UIImage()
    }

    /// One escalator tread: x = along the travel direction (0.4 m), y = across (1.1 m). Yellow demarcation edges.
    static func treadTexture() -> UIImage {
        let w: CGFloat = 128, h: CGFloat = 256
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { ctx in
            let c = ctx.cgContext
            uiColor(0x2A2C31).setFill()
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            // cleats: grooves running along the travel direction
            var y: CGFloat = 20
            while y < h - 20 {
                uiColor(0x0E0F12).setFill()
                c.fill(CGRect(x: 14, y: y, width: w - 14, height: 4))
                uiColor(0x464951).setFill()
                c.fill(CGRect(x: 14, y: y + 4, width: w - 14, height: 2))
                y += 11
            }
            // step seam / riser edge (bright steel comb) at the front of each tread
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                               colors: [uiColor(0xD5D8DD).cgColor, uiColor(0x7C8088).cgColor, uiColor(0x15161A).cgColor] as CFArray,
                               locations: [0, 0.55, 1])
            if let g = g { c.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 14, y: 0), options: []) }
            // yellow edge lines
            uiColor(0xF2C230).setFill()
            c.fill(CGRect(x: 0, y: 0, width: w, height: 14))
            c.fill(CGRect(x: 0, y: h - 14, width: w, height: 14))
        }
    }

    private static func face(_ size: Int, _ draw: (CGContext, CGFloat) -> Void) -> UIImage {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let s = CGFloat(size)
        return UIGraphicsImageRenderer(size: CGSize(width: s, height: s), format: fmt).image { ctx in draw(ctx.cgContext, s) }
    }

    private static func vgrad(_ c: CGContext, _ s: CGFloat, _ stops: [(UInt32, CGFloat)]) {
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: stops.map { uiColor($0.0).cgColor } as CFArray,
                           locations: stops.map { $0.1 })
        if let g = g { c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: s), options: []) }
    }

    /// Indoor-mall environment for image-based lighting + reflections: a darker ceiling with rows of
    /// light panels and the skylight strip on top, walls that get darker toward the floor (muted storefront colors up
    /// high, entrance glazing on -x), a dark floor below. Light now comes from above, so faces, shoulders and pillars
    /// get a lit top and a darker underside. Order: +x -x +y -y +z -z.
    static func envCube(size: Int = 128) -> [UIImage] {
        let stores: [UInt32] = [0xA4584B, 0x4A6E98, 0x5A8463, 0xB49A4E, 0x8A5E86, 0x4F8A8A]
        func side(_ k: Int, glazing: Bool) -> UIImage {
            face(size) { c, s in
                vgrad(c, s, [(0xB9B3A7, 0), (0xB4AEA2, 0.3), (0x948E83, 0.45), (0x7E786E, 0.62), (0x6A645A, 0.78), (0x5E584F, 1)])
                // upper-floor storefronts across the atrium (muted, ~60% saturation) with dark glass bands
                for i in 0..<6 {
                    let x = s * (0.03 + 0.165 * CGFloat(i))
                    uiColor(stores[(i + k * 2) % stores.count]).setFill()
                    c.fill(CGRect(x: x, y: s * 0.1, width: s * 0.13, height: s * 0.05))
                    uiColor(0x5C6066).setFill()
                    c.fill(CGRect(x: x, y: s * 0.15, width: s * 0.13, height: s * 0.12))
                }
                // a few ceiling panels seen at a grazing angle near the top edge
                uiColor(0xF2F0EA).setFill()
                for i in 0..<4 { c.fill(CGRect(x: s * (0.06 + 0.24 * CGFloat(i)), y: s * 0.01, width: s * 0.12, height: s * 0.035)) }
                if glazing {
                    uiColor(0xE6EEF6).setFill()
                    c.fill(CGRect(x: s * 0.325, y: s * 0.3, width: s * 0.35, height: s * 0.3))
                    uiColor(0xBFCFDD).setFill()
                    c.fill(CGRect(x: s * 0.325, y: s * 0.52, width: s * 0.35, height: s * 0.08))
                }
            }
        }
        let top = face(size) { c, s in
            uiColor(0x8C877E).setFill()
            c.fill(CGRect(x: 0, y: 0, width: s, height: s))
            // skylight strip down the middle (the atrium vault)
            uiColor(0xD8E6F5).setFill()
            c.fill(CGRect(x: s * 0.2, y: s * 0.4, width: s * 0.6, height: s * 0.2))
            // rows of light panels on both sides of the skylight
            uiColor(0xFFFFFF).setFill()
            for i in 0..<4 {
                for y in [0.12, 0.26, 0.68, 0.82] as [CGFloat] {
                    c.fill(CGRect(x: s * (0.04 + 0.25 * CGFloat(i)), y: s * y, width: s * 0.14, height: s * 0.06))
                }
            }
        }
        let bottom = face(size) { c, s in
            uiColor(0x5C564D).setFill()
            c.fill(CGRect(x: 0, y: 0, width: s, height: s))
        }
        return [side(0, glazing: false), side(1, glazing: true), top, bottom, side(2, glazing: false), side(3, glazing: false)]
    }

    /// After-hours environment: a black ceiling with every third panel lit, a moonlit skylight strip,
    /// near-black walls with one red EXIT glow and two dim signs, a black floor. NightLook swaps it in while the
    /// screen is dark (the GPU pre-filters it once). Order: +x -x +y -y +z -z.
    static func envCubeNight(size: Int = 64) -> [UIImage] {
        func side(_ k: Int) -> UIImage {
            face(size) { c, s in
                vgrad(c, s, [(0x0E1016, 0), (0x0B0D12, 0.5), (0x07080B, 1)])
                if k == 1 {
                    uiColor(0xFF3020).setFill()
                    c.fill(CGRect(x: s * 0.44, y: s * 0.36, width: s * 0.12, height: s * 0.05))
                }
                uiColor(k % 2 == 0 ? 0x24304A : 0x3A2430).setFill()
                c.fill(CGRect(x: s * (0.1 + 0.12 * CGFloat(k)), y: s * 0.22, width: s * 0.16, height: s * 0.04))
                uiColor(0x202C26).setFill()
                c.fill(CGRect(x: s * (0.62 - 0.08 * CGFloat(k)), y: s * 0.25, width: s * 0.14, height: s * 0.035))
            }
        }
        let top = face(size) { c, s in
            uiColor(0x101318).setFill()
            c.fill(CGRect(x: 0, y: 0, width: s, height: s))
            uiColor(0x2A3A66).setFill()
            c.fill(CGRect(x: s * 0.2, y: s * 0.4, width: s * 0.6, height: s * 0.2))
            uiColor(0xC8D4E8).setFill()
            for i in 0..<4 {
                for j in 0..<4 where (i + j) % 3 == 0 {
                    let y: CGFloat = [0.1, 0.25, 0.68, 0.83][j]
                    c.fill(CGRect(x: s * (0.04 + 0.25 * CGFloat(i)), y: s * y, width: s * 0.14, height: s * 0.06))
                }
            }
        }
        let bottom = face(size) { c, s in
            uiColor(0x050608).setFill()
            c.fill(CGRect(x: 0, y: 0, width: s, height: s))
        }
        return [side(0), side(1), top, bottom, side(2), side(3)]
    }

    /// Night sky whose horizon IS the fog color: fogged objects fade into the sky behind them instead
    /// of into a different color (no cardboard cut-outs). Zenith -> horizon -> a dark ground.
    static func nightSkyCube(horizon: UInt32, zenith: UInt32, size: Int = 64) -> [UIImage] {
        func side() -> UIImage {
            face(size) { c, s in vgrad(c, s, [(zenith, 0), (horizon, 0.5), (horizon, 0.56), (0x07090E, 1)]) }
        }
        let top = face(size) { c, s in
            uiColor(zenith).setFill()
            c.fill(CGRect(x: 0, y: 0, width: s, height: s))
        }
        let bottom = face(size) { c, s in
            uiColor(0x07090E).setFill()
            c.fill(CGRect(x: 0, y: 0, width: s, height: s))
        }
        return [side(), side(), top, bottom, side(), side()]
    }

    /// Sky cube for the background. `el` = sun elevation (rad), colors 0xRRGGBB, `night` 0...1 adds stars.
    static func skyCube(size: Int = 96, el: Float, zenith: UInt32, horizon: UInt32, ground: UInt32, glow: UInt32, night: Float) -> [UIImage] {
        func mix(_ a: UInt32, _ b: UInt32, _ t: Float) -> UIColor {
            let ar = Float((a >> 16) & 255), ag = Float((a >> 8) & 255), ab = Float(a & 255)
            let br = Float((b >> 16) & 255), bg = Float((b >> 8) & 255), bb = Float(b & 255)
            return UIColor(red: CGFloat(lerpf(ar, br, t) / 255), green: CGFloat(lerpf(ag, bg, t) / 255), blue: CGFloat(lerpf(ab, bb, t) / 255), alpha: 1)
        }
        func side(sun: Bool, seed: UInt32) -> UIImage {
            face(size) { c, s in
                let rows = size
                for r in 0..<rows {
                    let f = Float(r) / Float(rows - 1)        // 0 top (45 deg up) ... 1 bottom (45 deg down)
                    let col: UIColor
                    if f < 0.5 {
                        let elev = (0.5 - f) * 2               // 1 at top, 0 at horizon
                        col = mix(horizon, zenith, powf(elev, 0.7))
                    } else {
                        let d = (f - 0.5) * 2
                        col = mix(horizon, ground, min(1, d * 3.5))
                    }
                    col.setFill()
                    c.fill(CGRect(x: 0, y: CGFloat(r), width: s, height: 1.5))
                }
                if sun && el > -0.12 {
                    let cy = s * CGFloat(0.5 - 0.5 * tan(max(-0.12, min(el, 0.78))))
                    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                       colors: [uiColor(glow, alpha: 0.95).cgColor, uiColor(glow, alpha: 0.45).cgColor, uiColor(glow, alpha: 0).cgColor] as CFArray,
                                       locations: [0, 0.18, 1])
                    if let g = g {
                        c.drawRadialGradient(g, startCenter: CGPoint(x: s * 0.5, y: cy), startRadius: 0, endCenter: CGPoint(x: s * 0.5, y: cy), endRadius: s * 0.42, options: [])
                    }
                }
                // (no stars: on a 96 px face a 1.5 px dot became a big blurry square on screen)
                _ = seed
            }
        }
        let top = face(size) { c, s in
            mix(zenith, zenith, 0).setFill()
            c.fill(CGRect(x: 0, y: 0, width: s, height: s))
        }
        let bottom = face(size) { c, s in
            mix(ground, ground, 0).setFill()
            c.fill(CGRect(x: 0, y: 0, width: s, height: s))
        }
        return [side(sun: false, seed: 11), side(sun: true, seed: 22), top, bottom, side(sun: false, seed: 33), side(sun: false, seed: 44)]
    }
}
