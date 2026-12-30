import SwiftUI
import UIKit

// Shared look for every screen: colors, chunky rounded fonts, gradient buttons, dark panels, the backdrop, the logo.

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

enum UI {
    static let navyDeep = Color(hex: 0x0A1224)
    static let gold = Color(hex: 0xFFC53D)
    static let goldDeep = Color(hex: 0xE08A0C)
    static let red = Color(hex: 0xE5383B)
    static let redDeep = Color(hex: 0x9E1B1E)
    static let blueDeep = Color(hex: 0x1A4DA8)
    static let green = Color(hex: 0x3DDC84)
    static let greenDeep = Color(hex: 0x1E8F4E)
    static let steel = Color(hex: 0x8A97B5)

    static func slot(_ i: Int) -> Color { Color(hex: slotColors[((i % 4) + 4) % 4]) }
    static func font(_ size: CGFloat, _ w: Font.Weight = .heavy) -> Font { .system(size: size, weight: w, design: .rounded) }

    static let tapHaptic = UIImpactFeedbackGenerator(style: .light)
    static func tap() { AudioManager.shared.ui(.tap) }
    static func back() { AudioManager.shared.ui(.back) }
}

/// Dark translucent panel (cheap: no blur, safe to draw over a moving 3D view).
struct HUDPanel: ViewModifier {
    var corner: CGFloat = 12
    var fill: Double = 0.5
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(Color.black.opacity(fill)))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    }
}

/// Menu panel (glassy navy).
struct MenuPanel: ViewModifier {
    var corner: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x1B2D58, alpha: 0.92), Color(hex: 0x0E1A36, alpha: 0.94)], startPoint: .top, endPoint: .bottom))
            )
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1.5))
    }
}

extension View {
    func hudPanel(corner: CGFloat = 12, fill: Double = 0.5) -> some View { modifier(HUDPanel(corner: corner, fill: fill)) }
    func menuPanel(corner: CGFloat = 18) -> some View { modifier(MenuPanel(corner: corner)) }
}

/// Chunky gradient button with a hard bottom edge.
struct ChunkyStyle: ButtonStyle {
    var top: Color = UI.gold
    var bottom: Color = UI.goldDeep
    var text: Color = Color(hex: 0x1A1205)
    var size: CGFloat = 20
    var corner: CGFloat = 16
    var height: CGFloat = 52
    func makeBody(configuration: Configuration) -> some View {
        let p = configuration.isPressed
        return configuration.label
            .font(UI.font(size))
            .foregroundStyle(text)
            .padding(.horizontal, 20)
            .frame(minHeight: height)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: corner, style: .continuous).fill(bottom.opacity(0.85)).offset(y: p ? 1 : 4)
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Color.white.opacity(0.4), lineWidth: 1.5))
                        .offset(y: p ? 3 : 0)
                }
            )
            .offset(y: p ? 3 : 0)
            .scaleEffect(p ? 0.98 : 1)
            .animation(.easeOut(duration: 0.08), value: p)
    }
}

extension ChunkyStyle {
    static var gold: ChunkyStyle { ChunkyStyle() }
    static var blue: ChunkyStyle { ChunkyStyle(top: Color(hex: 0x4C9BFF), bottom: UI.blueDeep, text: .white) }
    static var red: ChunkyStyle { ChunkyStyle(top: Color(hex: 0xFF5C5F), bottom: UI.redDeep, text: .white) }
    static var green: ChunkyStyle { ChunkyStyle(top: Color(hex: 0x5BF09B), bottom: UI.greenDeep, text: Color(hex: 0x06210F)) }
    static var steel: ChunkyStyle { ChunkyStyle(top: Color(hex: 0x4A5C86), bottom: Color(hex: 0x1F2C4E), text: .white) }
}

struct ChunkyButton: View {
    let title: String
    var icon: String? = nil
    var style: ChunkyStyle = .gold
    let action: () -> Void
    var body: some View {
        Button {
            UI.tap(); action()
        } label: {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(UI.font(style.size - 2)) }
                Text(title).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(style)
    }
}

struct BackButton: View {
    let action: () -> Void
    var body: some View {
        Button { UI.back(); action() } label: {
            Image(systemName: "chevron.left").font(UI.font(18)).foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(LinearGradient(colors: [Color(hex: 0x4A5C86), Color(hex: 0x1F2C4E)], startPoint: .top, endPoint: .bottom)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 1.5))
        }
    }
}

struct ScreenHeader: View {
    let title: String
    var onBack: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 12) {
            if let onBack { BackButton(action: onBack) }
            Text(title).font(UI.font(26, .black)).foregroundStyle(UI.gold).shadow(color: .black.opacity(0.5), radius: 0, x: 0, y: 2)
            Spacer()
        }
    }
}

// MARK: - Shapes

struct SheriffStar: Shape {
    var points = 6
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY)
        let outer = min(r.width, r.height) / 2 * 0.86
        let inner = outer * 0.52
        let ball = outer * 0.17
        let n = points * 2
        for i in 0..<n {
            let a = -Double.pi / 2 + Double(i) * Double.pi / Double(points)
            let rad = i % 2 == 0 ? outer : inner
            let pt = CGPoint(x: c.x + CGFloat(cos(a)) * rad, y: c.y + CGFloat(sin(a)) * rad)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        for i in 0..<points {
            let a = -Double.pi / 2 + Double(i) * 2 * Double.pi / Double(points)
            let pt = CGPoint(x: c.x + CGFloat(cos(a)) * outer, y: c.y + CGFloat(sin(a)) * outer)
            p.addEllipse(in: CGRect(x: pt.x - ball, y: pt.y - ball, width: ball * 2, height: ball * 2))
        }
        return p
    }
}

struct Parallelogram: Shape {
    var skew: CGFloat = 14
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + skew, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - skew, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// "RENT-A-COP RUMBLE" badge logo.
struct LogoBadge: View {
    var scale: CGFloat = 1
    var body: some View {
        VStack(spacing: -10) {
            HStack(spacing: 10) {
                SheriffStar().fill(LinearGradient(colors: [UI.gold, UI.goldDeep], startPoint: .top, endPoint: .bottom))
                    .frame(width: 44, height: 44).shadow(color: .black.opacity(0.5), radius: 0, x: 0, y: 3)
                Text("RENT-A-COP")
                    .font(.system(size: 46, weight: .black, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [Color(hex: 0xFFE8A3), UI.gold, UI.goldDeep], startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.6), radius: 0, x: 0, y: 3)
                    .lineLimit(1).minimumScaleFactor(0.6)
                SheriffStar().fill(LinearGradient(colors: [UI.gold, UI.goldDeep], startPoint: .top, endPoint: .bottom))
                    .frame(width: 44, height: 44).shadow(color: .black.opacity(0.5), radius: 0, x: 0, y: 3)
            }
            .padding(.horizontal, 22).padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x23407F), UI.navyDeep], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(
                        LinearGradient(colors: [Color(hex: 0xFFE8A3), UI.goldDeep], startPoint: .top, endPoint: .bottom), lineWidth: 5))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(UI.gold.opacity(0.35), lineWidth: 1.5).padding(7))
            )
            .shadow(color: .black.opacity(0.55), radius: 0, x: 0, y: 7)

            Text("RUMBLE")
                .font(.system(size: 40, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 0, x: 0, y: 2)
                .padding(.horizontal, 40).padding(.vertical, 4)
                .background(
                    Parallelogram(skew: 18)
                        .fill(LinearGradient(colors: [Color(hex: 0xFF5C5F), UI.redDeep], startPoint: .top, endPoint: .bottom))
                        .overlay(Parallelogram(skew: 18).stroke(Color.white.opacity(0.5), lineWidth: 2))
                )
                .rotationEffect(.degrees(-3))
                .shadow(color: .black.opacity(0.5), radius: 0, x: 0, y: 5)
        }
        .scaleEffect(scale)
    }
}

// MARK: - Backdrop

/// Stylized mall concourse drawn once: night-blue back wall with parody storefronts, polished tile floor in
/// perspective, hazard tape top and bottom. No glows.
struct MallBackdrop: View {
    private static let signs: [(String, UInt32)] = [
        ("GAMESTONK", 0xE5383B), ("FOOT LOCKDOWN", 0x2F80ED), ("SHOES", 0xFFC53D), ("LUKEWARM TOPIC", 0x9B5DE5),
        ("PEAR STORE", 0x3DDC84), ("CANDY", 0xFF4FA3), ("MAYBE'S", 0xF2994A), ("PHONES", 0x3DD8FF),
        ("GAMESTONK", 0xE5383B), ("FOOT LOCKDOWN", 0x2F80ED), ("PEAR STORE", 0x3DDC84), ("SHOES", 0xFFC53D)
    ]
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let horizon = h * 0.55
            // wall
            ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: horizon)),
                     with: .linearGradient(Gradient(colors: [Color(hex: 0x0A1224), Color(hex: 0x1B2D58)]),
                                           startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: horizon)))
            // ceiling light strips
            for i in 0..<7 {
                let x = w * (0.06 + 0.15 * CGFloat(i))
                ctx.fill(Path(roundedRect: CGRect(x: x, y: h * 0.07, width: w * 0.08, height: 7), cornerRadius: 3), with: .color(Color.white.opacity(0.16)))
            }
            // storefronts
            let sw = w / 6
            for (i, s) in MallBackdrop.signs.prefix(7).enumerated() {
                let x = CGFloat(i) * sw - sw * 0.25
                let top = h * 0.26
                let bodyRect = CGRect(x: x + 6, y: top, width: sw - 12, height: horizon - top)
                ctx.fill(Path(bodyRect), with: .color(Color(hex: 0x0F1B38)))
                ctx.stroke(Path(bodyRect), with: .color(Color.white.opacity(0.08)), lineWidth: 2)
                let signRect = CGRect(x: x + 6, y: top, width: sw - 12, height: h * 0.07)
                ctx.fill(Path(signRect), with: .color(Color(hex: s.1, alpha: 0.85)))
                ctx.draw(Text(s.0).font(.system(size: max(9, h * 0.026), weight: .black, design: .rounded)).foregroundColor(.white),
                         at: CGPoint(x: signRect.midX, y: signRect.midY))
                // window glass
                let glass = CGRect(x: x + 14, y: top + h * 0.1, width: sw - 28, height: horizon - top - h * 0.12)
                ctx.fill(Path(glass), with: .linearGradient(Gradient(colors: [Color(hex: 0x3A5A9A, alpha: 0.5), Color(hex: 0x15264A, alpha: 0.5)]),
                                                            startPoint: CGPoint(x: glass.minX, y: glass.minY), endPoint: CGPoint(x: glass.minX, y: glass.maxY)))
            }
            // floor
            let floorRect = CGRect(x: 0, y: horizon, width: w, height: h - horizon)
            ctx.fill(Path(floorRect), with: .linearGradient(Gradient(colors: [Color(hex: 0x2A3A66), Color(hex: 0x0C1530)]),
                                                            startPoint: CGPoint(x: 0, y: horizon), endPoint: CGPoint(x: 0, y: h)))
            let vp = CGPoint(x: w * 0.5, y: horizon - h * 0.25)
            var lines = Path()
            for i in -14...14 {
                let bx = w * 0.5 + CGFloat(i) * w * 0.11
                let top = CGPoint(x: vp.x + (bx - vp.x) * ((horizon - vp.y) / (h - vp.y)), y: horizon)
                lines.move(to: top); lines.addLine(to: CGPoint(x: bx, y: h))
            }
            var k: CGFloat = 0
            while k < 9 {
                let t = pow(CGFloat(k) / 9, 2.0)
                let y = horizon + (h - horizon) * t
                lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: w, y: y))
                k += 1
            }
            ctx.stroke(lines, with: .color(Color.white.opacity(0.07)), lineWidth: 1.5)
            // floor sheen band
            ctx.fill(Path(CGRect(x: 0, y: horizon, width: w, height: 3)), with: .color(Color.white.opacity(0.18)))
            // hazard tape
            for (y, tilt) in [(CGFloat(0), CGFloat(1)), (h - 16, CGFloat(-1))] {
                var x: CGFloat = -40
                ctx.fill(Path(CGRect(x: 0, y: y, width: w, height: 16)), with: .color(Color(hex: 0x14161C)))
                while x < w + 40 {
                    var p = Path()
                    p.move(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x + 14, y: y))
                    p.addLine(to: CGPoint(x: x + 14 + 16 * tilt, y: y + 16)); p.addLine(to: CGPoint(x: x + 16 * tilt, y: y + 16))
                    p.closeSubpath()
                    ctx.fill(p, with: .color(UI.gold))
                    x += 32
                }
            }
        }
        .ignoresSafeArea()
    }
}
