import SceneKit
import UIKit
import Metal
import simd

// Small shared helpers for SceneKit code.

func uiColor(_ hex: UInt32, alpha: CGFloat = 1) -> UIColor {
    UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

extension SCNVector3 {
    init(_ v: V3) { self.init(v.x, v.y, v.z) }
    var v3: V3 { V3(Float(x), Float(y), Float(z)) }
}

extension SCNNode {
    /// Position from a V3.
    var p3: V3 {
        get { simdPosition }
        set { simdPosition = newValue }
    }
}

/// Graphics tier, picked by GPU family (not RAM):
/// S = apple9+ (A17 Pro, A18, A19), A = apple8 (A15, A16), B = apple6/7 (A13, A14), C = apple5 (A12).
/// The renderer reads the render scale, MSAA and bloom radius from it; `quality` maps it to the simpler setting the
/// models use (S = .high, A = .medium, B / C = .low).
enum Tier: Int, Comparable {
    case c = 0, b, a, s
    static func < (l: Tier, r: Tier) -> Bool { l.rawValue < r.rawValue }
    var name: String { ["C", "B", "A", "S"][rawValue] }
    var down: Tier { Tier(rawValue: max(0, rawValue - 1)) ?? .c }
    var up: Tier { Tier(rawValue: min(3, rawValue + 1)) ?? .s }
    /// Render scale (contentScaleFactor; never above the screen's native scale) and the dynamic-resolution range.
    var renderScale: CGFloat {
        switch self { case .s: return 2.75; case .a: return 2.25; case .b: return 2.0; case .c: return 1.75 }
    }
    var minScale: CGFloat {
        switch self { case .s: return 2.25; case .a: return 1.75; case .b: return 1.5; case .c: return 1.5 }
    }
    var maxScale: CGFloat {
        switch self { case .s: return 3.0; case .a: return 2.5; case .b: return 2.0; case .c: return 1.75 }
    }
    var msaa: Bool { self != .c }
    var bloomRadius: CGFloat {
        switch self { case .s: return 8; case .a: return 6; case .b: return 4; case .c: return 3 }
    }
    var quality: GraphicsQuality {
        switch self { case .s: return .high; case .a: return .medium; case .b, .c: return .low }
    }
}

/// Graphics tier for this device. `-tier S|A|B|C` (screenshots) and `-quality low|medium|high` override it; the
/// GRAPHICS setting moves it (AUTO = detected, SMOOTH = one tier down + 0.25 less render scale, PRETTY = one tier up).
enum DeviceTier {
    /// The `-tier` launch flag, if any.
    static let forced: Tier? = {
        switch DevArgs.value("-tier")?.uppercased() {
        case "S": return .s
        case "A": return .a
        case "B": return .b
        case "C": return .c
        default: return nil
        }
    }()

    /// Detected from the GPU family. The simulator renders the tier-S look (it shows looks, not phone speed).
    static let detected: Tier = {
        #if targetEnvironment(simulator)
        return .s
        #else
        guard let d = MTLCreateSystemDefaultDevice() else { return .b }
        var t: Tier = d.supportsFamily(.apple9) ? .s : (d.supportsFamily(.apple8) ? .a : (d.supportsFamily(.apple6) ? .b : .c))
        if ProcessInfo.processInfo.physicalMemory < 3_500_000_000 { t = min(t, .b) }
        return t
        #endif
    }()

    /// Effective tier for a GRAPHICS setting (0 AUTO, 1 SMOOTH, 2 PRETTY). Low Power Mode counts as SMOOTH on AUTO.
    static func tier(graphics: Int, lowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled) -> Tier {
        if let f = forced { return f }
        let g = graphics == 0 && lowPower ? 1 : graphics
        switch g {
        case 1: return detected.down
        case 2: return detected.up
        default: return detected
        }
    }

    /// Render scale for a GRAPHICS setting, before the screen cap and dynamic resolution.
    static func renderScale(graphics: Int, lowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled) -> CGFloat {
        if let s = PerfLog.scale { return s }
        if let f = forced { return f.renderScale }
        let g = graphics == 0 && lowPower ? 1 : graphics
        switch g {
        case 1: return max(detected.down.minScale, detected.renderScale - 0.25)
        case 2: return detected.up.renderScale
        default: return detected.renderScale
        }
    }

    /// The tier the next match is built with (the saved GRAPHICS setting).
    static var tier: Tier { tier(graphics: GameSettings.load().graphics) }

    /// Quality setting that goes with the tier (`-quality` overrides it).
    static var quality: GraphicsQuality {
        switch DevArgs.value("-quality") {
        case "low": return .low
        case "medium": return .medium
        case "high": return .high
        default: return tier.quality
        }
    }
}
