import SwiftUI

// The in-game screen: 3D view, touch pad, HUD, action bar, pause menu.
// Layout (big text, few words, almost empty while patrolling): top-left clock + role, top-center compass +
// objective, top-right the radio stack, bottom-left the floating joystick, bottom-right ONE context button + the move
// fan (only near a target, NEXT glowing) + a small WEAPON toggle; FIRE only with a weapon drawn. Action bar:
// UIActionBar.swift, radio: UIRadioStack.swift, interview: UIInterview.swift, fear/backup: UIOverlays.swift.

/// Releases every held key (BLOCK, pedals, horn) and the steering slider: no stuck holds when the layout changes.
enum HUDHold {
    static let all: HoldKeys = [.block, .gas, .brake, .handbrake, .horn]
    static func releaseAll(_ s: GameSession) {
        s.hold(all, false)
        s.setSteer(nil)
    }
}

struct GameScreen: View {
    @EnvironmentObject var session: GameSession
    @Binding var showSettings: Bool

    var body: some View {
        ZStack {
            GameSceneView(session: session).ignoresSafeArea()
            TouchPad(input: session.input, sensitivity: 1, invertY: false,   // GameSession applies settings.lookSensitivity + invertY
                     hideIdle: HUDSamples.name == "drive" || (session.hud.seat == 0 && !session.hud.drive.isEmpty))
                .ignoresSafeArea()
            GameHUDView()
            if session.paused {
                PauseMenu(showSettings: $showSettings)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: session.paused)
        .onChange(of: session.paused) { _, p in if p { HUDHold.releaseAll(session) } }
    }
}

struct PauseMenu: View {
    @EnvironmentObject var session: GameSession
    @Binding var showSettings: Bool
    var body: some View {
        let h = session.hud
        ZStack {
            Color.black.opacity(0.62).ignoresSafeArea()
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 12) {
                    Text("PAUSED").font(UI.font(34, .black)).foregroundStyle(UI.gold)
                    Text("The mall can wait. The raccoon cannot.").font(UI.font(13, .semibold)).foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                    ChunkyButton(title: "RESUME", icon: "play.fill", style: .gold) { session.resume() }
                    ChunkyButton(title: "SETTINGS", icon: "gearshape.fill", style: .blue) { showSettings = true }
                    ChunkyButton(title: session.isHost ? "QUIT TO TITLE" : "LEAVE SHIFT", icon: "rectangle.portrait.and.arrow.right", style: .red) {
                        session.paused = false
                        session.leave()
                    }
                }
                .frame(width: 250)
                .padding(18)
                .menuPanel()

                VStack(alignment: .leading, spacing: 7) {
                    Text("HOW IT WORKS").font(UI.font(15, .black)).foregroundStyle(UI.gold)
                    ControlRow(icon: "hand.draw.fill", title: "LEFT THUMB", sub: "walk · edge = sprint")
                    ControlRow(icon: "eye.fill", title: "RIGHT THUMB", sub: "look")
                    ControlRow(icon: "figure.boxing", title: "NEAR SOMEONE", sub: "your moves pop up")
                    ControlRow(icon: "sparkles", title: "GLOWING", sub: "the next combo move")
                    ControlRow(icon: "bolt.fill", title: "WEAPON", sub: h.role == .newbie ? "hands · taser" : "hands · taser · pistol")
                    ControlRow(icon: "arrow.left.and.right", title: "GRABBED", sub: "mash WIGGLE")
                    ControlRow(icon: UIRoles.icon(h.role), title: h.role.title, sub: PauseMenu.roleHelp(h.role))
                    if !h.team.isEmpty {
                        Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1).padding(.vertical, 2)
                        TeamList(rows: h.team, wide: true)
                    }
                }
                .frame(width: 270, alignment: .leading)
                .padding(16)
                .menuPanel()
            }
        }
    }
}

extension PauseMenu {
    /// One line on what my role does (pause "HOW IT WORKS").
    static func roleHelp(_ r: GuardRole) -> String {
        switch r {
        case .supervisor: return "tap a call · ASSIGN · BACKUP"
        case .detective: return "INTERVIEW · find who swung"
        case .newbie: return "follow the hints · don't drop it"
        }
    }
}

struct ControlRow: View {
    let icon: String
    let title: String
    let sub: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15, weight: .black)).foregroundStyle(UI.gold).frame(width: 24)
            Text(title).font(UI.font(14, .black)).foregroundStyle(.white)
            Text(sub).font(UI.font(12, .semibold)).foregroundStyle(.white.opacity(0.65)).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

// MARK: - HUD

struct GameHUDView: View {
    @EnvironmentObject var session: GameSession

    var body: some View {
        if let name = HUDSamples.name {
            if name == "tour" {
                TimelineView(.periodic(from: HUDSamples.start, by: 0.5)) { tl in
                    let n = HUDSamples.tourName(at: tl.date)
                    HUDLayer(h: HUDSamples.hud(n), sample: n)
                }
            } else {
                HUDLayer(h: HUDSamples.hud(name), sample: name)
            }
        } else {
            HUDLayer(h: session.hud, sample: nil)
        }
    }
}

struct HUDLayer: View {
    @EnvironmentObject var session: GameSession
    @Environment(\.scenePhase) private var scenePhase
    let h: HUDState
    var sample: String? = nil

    var body: some View {
        ZStack {
            // passive overlays (never take touches)
            Group {
                FearOverlay(fear: h.fear)
                HitVignette(amount: h.hitFlash)
                ScareFlash(amount: h.scare)
                if h.tased { TasedOverlay() }
                EdgeArrow(obj: h.objective)
                BackupMarker(h: h)
                CenterStuff(h: h)
                TopBar(h: h)
                if session.settings.showTips, let tip = h.tip, h.interview == nil, !h.riding {     // (no walking tips in a seat)
                    VStack { Spacer(); TipChip(text: tip).padding(.bottom, 16).offset(x: -60) }
                }
                if let d = h.downText { DownBadge(text: d) }
                if let s = sample { SampleTag(name: s) }
            }
            .allowsHitTesting(false)

            // interactive bits
            VStack {
                HStack(alignment: .top) {
                    Button { UI.tap(); session.pause() } label: {
                        Image(systemName: "pause.fill").font(UI.font(16)).foregroundStyle(.white)
                            .frame(width: 44, height: 44).hudPanel(corner: 22, fill: 0.55)
                    }
                    Spacer()
                    if h.interview == nil {
                        RadioStack(h: h, forceExpanded: sample == "radio", forceChips: sample == "radio" ? (h.radio.dropFirst().first?.id ?? 0) : 0)
                    }
                }
                .padding(.horizontal, 10).padding(.top, 6)
                Spacer()
            }
            if let iv = h.interview { InterviewPanel(iv: iv, role: h.role) }
            ActionBar(h: h)
        }
        .onChange(of: h.modeKey) { _, _ in HUDHold.releaseAll(session) }
        .onChange(of: scenePhase) { _, p in if p != .active { HUDHold.releaseAll(session) } }
        .onDisappear { HUDHold.releaseAll(session) }
    }
}

/// Name of the HUD sample on screen (`-hudsample`).
struct SampleTag: View {
    let name: String
    var body: some View {
        VStack {
            Spacer()
            Text("SAMPLE · \(name.uppercased())").font(UI.font(10, .black)).foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 8).padding(.vertical, 3).hudPanel(corner: 8, fill: 0.5)
                .padding(.bottom, 2)
        }
    }
}

struct TopBar: View {
    let h: HUDState
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Color.clear.frame(width: 44, height: 44)   // room for the pause button
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(h.clockText).foregroundStyle(.white).monospacedDigit()
                    RoleBadge(role: h.role, size: 10)
                }
                .font(UI.font(16, .black))
                StarRow(rating: h.rating)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .hudPanel(corner: 12, fill: 0.5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 10).padding(.top, 6)
        .overlay(alignment: .top) {
            VStack(spacing: 4) {
                CompassStrip(yaw: h.yaw, obj: h.objective, backup: h.backup, label: h.interview == nil)
                if let t = h.task, (h.objective?.isTask ?? true) || t.progress > 0.01 { TaskChip(task: t) }
            }
            .padding(.top, 6)
        }
    }
}

struct StarRow: View {
    let rating: Float
    var size: CGFloat = 15
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { i in
                let f = CGFloat(max(0, min(1, rating / 20 - Float(i))))
                Image(systemName: "star.fill").font(.system(size: size, weight: .black))
                    .foregroundStyle(Color.white.opacity(0.18))
                    .overlay(
                        Image(systemName: "star.fill").font(.system(size: size, weight: .black))
                            .foregroundStyle(LinearGradient(colors: [Color(hex: 0xFFE28A), UI.goldDeep], startPoint: .top, endPoint: .bottom))
                            .mask(alignment: .leading) { Rectangle().frame(width: (size + 2) * f) }
                    )
            }
            Text("\(Int(rating))").font(UI.font(11, .heavy)).foregroundStyle(.white.opacity(0.7)).padding(.leading, 3)
        }
    }
}

struct TeamList: View {
    let rows: [TeamRow]
    var wide = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(rows, id: \.slot) { r in
                HStack(spacing: 6) {
                    Circle().fill(UI.slot(r.slot)).frame(width: 9, height: 9)
                    Text(r.name).lineLimit(1).font(UI.font(wide ? 14 : 11, r.me ? .black : .bold))
                        .foregroundStyle(r.me ? UI.slot(r.slot) : .white.opacity(0.85))
                    if wide { CharTag(character: r.character, role: r.role) }
                    if r.down { Image(systemName: "arrow.down.to.line").font(.system(size: 9, weight: .black)).foregroundStyle(.white.opacity(0.6)) }
                    Spacer(minLength: 6)
                    Text("\(r.points)").font(UI.font(wide ? 14 : 11, .heavy)).foregroundStyle(.white.opacity(0.9)).monospacedDigit()
                }
            }
        }
        .padding(.horizontal, wide ? 0 : 8).padding(.vertical, wide ? 0 : 5)
        .frame(width: wide ? nil : 142)
        .modifier(OptionalPanel(on: !wide))
    }
}

struct OptionalPanel: ViewModifier {
    let on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if on { content.hudPanel(corner: 10, fill: 0.38) } else { content }
    }
}

/// SUPERVISOR / DETECTIVE / NEWBIE chip.
struct RoleBadge: View {
    let role: GuardRole
    var size: CGFloat = 10
    var body: some View {
        Text(role.title)
            .font(UI.font(size, .black))
            .foregroundStyle(UIRoles.text(role))
            .padding(.horizontal, size * 0.6).padding(.vertical, size * 0.18)
            .background(Capsule().fill(UIRoles.color(role)))
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: - Compass + objective

struct CompassStrip: View {
    let yaw: Float
    let obj: ObjectiveInfo?
    var backup: BackupPing? = nil
    var label = true                // objective title row under the strip (hidden under the interview panel)
    private let w: CGFloat = 230
    private let span: Float = 1.2

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Canvas { ctx, size in
                    let cx = size.width / 2
                    let half = size.width / 2
                    let letters: [(String, Float)] = [("N", 0), ("NE", .pi / 4), ("E", .pi / 2), ("SE", .pi * 0.75), ("S", .pi),
                                                      ("SW", -.pi * 0.75), ("W", -.pi / 2), ("NW", -.pi / 4)]
                    var k = -12
                    while k < 12 {
                        let a = wrapAngle(Float(k) * .pi / 12 + yaw)
                        if abs(a) < span - 0.05 {
                            let x = cx + CGFloat(a / span) * half
                            let big = k % 3 == 0
                            ctx.fill(Path(CGRect(x: x - 0.75, y: size.height - (big ? 8 : 5), width: 1.5, height: big ? 8 : 5)),
                                     with: .color(Color.white.opacity(big ? 0.5 : 0.3)))
                        }
                        k += 1
                    }
                    for (t, ang) in letters {
                        let a = wrapAngle(ang + yaw)
                        if abs(a) < span - 0.12 {
                            let x = cx + CGFloat(a / span) * half
                            let isN = t == "N"
                            ctx.draw(Text(t).font(.system(size: t.count == 1 ? 12 : 9, weight: .black, design: .rounded))
                                .foregroundColor(isN ? Color(hex: 0xFF6B6B) : Color.white.opacity(0.85)), at: CGPoint(x: x, y: size.height * 0.4))
                        }
                    }
                }
                if let b = backup {
                    let r = max(-span, min(span, b.rel))
                    Image(systemName: "light.beacon.max.fill").font(.system(size: 11, weight: .black)).foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color(hex: 0xE5383B)))
                        .overlay(Circle().strokeBorder(Color(hex: 0x56B4FF), lineWidth: 2))
                        .opacity(abs(b.rel) > span ? 0.6 : 1)
                        .offset(x: CGFloat(-r / span) * (w / 2 - 12))
                }
                if let o = obj {
                    let r = max(-span, min(span, o.rel))
                    let x = CGFloat(-r / span) * (w / 2 - 12)
                    let off = abs(o.rel) > span
                    Image(systemName: o.icon).font(.system(size: 11, weight: .black)).foregroundStyle(.black)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color(hex: o.color)))
                        .overlay(Circle().strokeBorder(o.assigned ? UI.gold : .white, lineWidth: o.assigned ? 2.5 : 1.5))
                        .opacity(off ? 0.6 : 1)
                        .offset(x: x, y: 0)
                }
            }
            .frame(width: w, height: 28)
            .hudPanel(corner: 14, fill: 0.5)

            if let o = obj, label {
                VStack(spacing: 2) {
                    HStack(spacing: 5) {
                        if o.assigned {
                            Text("YOURS").font(UI.font(10, .black)).foregroundStyle(Color(hex: 0x1A1205))
                                .padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(UI.gold))
                        }
                        Text(o.title).foregroundStyle(Color(hex: o.color)).lineLimit(1)
                        Text("\(o.dist)m").foregroundStyle(.white).monospacedDigit()
                        if o.floor != 0 {
                            Image(systemName: o.floor > 0 ? "arrow.up" : "arrow.down").font(.system(size: 11, weight: .black)).foregroundStyle(UI.gold)
                        }
                    }
                    .font(UI.font(13, .black))
                    .shadow(color: .black.opacity(0.85), radius: 0, x: 0, y: 1)
                    if !o.hint.isEmpty {
                        Text(o.hint).font(UI.font(11, .black)).foregroundStyle(Color(hex: 0x1A1205))
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Capsule().fill(LinearGradient(colors: [UI.gold, UI.goldDeep], startPoint: .top, endPoint: .bottom)))
                    }
                }
            }
        }
    }
}

struct EdgeArrow: View {
    let obj: ObjectiveInfo?
    var body: some View {
        if let o = obj, abs(o.rel) > 1.25 {
            let left = o.rel > 0
            HStack {
                if !left { Spacer() }
                VStack(spacing: 2) {
                    Image(systemName: left ? "chevron.left.2" : "chevron.right.2").font(.system(size: 26, weight: .black))
                        .foregroundStyle(Color(hex: o.color))
                    Text("\(o.dist)m").font(UI.font(11, .black)).foregroundStyle(.white)
                }
                .padding(.horizontal, 8).padding(.vertical, 8)
                .hudPanel(corner: 12, fill: 0.5)
                if left { Spacer() }
            }
            .padding(.horizontal, 6)
            .offset(y: -10)
        }
    }
}

struct TaskChip: View {
    let task: TaskInfo
    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: "checklist").font(.system(size: 10, weight: .black)).foregroundStyle(UI.green)
                Text(task.text).font(UI.font(11, .bold)).foregroundStyle(.white).lineLimit(1)
            }
            if task.progress > 0.01 {
                Capsule().fill(Color.white.opacity(0.2)).frame(height: 4)
                    .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(UI.green).frame(width: g.size.width * CGFloat(task.progress)) } }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .frame(maxWidth: 230)
        .fixedSize(horizontal: false, vertical: true)
        .hudPanel(corner: 10, fill: 0.42)
    }
}

// MARK: - Center

struct CenterStuff: View {
    let h: HUDState
    var body: some View {
        ZStack {
            // crosshair (weapon reticle) + target label
            VStack(spacing: 5) {
                Reticle(weapon: h.weapon, aim: h.aim, flash: h.fireFlash)
                if let a = h.aim {
                    HStack(spacing: 5) {
                        Text(a.text).foregroundStyle(Color(hex: a.color))
                        if h.weapon != .hands && a.dist > 0 {
                            Text("\(Int(a.dist.rounded()))m").foregroundStyle(Reticle.rangeColor(h.weapon, a.dist))
                        }
                    }
                    .font(UI.font(13, .black))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .hudPanel(corner: 8, fill: 0.6)
                } else {
                    Color.clear.frame(height: 23)
                }
            }
            .offset(y: 12)

            // +points popups
            VStack(spacing: 3) {
                ForEach(h.popups.suffix(4).reversed()) { p in
                    PopupView(p: p)
                }
            }
            .offset(x: 0, y: -48)

            // banner: while the full dispatch card is up (top right, 256 wide + 10 margin) it centers in the space left of
            // the card and shrinks to fit (centered, "SOMETHING IS OUTSIDE" ran under the card's call text)
            if let b = h.banner {
                GeometryReader { g in
                    let card: CGFloat = (h.interview == nil && !RadioStack.isCompact(h)) ? RadioStack.width + 14 : 0
                    BannerView(b: b, maxWidth: max(200, g.size.width - card - 16))
                        .frame(width: g.size.width - card, height: g.size.height)
                        .offset(y: -84)
                }
            }
        }
    }
}

/// Center crosshair: a dot with bare hands, a two-probe sight for the taser (green in range, yellow far, red out),
/// a cross for the pistol.
struct Reticle: View {
    let weapon: WeaponKind
    let aim: AimInfo?
    var flash: Float = 0

    static func rangeColor(_ w: WeaponKind, _ d: Float) -> Color {
        if w == .taser {
            if d <= Tune.taserEffective { return Color(hex: 0x7DFF4F) }
            if d <= Tune.taserMaxRange { return Color(hex: 0xFFC53D) }
            return Color(hex: 0xFF5C5F)
        }
        return d <= Tune.pistolRange ? Color(hex: 0x7DFF4F) : Color(hex: 0xFF5C5F)
    }

    var body: some View {
        let col: Color = aim.map { Reticle.rangeColor(weapon, $0.dist) } ?? .white
        let k = CGFloat(1 + flash * 0.35)
        switch weapon {
        case .hands:
            Circle().fill(Color.white.opacity(0.95)).frame(width: 6, height: 6)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.7), lineWidth: 1.5))
        case .taser:
            ZStack {
                Circle().strokeBorder(col.opacity(0.9), lineWidth: 2).frame(width: 30, height: 30)
                Circle().fill(col).frame(width: 6, height: 6).offset(y: -8 * k)
                Circle().fill(col).frame(width: 6, height: 6).offset(y: 8 * k)
                Rectangle().fill(col.opacity(0.6)).frame(width: 1.5, height: 10)
            }
            .shadow(color: .black.opacity(0.7), radius: 0, x: 0, y: 1)
            .frame(width: 34, height: 34)
        case .pistol:
            ZStack {
                ForEach(0..<4, id: \.self) { i in
                    Capsule().fill(col).frame(width: 2.5, height: 9)
                        .offset(y: -11 * k)
                        .rotationEffect(.degrees(Double(i) * 90))
                }
                Circle().fill(Color(hex: 0xFF4040)).frame(width: 4, height: 4)
            }
            .shadow(color: .black.opacity(0.7), radius: 0, x: 0, y: 1)
            .frame(width: 34, height: 34)
        }
    }
}

struct PopupView: View {
    let p: PopupItem
    var body: some View {
        let fade = p.age > 1.7 ? max(0, 1 - Double(p.age - 1.7) / 0.7) : min(1, Double(p.age) / 0.12)
        let col: Color = p.style == 1 ? Color(hex: 0xFF6B6B) : (p.style == 2 ? UI.gold : (p.style == 3 ? Color(hex: 0xBFD3FF) : Color(hex: 0x7DFF9B)))
        Text(p.text)
            .font(UI.font(p.style == 2 ? 26 : 20, .black))
            .foregroundStyle(col)
            .shadow(color: .black.opacity(0.9), radius: 0, x: 0, y: 2)
            .opacity(fade)
            .offset(y: CGFloat(-p.age) * 10)
            .scaleEffect(p.age < 0.15 ? 1.25 - CGFloat(p.age) * 1.6 : 1)
    }
}

struct BannerView: View {
    let b: BannerItem
    var maxWidth: CGFloat = .infinity
    var body: some View {
        let a = Double(b.age)
        let op = min(1, a / 0.2) * min(1, max(0, (3.6 - a) / 0.5))
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                if !b.icon.isEmpty {
                    Image(systemName: b.icon).font(.system(size: 24, weight: .black))
                        .foregroundStyle(b.red ? Color(hex: 0xFF8A8A) : UI.gold)
                }
                Text(b.title)
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .foregroundStyle(b.red
                        ? LinearGradient(colors: [Color(hex: 0xFF8A8A), UI.red], startPoint: .top, endPoint: .bottom)
                        : LinearGradient(colors: [Color(hex: 0xFFE8A3), UI.gold, UI.goldDeep], startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.8), radius: 0, x: 0, y: 3)
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
            Text(b.sub).font(UI.font(14, .bold)).foregroundStyle(.white).shadow(color: .black, radius: 0, x: 0, y: 1)
                .lineLimit(2).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 22).padding(.vertical, 8)
        .fixedSize(horizontal: maxWidth == .infinity, vertical: true)
        .hudPanel(corner: 16, fill: 0.6)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(b.red ? UI.red.opacity(0.8) : UI.gold.opacity(0.5), lineWidth: 2))
        .frame(maxWidth: maxWidth)
        .opacity(op)
        .scaleEffect(1 + CGFloat(max(0, 0.3 - a)) * 0.8)
    }
}

struct TipChip: View {
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lightbulb.fill").foregroundStyle(UI.gold)
            Text(text).font(UI.font(14, .bold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .frame(maxWidth: 290)
        .hudPanel(corner: 12, fill: 0.6)
    }
}

struct DownBadge: View {
    let text: String
    @State private var pulse = false
    var body: some View {
        VStack {
            Spacer()
            Text(text + "…")
                .font(UI.font(24, .black)).foregroundStyle(.white)
                .padding(.horizontal, 22).padding(.vertical, 8)
                .background(Capsule().fill(LinearGradient(colors: [Color(hex: 0xFF5C5F).opacity(0.9), UI.redDeep.opacity(0.9)], startPoint: .top, endPoint: .bottom)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.5), lineWidth: 2))
                .scaleEffect(pulse ? 1.05 : 0.97)
                .padding(.bottom, 48)
        }
        .onAppear { withAnimation(.easeInOut(duration: 0.4).repeatForever(autoreverses: true)) { pulse = true } }
    }
}

struct HitVignette: View {
    let amount: Float
    var body: some View {
        if amount > 0.01 {
            RadialGradient(colors: [Color.red.opacity(0), Color.red.opacity(0.0), Color(hex: 0xD01010, alpha: 0.75)],
                           center: .center, startRadius: 90, endRadius: 520)
                .opacity(Double(amount))
                .ignoresSafeArea()
        }
    }
}

struct TasedOverlay: View {
    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let flick = sin(t * 61) + sin(t * 37 + 1.3) > 0.3
            Color(hex: flick ? 0x9FD4FF : 0x2F80ED).opacity(flick ? 0.38 : 0.14).ignoresSafeArea()
        }
    }
}

struct TouchDownModifier: ViewModifier {
    let action: () -> Void
    @State private var down = false
    func body(content: Content) -> some View {
        content.gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in if !down { down = true; action() } }
                .onEnded { _ in down = false }
        )
    }
}
