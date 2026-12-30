import SceneKit
import SpriteKit
import UIKit

// Frame-time ring buffer (p50 / p95), the SHOW FPS text line, dynamic
// resolution + heat / battery rules, and the values the renderer publishes for the HUD (camera FOV).

/// The last 300 frame times; p50 / p95 recomputed about once a second (no per-frame allocation).
final class FramePerf {
    private var buf = [Float](repeating: 1.0 / 60, count: 300)
    private var sorted = [Float](repeating: 1.0 / 60, count: 300)
    private var head = 0
    private var acc: Float = 0
    /// Milliseconds.
    private(set) var p50: Float = 16.7
    private(set) var p95: Float = 16.7

    /// Adds one frame (seconds); true about once a second, right after p50 / p95 were recomputed.
    func add(_ dt: Float) -> Bool {
        buf[head] = dt
        head = (head + 1) % buf.count
        acc += dt
        if acc < 1 { return false }
        acc = 0
        for i in 0..<buf.count { sorted[i] = buf[i] }
        sorted.sort()
        p50 = sorted[buf.count / 2] * 1000
        p95 = sorted[Int(Float(buf.count) * 0.95)] * 1000
        return true
    }
}

/// Dynamic resolution + heat + battery, evaluated every 5 s from the frame times. The view settings it changes
/// (contentScaleFactor, frame rate) are applied on the main thread by the renderer. Dynamic resolution is off in the
/// simulator (its frame times say nothing about a phone; `-dynres` turns it on) and with `-nodynres`.
struct PerfGovernor {
    var scaleOffset: CGFloat = 0          // dynamic resolution (<= 0)
    var heatOffset: CGFloat = 0           // thermal .serious -0.25, .critical -0.5
    var fps = 60                          // 30 when .critical or in Low Power Mode
    var shadowsOff = false                // thermal .serious and up: sun shadows off
    private var t: Float = 0
    private var clean: Float = 0          // seconds in a row without missed frames
    private var sinceChange: Float = 99
    static let dynamic: Bool = {
        #if targetEnvironment(simulator)
        return DevArgs.has("-dynres")
        #else
        return !DevArgs.has("-nodynres")
        #endif
    }()

    /// Every frame; true when something changed (the renderer re-applies the view settings).
    mutating func tick(dt: Float, p95: Float, tier: Tier, base: CGFloat) -> Bool {
        t += dt
        sinceChange += dt
        if t < 5 { return false }
        t = 0
        var changed = false
        let th = ProcessInfo.processInfo.thermalState
        let lpm = ProcessInfo.processInfo.isLowPowerModeEnabled
        let heat: CGFloat = th == .critical ? -0.5 : (th == .serious ? -0.25 : 0)
        let wantFps = th == .critical || lpm ? 30 : 60
        let wantOff = th == .serious || th == .critical
        if heat != heatOffset { heatOffset = heat; changed = true }
        if wantFps != fps { fps = wantFps; changed = true }
        if wantOff != shadowsOff { shadowsOff = wantOff; changed = true }
        // drop 0.25 when the 5 s p95 misses 60 fps, step back up after 30 s without misses (at most every 10 s;
        // a contentScaleFactor change reallocates the drawables = one hitch)
        if PerfGovernor.dynamic && fps == 60 {
            if p95 <= 17.2 { clean += 5 } else { clean = 0 }
            let lo = tier.minScale - base, hi = min(0, tier.maxScale - base)
            if p95 > 17.5 && sinceChange >= 10 && scaleOffset - 0.25 >= lo - 0.001 {
                scaleOffset -= 0.25; sinceChange = 0; changed = true
            } else if clean >= 30 && sinceChange >= 10 && scaleOffset + 0.25 <= hi + 0.001 {
                scaleOffset += 0.25; sinceChange = 0; clean = 0; changed = true
            }
        }
        return changed
    }
}

/// SHOW FPS: one text line above SceneKit's statistics bar (tier, render scale, frame-time p50 / p95, frame cap).
final class PerfOverlay: SKScene {
    private let label = SKLabelNode(fontNamed: "Menlo-Bold")
    private let shadow = SKLabelNode(fontNamed: "Menlo-Bold")

    override init(size: CGSize) {
        super.init(size: size)
        scaleMode = .resizeFill
        backgroundColor = .clear
        isUserInteractionEnabled = false
        for (l, c) in [(shadow, UIColor.black), (label, UIColor(red: 1, green: 0.93, blue: 0.55, alpha: 1))] {
            l.fontSize = 12
            l.fontColor = c
            l.horizontalAlignmentMode = .left
            l.verticalAlignmentMode = .bottom
            l.text = "measuring..."
            addChild(l)
        }
        place()
    }

    required init?(coder: NSCoder) { nil }

    override func didChangeSize(_ oldSize: CGSize) { place() }

    func set(_ text: String) {
        label.text = text
        shadow.text = text
    }

    /// Top left, under the HUD's clock / rating panel (the bottom belongs to the tips and the statistics bar).
    private func place() {
        label.position = CGPoint(x: 70, y: size.height - 82)
        shadow.position = CGPoint(x: 71, y: size.height - 83)
    }
}

/// Frame measurement on a phone (launch flags, read once at launch):
///   -perflog       print one "RACPERF ..." line a second (frame p50 / p95, render scale, game-loop CPU ms, heat)
///   -quitafter S   exit after S seconds (unattended device runs)
///   -scale X       force the base render scale   -noshadow   sun shadows off   -nomsaa   no MSAA   -nohdr   no HDR / bloom
enum PerfLog {
    static let on: Bool = {
        let v = DevArgs.has("-perflog")
        if v { setvbuf(stdout, nil, _IOLBF, 0) }   // line-buffered: devicectl --console shows each line at once
        return v
    }()
    static let scale: CGFloat? = DevArgs.float("-scale").map { CGFloat($0) }
    static let noShadow = DevArgs.has("-noshadow")
    static let noMSAA = DevArgs.has("-nomsaa")
    static let noHDR = DevArgs.has("-nohdr")
    static let quitAfter: Double? = DevArgs.float("-quitafter").map { Double($0) }
    private static let lock = NSLock()
    private static var cpuSum: Double = 0, cpuMax: Double = 0, cpuN = 0
    /// Game-loop CPU time of one frame (seconds), from the session's updateAtTime.
    static func addCPU(_ s: Double) {
        lock.lock(); cpuSum += s; cpuMax = max(cpuMax, s); cpuN += 1; lock.unlock()
    }
    /// Max ms per second of the game-loop parts: 0 sim ticks, 1 renderer.update, 2 audio.
    private static var secMax = [Double](repeating: 0, count: 3)
    static func addSec(_ i: Int, _ s: Double) { lock.lock(); secMax[i] = max(secMax[i], s); lock.unlock() }
    static func takeSec() -> [Double] {
        lock.lock(); defer { for i in 0..<secMax.count { secMax[i] = 0 }; lock.unlock() }
        return secMax.map { $0 * 1000 }
    }
    /// Renderer sub-parts (max ms per second): chars, vehicles, events/FX spawns, camera+arms, shell/props, fx, night.
    private static var sub = [Double](repeating: 0, count: 7)
    static var created = 0
    static var clipMiss = 0
    static var lodBuild: Double = 0, newMax: Double = 0, applyMax: Double = 0
    static var applyWho = ""
    static func lap(_ t: inout Double, _ i: Int) {
        guard on else { return }
        let n = CACurrentMediaTime()
        sub[i] = max(sub[i], n - t)
        t = n
    }
    /// "chr=.. veh=.. ev=.. cam=.. shl=.. fx=.. nit=.. new=N" (render thread only)
    static func takeSub() -> String {
        let names = ["chr", "veh", "ev", "cam", "shl", "fx", "nit"]
        var out = ""
        for i in 0..<sub.count { out += String(format: "%@=%.1f ", names[i], sub[i] * 1000); sub[i] = 0 }
        out += "new=\(created) clipload=\(clipMiss)"
        out += String(format: " newms=%.1f lodms=%.1f", newMax * 1000, lodBuild * 1000)
        if applyMax > 0.004 { out += String(format: " apply=%.1f ", applyMax * 1000) + applyWho }
        created = 0; clipMiss = 0; newMax = 0; lodBuild = 0; applyMax = 0
        return out
    }
    /// Average + max game-loop CPU ms since the last call.
    static func takeCPU() -> (avg: Double, max: Double) {
        lock.lock(); defer { cpuSum = 0; cpuMax = 0; cpuN = 0; lock.unlock() }
        return (cpuN > 0 ? cpuSum / Double(cpuN) * 1000 : 0, cpuMax * 1000)
    }
}

/// Values the renderer publishes for the HUD (render thread writes, main thread reads).
enum RenderInfo {
    private static let lock = NSLock()
    private static var fovDeg: Float = 66
    /// The camera's vertical field of view this frame (degrees).
    static var fov: Float {
        get { lock.lock(); defer { lock.unlock() }; return fovDeg }
        set { lock.lock(); fovDeg = newValue; lock.unlock() }
    }
}
