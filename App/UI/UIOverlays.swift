import SwiftUI
import simd

// Passive HUD overlays (never take touches): the fear heartbeat vignette (LocalView.fear: night, lights out,
// scary callouts, the monster), the jump-scare flash, and a teammate's CALL BACKUP ping as a marker on the screen
// (projected from my eye / yaw / pitch; the compass shows it too).

/// Dark heartbeat vignette: the edges close in and thump faster the more scared you are. Nothing below fear 0.06.
/// It beats on the shared NightHeart clock (same beat as the audio thump and the camera vignette);
/// while the HDR night camera does the dark edges itself (NightCam.postActive) only the red pulse above fear 0.6
/// stays, and the black edge never goes past 0.5.
struct FearOverlay: View {
    let fear: Float

    var body: some View {
        if fear > 0.06 {
            let f = Double(min(1, fear))
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                let beat = Double(NightHeart.pulse())
                let post = NightCam.postActive
                let edge = post ? 0 : min(0.5, 0.28 + 0.5 * f + 0.14 * f * beat)
                let red = post ? (f > 0.6 ? 0.55 * (f - 0.6) / 0.4 : 0) : 0.55 * f
                GeometryReader { g in
                    let r = max(g.size.width, g.size.height)
                    ZStack {
                        RadialGradient(colors: [.clear, .clear, Color.black.opacity(edge)],
                                       center: .center, startRadius: r * (0.42 - 0.12 * f), endRadius: r * 0.78)
                        RadialGradient(colors: [.clear, Color(hex: 0x5A0008).opacity(min(0.5, red * (0.45 + 0.55 * beat)))],
                                       center: .center, startRadius: r * (0.36 - 0.1 * f), endRadius: r * 0.7)
                    }
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }
}

/// Jump scare: a blackout that lifts in 0.25 s + a deep red edge (NightFX blacks the scene out at the same instant, then
/// the fringe spike + FOV punch).
struct ScareFlash: View {
    let amount: Float
    var body: some View {
        if amount > 0.01 {
            let a = Double(amount)
            ZStack {
                Color.black.opacity(0.6 * max(0, min(1, (a - 0.45) / 0.55)))
                RadialGradient(colors: [.clear, Color(hex: 0x5A0008).opacity(0.5)], center: .center, startRadius: 80, endRadius: 560)
                    .opacity(a)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }
}

/// Screen-space projection of a world point for the HUD (camera = my eye, yaw, pitch; the camera's real vertical FOV,
/// which the renderer publishes every frame: FIELD OF VIEW setting + sprint / vehicle changes).
enum HUDProject {
    static var vfov: Float { RenderInfo.fov * .pi / 180 }

    /// Returns the point in the view (points) and whether it's in front of me.
    static func screen(_ p: V3, eye: V3, yaw: Float, pitch: Float, size: CGSize) -> (CGPoint, Bool) {
        let f = lookDir(yaw: yaw, pitch: pitch)
        var r = simd_cross(f, V3(0, 1, 0))
        let rl = simd_length(r)
        r = rl > 0.0001 ? r / rl : V3(1, 0, 0)
        let u = simd_cross(r, f)
        let d = p - eye
        let z = simd_dot(d, f)
        let k = Float(size.height / 2) / tan(vfov / 2)
        let zz = max(0.05, abs(z))
        let x = Float(size.width / 2) + simd_dot(d, r) / zz * k * (z < 0 ? -1 : 1)
        let y = Float(size.height / 2) - simd_dot(d, u) / zz * k
        return (CGPoint(x: CGFloat(x), y: CGFloat(y)), z > 0.05)
    }
}

/// A teammate's CALL BACKUP: a pulsing red/blue beacon where they called it (clamped to the screen edge when it's
/// off screen), with who + how far + which floor.
struct BackupMarker: View {
    let h: HUDState
    @State private var pulse = false

    var body: some View {
        if let b = h.backup {
            GeometryReader { g in
                let target = b.pos + V3(0, 1.6, 0)
                let (pt, front) = HUDProject.screen(target, eye: h.eye, yaw: h.yaw, pitch: h.pitch, size: g.size)
                let m: CGFloat = 54
                let onScreen = front && pt.x > m && pt.x < g.size.width - m && pt.y > m + 30 && pt.y < g.size.height - m
                let cx = onScreen ? pt.x : (b.rel > 0 ? m : g.size.width - m)
                let cy = onScreen ? pt.y : min(max(pt.y, 110), g.size.height * 0.55)
                VStack(spacing: 3) {
                    ZStack {
                        Circle().fill(Color(hex: 0xE5383B).opacity(0.35)).frame(width: 50, height: 50)
                            .scaleEffect(pulse ? 1.35 : 0.8).opacity(pulse ? 0 : 1)
                        Image(systemName: "light.beacon.max.fill").font(.system(size: 17, weight: .black)).foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(LinearGradient(colors: [Color(hex: 0xFF5C5F), UI.redDeep], startPoint: .top, endPoint: .bottom)))
                            .overlay(Circle().strokeBorder(Color(hex: 0x56B4FF), lineWidth: 2.5))
                        if !onScreen {
                            Image(systemName: b.rel > 0 ? "chevron.left" : "chevron.right").font(.system(size: 14, weight: .black))
                                .foregroundStyle(.white).offset(x: b.rel > 0 ? -27 : 27)
                        }
                    }
                    HStack(spacing: 4) {
                        Text("BACKUP").foregroundStyle(Color(hex: 0xFF8A8A))
                        Text("\(b.dist)m").foregroundStyle(.white).monospacedDigit()
                        if b.floor != 0 {
                            Image(systemName: b.floor > 0 ? "arrow.up" : "arrow.down").foregroundStyle(UI.gold)
                        }
                    }
                    .font(UI.font(12, .black))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .hudPanel(corner: 8, fill: 0.6)
                    Text(b.by).font(UI.font(10, .black)).foregroundStyle(b.slot >= 0 ? UI.slot(b.slot) : .white)
                        .shadow(color: .black, radius: 0, x: 0, y: 1)
                }
                .position(x: cx, y: cy + 18)
                .animation(.linear(duration: 1.0 / 15), value: cx)
                .animation(.linear(duration: 1.0 / 15), value: cy)
            }
            .onAppear { withAnimation(.easeOut(duration: 0.9).repeatForever(autoreverses: false)) { pulse = true } }
            .allowsHitTesting(false)
        }
    }
}
