import SwiftUI

// Action bar (bottom right): ONE primary context button (or the first fan move when there is none) with the move
// fan around it (only near a target / in a grapple; the NEXT combo move glows), a small WEAPON toggle, FIRE (+ RELOAD)
// only with a weapon drawn, a big pulsing WIGGLE when held / underneath, and the patrol-car driving pad (pedals,
// steering slider, SIREN, HORN, CAM). Tap buttons send session.press(option). Hold buttons (BLOCK, GAS, BRAKE,
// HANDBRAKE, HORN) send session.hold(option, down) on touch down / up AND when they disappear: no stuck holds.

enum ActionLayout {
    /// Centers, in points from the bottom-right corner of the safe area.
    static let anchor = CGPoint(x: 104, y: 106)
    static let anchorR: CGFloat = 52
    static let fanR: CGFloat = 38
    static let fan: [CGPoint] = [CGPoint(x: 224, y: 62), CGPoint(x: 223, y: 154), CGPoint(x: 160, y: 221), CGPoint(x: 69, y: 229)]
    static let weapon = CGPoint(x: 62, y: 26)
    static let fire = CGPoint(x: 330, y: 150)
    static let reload = CGPoint(x: 330, y: 66)
    static let mini = CGPoint(x: 28, y: 176)
}

extension View {
    /// Places a view whose CENTER is `p` points from the bottom-right corner (inside a bottomTrailing ZStack).
    func at(_ p: CGPoint, _ halfW: CGFloat, _ halfH: CGFloat? = nil) -> some View {
        padding(.trailing, max(0, p.x - halfW)).padding(.bottom, max(0, p.y - (halfH ?? halfW)))
    }
}

enum OptionStyle {
    static func darken(_ c: UInt32, _ k: Double) -> UInt32 {
        let r = UInt32(Double((c >> 16) & 0xFF) * k), g = UInt32(Double((c >> 8) & 0xFF) * k), b = UInt32(Double(c & 0xFF) * k)
        return (r << 16) | (g << 8) | b
    }
    static let red = (Color(hex: 0xFF6A4D), Color(hex: 0xB32814))
    static let green = (Color(hex: 0x5BE08E), Color(hex: 0x1E8F4E))
    static let steel = (Color(hex: 0x8FA2C8), Color(hex: 0x3A4A72))
    static let purple = (Color(hex: 0xB67CF2), Color(hex: 0x5B2A9E))
    static let gold = (Color(hex: 0xFFE08A), UI.goldDeep)
    static let blue = (Color(hex: 0x56B4FF), Color(hex: 0x1A4DA8))
    static let orange = (Color(hex: 0xFFB347), Color(hex: 0xD2620A))

    static func colors(_ o: ActionOption, primary: Bool) -> (Color, Color) {
        if o.color != 0 { return (Color(hex: o.color), Color(hex: darken(o.color, 0.55))) }
        switch o.kind {
        case .move:
            switch o.move {
            case .jab, .cross, .hook, .uppercut, .body, .knee, .groundPound, .slap: return red
            case .block: return steel
            case .clinch, .takedown, .mount, .takeBack, .armbar, .choke, .sprawl: return green
            case .tackle: return purple
            case .cuff: return gold
            default: return steel
            }
        case .context: return gold
        case .fire: return blue
        case .wiggle: return orange
        case .reload: return steel
        default: return primary ? gold : steel
        }
    }
}

/// Round chunky button face (the press itself is handled by the caller).
struct ButtonFace: View {
    let label: String
    let icon: String
    let r: CGFloat
    let top: Color
    let bottom: Color
    var pressed = false
    var cooldown: Float = 0

    var body: some View {
        ZStack {
            Circle().fill(bottom.opacity(0.9)).offset(y: pressed ? 1 : 4)
            Circle()
                .fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 2.5))
                .offset(y: pressed ? 3 : 0)
            VStack(spacing: 0) {
                Image(systemName: icon).font(.system(size: r * 0.48, weight: .black))
                Text(label).font(UI.font(r * 0.32, .black)).lineLimit(1).minimumScaleFactor(0.45)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 0, x: 0, y: 1.5)
            .padding(.horizontal, r * 0.16)
            .offset(y: pressed ? 3 : 0)
            if cooldown > 0.01 {
                Circle().fill(Color.black.opacity(0.45))
                Circle().trim(from: 0, to: CGFloat(1 - cooldown)).stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(3)
            }
        }
        .frame(width: r * 2, height: r * 2)
        .scaleEffect(pressed ? 0.92 : 1)
        .animation(.easeOut(duration: 0.07), value: pressed)
    }
}

/// Touch handling for an option: tap = press on touch down; hold = hold(down) / hold(up). A hold is also released
/// when the gesture is cancelled (GestureState resets: incoming call, system gesture) and when the button disappears.
struct OptionTouch: ViewModifier {
    @EnvironmentObject var session: GameSession
    let opt: ActionOption
    @Binding var down: Bool
    var haptic = true
    @GestureState private var touching = false

    private func release() {
        if down { down = false; if opt.hold { session.hold(opt, false) } }
    }

    func body(content: Content) -> some View {
        content
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touching) { _, st, _ in st = true }
                    .onChanged { _ in
                        if !down {
                            down = true
                            if haptic { UI.tapHaptic.impactOccurred() }
                            if opt.hold { session.hold(opt, true) } else { session.press(opt) }
                        }
                    }
                    .onEnded { _ in release() }
            )
            .onChange(of: touching) { _, t in if !t { release() } }
            .onDisappear { release() }
    }
}

struct OptionButton: View {
    let opt: ActionOption
    let r: CGFloat
    var primary = false
    var flashing = false
    @State private var down = false

    var body: some View {
        let c = OptionStyle.colors(opt, primary: primary)
        ButtonFace(label: opt.label, icon: opt.icon, r: r, top: c.0, bottom: c.1, pressed: down || flashing, cooldown: opt.cooldown)
            .background { if opt.next { NextGlow(r: r) } }
            .overlay(alignment: .top) { if opt.next { NextTag().offset(y: -13) } }
            .overlay { if primary && opt.kind == .context { PrimaryPulse(r: r) } }
            .contentShape(Circle())
            .modifier(OptionTouch(opt: opt, down: $down))
    }
}

/// The NEXT combo move: a gold ring that breathes.
struct NextGlow: View {
    let r: CGFloat
    @State private var on = false
    var body: some View {
        Circle()
            .fill(UI.gold.opacity(on ? 0.45 : 0.2))
            .overlay(Circle().strokeBorder(UI.gold, lineWidth: 4))
            .frame(width: r * 2 + 14, height: r * 2 + 14)
            .shadow(color: UI.gold.opacity(0.9), radius: on ? 12 : 5)
            .scaleEffect(on ? 1.07 : 0.97)
            .onAppear { withAnimation(.easeInOut(duration: 0.28).repeatForever(autoreverses: true)) { on = true } }
            .allowsHitTesting(false)
    }
}

struct NextTag: View {
    var body: some View {
        Text("NEXT").font(UI.font(11, .black)).foregroundStyle(Color(hex: 0x1A1205))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(UI.gold))
            .overlay(Capsule().strokeBorder(.white.opacity(0.7), lineWidth: 1))
            .allowsHitTesting(false)
    }
}

struct PrimaryPulse: View {
    let r: CGFloat
    @State private var on = false
    var body: some View {
        Circle().strokeBorder(UI.gold, lineWidth: 3)
            .frame(width: r * 2, height: r * 2)
            .scaleEffect(on ? 1.22 : 1.0).opacity(on ? 0 : 0.9)
            .onAppear { withAnimation(.easeOut(duration: 0.9).repeatForever(autoreverses: false)) { on = true } }
            .allowsHitTesting(false)
    }
}

/// Small WEAPON pill: HANDS / TASER / PISTOL + dots for what this role can carry.
struct WeaponToggle: View {
    let opt: ActionOption
    let weapon: WeaponKind
    let role: GuardRole
    @State private var down = false

    static func icon(_ w: WeaponKind) -> String {
        switch w {
        case .hands: return "hand.raised.fill"
        case .taser: return "bolt.fill"
        case .pistol: return "scope"
        }
    }
    static func name(_ w: WeaponKind) -> String {
        switch w {
        case .hands: return "HANDS"
        case .taser: return "TASER"
        case .pistol: return "PISTOL"
        }
    }

    var body: some View {
        let list = RolePerks.weapons(role)
        HStack(spacing: 6) {
            Image(systemName: WeaponToggle.icon(weapon)).font(.system(size: 15, weight: .black))
                .foregroundStyle(weapon == .hands ? .white : UI.gold)
            VStack(alignment: .leading, spacing: 2) {
                Text(WeaponToggle.name(weapon)).font(UI.font(13, .black)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.6)          // "HANDS" / "PISTOL" wrapped to two lines
                HStack(spacing: 3) {
                    ForEach(list, id: \.self) { w in
                        Capsule().fill(w == weapon ? UI.gold : Color.white.opacity(0.3)).frame(width: w == weapon ? 12 : 6, height: 4)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 96, height: 40)
        .background(Capsule().fill(LinearGradient(colors: [Color(hex: 0x24396B), UI.navyDeep], startPoint: .top, endPoint: .bottom)))
        .overlay(Capsule().strokeBorder(UI.gold.opacity(0.85), lineWidth: 2))
        .scaleEffect(down ? 0.92 : 1)
        .animation(.easeOut(duration: 0.07), value: down)
        .contentShape(Capsule())
        .modifier(OptionTouch(opt: opt, down: $down))
    }
}

struct FireButton: View {
    let opt: ActionOption
    let weapon: WeaponKind
    let gear: GuardGear
    var flash: Float = 0
    @State private var down = false

    var body: some View {
        let taser = weapon == .taser
        let count = opt.count >= 0 ? opt.count : Int(taser ? gear.cartridges : gear.rounds)
        let maxC = opt.countMax > 0 ? opt.countMax : (taser ? Tune.taserCartridges : Tune.pistolRounds)
        let reloading = gear.reload > 0.001
        let c = taser ? (Color(hex: 0x56B4FF), Color(hex: 0x1A4DA8)) : (Color(hex: 0xFF6A6A), Color(hex: 0x8E1B1B))
        ZStack {
            ButtonFace(label: count == 0 && !reloading ? "EMPTY" : "FIRE", icon: taser ? "bolt.fill" : "scope", r: 46,
                       top: c.0, bottom: c.1, pressed: down || flash > 0.5)
                .opacity(count == 0 && !reloading ? 0.75 : 1)
            if reloading {
                Circle().fill(Color.black.opacity(0.45)).frame(width: 92, height: 92)
                Circle().trim(from: 0, to: CGFloat(gear.reload)).stroke(UI.gold, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 84, height: 84)
                Text("RELOAD").font(UI.font(13, .black)).foregroundStyle(UI.gold)
            }
            // ammo: taser cartridges as pips, pistol as a number
            Group {
                if maxC <= 4 {
                    HStack(spacing: 4) {
                        ForEach(0..<maxC, id: \.self) { i in
                            Capsule().fill(i < count ? Color.white : Color.black.opacity(0.5)).frame(width: 14, height: 7)
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.8), lineWidth: 1))
                        }
                    }
                } else {
                    Text("\(count)/\(maxC)").font(UI.font(13, .black)).foregroundStyle(count == 0 ? Color(hex: 0xFF8A8A) : .white).monospacedDigit()
                        .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(Color.black.opacity(0.6)))
                }
            }
            .offset(y: -58)
        }
        .frame(width: 92, height: 92)
        .contentShape(Circle())
        .modifier(OptionTouch(opt: opt, down: $down))
    }
}

struct MiniButton: View {
    let label: String
    let icon: String
    var active = false
    var pulse = false
    let action: () -> Void
    @State private var on = false

    var body: some View {
        VStack(spacing: 1) {
            Image(systemName: icon).font(.system(size: 15, weight: .black))
            Text(label).font(UI.font(9, .black)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(active ? Color(hex: 0x1A1205) : .white)
        .frame(width: 48, height: 48)
        .background(Circle().fill(active ? AnyShapeStyle(UI.gold) : AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x4A5C86), Color(hex: 0x1F2C4E)], startPoint: .top, endPoint: .bottom))))
        .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1.5))
        .scaleEffect(pulse && on ? 1.1 : 1)
        .onAppear { if pulse { withAnimation(.easeInOut(duration: 0.4).repeatForever(autoreverses: true)) { on = true } } }
        .contentShape(Circle())
        .modifier(TouchDownModifier { UI.tapHaptic.impactOccurred(); action() })
    }
}

struct WiggleButton: View {
    let opt: ActionOption
    @State private var pulse = false
    @State private var down = false
    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "arrow.left.and.right").font(.system(size: 36, weight: .black))
            Text(opt.label.isEmpty ? "WIGGLE" : opt.label).font(UI.font(22, .black))
            Text("MASH IT").font(UI.font(11, .black)).opacity(0.85)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.45), radius: 0, x: 0, y: 1.5)
        .frame(width: 140, height: 140)
        .background(Circle().fill(LinearGradient(colors: [Color(hex: 0xFFB347), Color(hex: 0xD2620A)], startPoint: .top, endPoint: .bottom)))
        .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 3))
        .scaleEffect((pulse ? 1.07 : 0.95) * (down ? 0.92 : 1))
        .contentShape(Circle())
        .modifier(OptionTouch(opt: opt, down: $down))
        .onAppear { withAnimation(.easeInOut(duration: 0.28).repeatForever(autoreverses: true)) { pulse = true } }
    }
}

// MARK: - The bar

struct ActionBar: View {
    @EnvironmentObject var session: GameSession
    let h: HUDState

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear
            if let w = h.wiggleOpt {
                WiggleButton(opt: w).at(ActionLayout.anchor, 70)
                    .transition(.scale.combined(with: .opacity))
            } else if h.seat == 0 && !h.drive.isEmpty {
                DrivePad(h: h)
            } else if h.downText == nil || h.primary != nil {
                standard
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.72), value: layoutKey)
    }

    private var layoutKey: String {
        (h.primary?.key ?? "-") + "|" + h.fan.map { $0.key }.joined(separator: ",") + "|\(h.weapon.rawValue)|\(h.wiggleOpt != nil)|\(h.seat)"
    }

    private func flashing(_ o: ActionOption) -> Bool {
        guard h.flashT < 0.2, h.flashMove != .none else { return false }
        if o.kind == .move && o.move == h.flashMove { return true }
        return h.flashMove == .cuff && o.kind == .context && o.ctx == .cuff
    }

    @ViewBuilder private var standard: some View {
        let anchor = h.primary ?? h.fan.first
        let ring = h.primary != nil ? h.fan : Array(h.fan.dropFirst())
        if let a = anchor {
            OptionButton(opt: a, r: ActionLayout.anchorR, primary: h.primary != nil, flashing: flashing(a))
                .id("A" + a.key)
                .at(ActionLayout.anchor, ActionLayout.anchorR)
                .transition(.scale.combined(with: .opacity))
        }
        ForEach(Array(ring.prefix(ActionLayout.fan.count).enumerated()), id: \.element.key) { i, o in
            OptionButton(opt: o, r: ActionLayout.fanR, flashing: flashing(o))
                .at(ActionLayout.fan[i], ActionLayout.fanR)
                .transition(.scale(scale: 0.3, anchor: .bottomTrailing).combined(with: .opacity))
        }
        if let w = h.weaponOpt {
            WeaponToggle(opt: w, weapon: h.weapon, role: h.role).at(ActionLayout.weapon, 48, 20)
        }
        if let f = h.fireOpt {
            FireButton(opt: f, weapon: h.weapon, gear: h.gear, flash: h.fireFlash).at(ActionLayout.fire, 46)
                .transition(.scale.combined(with: .opacity))
        }
        if let r = h.reloadOpt, h.fireOpt != nil {
            let empty = (h.fireOpt?.count ?? 1) == 0
            MiniButton(label: "RELOAD", icon: "arrow.clockwise", active: empty, pulse: empty) { session.press(r) }
                .at(ActionLayout.reload, 24)
        }
        if h.seat >= 0 && (h.vehKind == .patrolCar || !h.drive.isEmpty) {
            MiniButton(label: "CAM", icon: h.chaseCam ? "person.fill" : "video.fill", active: h.chaseCam) { session.toggleChaseCam() }
                .at(ActionLayout.mini, 24)
        } else if h.riding && h.seat == 0 {
            MiniButton(label: "HORN", icon: "speaker.wave.2.fill") { session.press(.horn) }   // scooter / cart horn
                .at(ActionLayout.mini, 24)
        }
    }
}

// MARK: - Driving

/// Driver of the patrol car: steering slider (left), GAS / BRAKE / E-BRAKE pedals (hold), HORN (hold), SIREN, CAM, EXIT.
struct DrivePad: View {
    @EnvironmentObject var session: GameSession
    let h: HUDState

    var body: some View {
        let gas = h.drive.first { $0.holdKey.contains(.gas) }
        let brake = h.drive.first { $0.holdKey.contains(.brake) }
        let hand = h.drive.first { $0.holdKey.contains(.handbrake) }
        let horn = h.drive.first { $0.kind == .horn || $0.holdKey.contains(.horn) }
        let siren = h.drive.first { $0.kind == .siren }
        let known = Set([gas, brake, hand, horn, siren].compactMap { $0?.key })
        let rest = h.drive.filter { !known.contains($0.key) }
        ZStack(alignment: .bottomTrailing) {
            Color.clear
            if let o = gas { Pedal(opt: o, label: "GAS", icon: "arrowtriangle.up.fill", w: 88, h: 150, colors: OptionStyle.green).at(CGPoint(x: 64, y: 112), 44, 75) }
            if let o = brake { Pedal(opt: o, label: "BRAKE", icon: "arrowtriangle.down.fill", w: 88, h: 98, colors: (Color(hex: 0xFF6A6A), Color(hex: 0x8E1B1B))).at(CGPoint(x: 168, y: 86), 44, 49) }
            if let o = hand { Pedal(opt: o, label: "E-BRAKE", icon: "exclamationmark.circle.fill", w: 88, h: 56, colors: OptionStyle.orange).at(CGPoint(x: 168, y: 178), 44, 28) }
            if let o = horn { HoldCircle(opt: o, label: "HORN", icon: "speaker.wave.3.fill", r: 28).at(CGPoint(x: 64, y: 226), 28) }
            if let o = siren { SirenButton(opt: o, on: h.siren).at(CGPoint(x: 262, y: 178), 30) }
            if let p = h.primary {
                OptionButton(opt: p, r: 42, primary: true).at(CGPoint(x: 276, y: 82), 42)
            }
            MiniButton(label: "CAM", icon: h.chaseCam ? "person.fill" : "video.fill", active: h.chaseCam) { session.toggleChaseCam() }
                .at(CGPoint(x: 350, y: 178), 24)
            ForEach(Array(rest.prefix(2).enumerated()), id: \.element.key) { i, o in
                HoldCircle(opt: o, label: o.label, icon: o.icon, r: 26).at(CGPoint(x: 360, y: 82 + CGFloat(i) * 0), 26)
                    .offset(x: CGFloat(-i) * 60)
            }
        }
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(Int((h.vehSpeed * 2.237).rounded()))").font(UI.font(34, .black)).foregroundStyle(.white).monospacedDigit()
                    Text("MPH").font(UI.font(13, .black)).foregroundStyle(UI.gold)
                }
                .shadow(color: .black.opacity(0.8), radius: 0, x: 0, y: 2)
                SteerSlider { session.setSteer($0) }
                    .frame(width: 290, height: 76)
            }
            .padding(.leading, 18).padding(.bottom, 12)
        }
    }
}

struct Pedal: View {
    let opt: ActionOption
    let label: String
    let icon: String
    let w: CGFloat
    let h: CGFloat
    let colors: (Color, Color)
    @State private var down = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(colors.1.opacity(0.9)).offset(y: down ? 1 : 5)
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [colors.0, colors.1], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.5), lineWidth: 2.5))
                .overlay(
                    VStack(spacing: 5) {
                        ForEach(0..<max(1, Int(h / 30)), id: \.self) { _ in Capsule().fill(Color.black.opacity(0.18)).frame(width: w * 0.55, height: 4) }
                    }
                )
                .offset(y: down ? 4 : 0)
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 18, weight: .black))
                Text(opt.label.isEmpty ? label : opt.label).font(UI.font(15, .black)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 0, x: 0, y: 1.5)
            .offset(y: down ? 4 : 0)
        }
        .frame(width: w, height: h)
        .scaleEffect(down ? 0.96 : 1)
        .animation(.easeOut(duration: 0.06), value: down)
        .contentShape(Rectangle())
        .modifier(OptionTouch(opt: opt, down: $down))
    }
}

struct HoldCircle: View {
    let opt: ActionOption
    let label: String
    let icon: String
    let r: CGFloat
    @State private var down = false
    var body: some View {
        ButtonFace(label: label, icon: icon, r: r, top: OptionStyle.steel.0, bottom: OptionStyle.steel.1, pressed: down)
            .contentShape(Circle())
            .modifier(OptionTouch(opt: opt, down: $down))
    }
}

struct SirenButton: View {
    let opt: ActionOption
    let on: Bool
    @State private var down = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: on ? 0.25 : 3600)) { tl in
            let phase = on && Int(tl.date.timeIntervalSinceReferenceDate * 4) % 2 == 0
            ButtonFace(label: on ? "SIREN ON" : "SIREN", icon: "light.beacon.max.fill", r: 30,
                       top: on ? (phase ? Color(hex: 0xFF5C5F) : Color(hex: 0x56B4FF)) : OptionStyle.steel.0,
                       bottom: on ? (phase ? Color(hex: 0x9E1B1E) : Color(hex: 0x1A4DA8)) : OptionStyle.steel.1, pressed: down)
        }
        .contentShape(Circle())
        .modifier(OptionTouch(opt: opt, down: $down))
    }
}

/// Self-centering steering slider: -1...1 while touched (session.setSteer), nil on release (left stick steers).
struct SteerSlider: View {
    let onSteer: (Float?) -> Void
    @State private var x: CGFloat = 0
    @State private var active = false
    @GestureState private var touching = false

    private func letGo() {
        guard active else { return }
        active = false
        withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { x = 0 }
        onSteer(nil)
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let knob: CGFloat = 64
            let travel = max(1, w / 2 - knob / 2 - 6)
            ZStack {
                Capsule().fill(Color.black.opacity(0.45))
                    .overlay(Capsule().strokeBorder(active ? UI.gold : Color.white.opacity(0.3), lineWidth: 2))
                HStack {
                    Image(systemName: "chevron.left.2").padding(.leading, 18)
                    Spacer()
                    Image(systemName: "chevron.right.2").padding(.trailing, 18)
                }
                .font(.system(size: 18, weight: .black)).foregroundStyle(.white.opacity(0.4))
                Circle()
                    .fill(LinearGradient(colors: [Color(hex: 0x4A5C86), Color(hex: 0x1F2C4E)], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().strokeBorder(active ? UI.gold : Color.white.opacity(0.6), lineWidth: 2.5))
                    .overlay(Image(systemName: "steeringwheel").font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
                        .rotationEffect(.degrees(Double(x) * 90)))
                    .frame(width: knob, height: knob)
                    .offset(x: x * travel)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touching) { _, st, _ in st = true }
                    .onChanged { v in
                        let nx = max(-1, min(1, (v.location.x - w / 2) / travel))
                        x = nx
                        if !active { active = true; UI.tapHaptic.impactOccurred() }
                        onSteer(Float(nx))
                    }
                    .onEnded { _ in letGo() }
            )
        }
        .onChange(of: touching) { _, t in if !t { letGo() } }
        .onDisappear { if active { active = false; onSteer(nil) } }
    }
}
