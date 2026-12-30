import SwiftUI

// Screen router + the menu screens (title, lobby, join, settings, credits, fired).
// Customize lives in CustomizeView.swift, the report card in ReportView.swift, the game HUD in GameHUD.swift.

struct RootView: View {
    @EnvironmentObject var session: GameSession
    @State private var showSettings = false
    @State private var didScreenArg = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let h = DevArgs.value("-harness") {
                HarnessView(name: h)
            } else {
                Group {
                    switch session.screen {
                    case .title: TitleView(showSettings: $showSettings)
                    case .customize: CustomizeView()
                    case .lobby: LobbyView()
                    case .join: JoinView()
                    case .game: GameScreen(showSettings: $showSettings)
                    case .report: ReportView()
                    case .fired: FiredView()
                    case .credits: CreditsView()
                    }
                }
                .transition(.opacity)
                if showSettings { SettingsView(close: { showSettings = false }) }
                if let msg = session.connectionMessage, session.screen != .join, session.screen != .lobby {
                    VStack {
                        Text(msg).font(UI.font(14, .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 8).hudPanel(corner: 12, fill: 0.7)
                            .padding(.top, 10)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .animation(.easeInOut(duration: 0.18), value: session.screen)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            AudioManager.shared.musicVolume = session.settings.musicVolume
            AudioManager.shared.sfxVolume = session.settings.sfxVolume
            applyScreenArg()
        }
        .onChange(of: session.screen) { _, s in
            switch s {
            case .game: AudioManager.shared.music(.shift)
            case .report: AudioManager.shared.music(.report)
            case .fired: AudioManager.shared.music(.fired)
            default: AudioManager.shared.music(.menu)
            }
        }
    }

    /// `-screen <name>` opens a screen directly (with sample data where the screen needs it).
    private func applyScreenArg() {
        guard !didScreenArg, let s = DevArgs.value("-screen") else { return }
        didScreenArg = true
        switch s {
        case "customize": session.screen = .customize
        case "lobby": session.lobby = SampleData.players; session.screen = .lobby
        case "lobbyhost":   // the host's lobby (picks, taken guards / roles, START)
            session.hostGame()
            var me = SampleData.players[0]; me.name = session.me.name
            session.lobby = [me] + SampleData.players.dropFirst()
            session.screen = .lobby
        case "select": session.screen = .customize
        case "join": session.hosts = ["ACE'S SHIFT", "SCOUT"]; session.screen = .join
        case "report": if session.report == nil { session.report = SampleData.report(fired: false) }; session.screen = .report
        case "fired": session.report = SampleData.report(fired: true); session.screen = .fired
        case "credits": session.screen = .credits
        case "settings": showSettings = true
        case "pause", "game":
            if session.screen != .game { session.startSolo() }
            if s == "pause" { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { session.pause() } }
        default: break
        }
    }
}

// MARK: - Title

struct TitleView: View {
    @EnvironmentObject var session: GameSession
    @Binding var showSettings: Bool

    var body: some View {
        ZStack {
            MallBackdrop()
            HStack(spacing: 20) {
                VStack(spacing: 12) {
                    Spacer(minLength: 16)
                    LogoBadge(scale: 1.05)
                    Text("Night shift. Huge mall. Tiny salary.")
                        .font(UI.font(15, .bold)).foregroundStyle(.white.opacity(0.9))
                        .shadow(color: .black, radius: 0, x: 0, y: 1)
                    Button { UI.tap(); session.screen = .customize } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "person.crop.square.fill").foregroundStyle(UI.gold)
                            Text("OFFICER \(session.me.name)").font(UI.font(14, .black)).foregroundStyle(.white)
                            CharTag(character: session.me.character, role: session.me.role)
                            Image(systemName: "pencil").font(.system(size: 11, weight: .black)).foregroundStyle(.white.opacity(0.6))
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .hudPanel(corner: 14, fill: 0.55)
                    }
                    Spacer(minLength: 16)
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: 11) {
                    Spacer(minLength: 10)
                    MapPickerButton(compact: true)
                    ChunkyButton(title: "PLAY SOLO", icon: "play.fill", style: ChunkyStyle(size: 26, height: 62)) {
                        session.startSolo()
                    }
                    HStack(spacing: 10) {
                        ChunkyButton(title: "HOST SHIFT", icon: "antenna.radiowaves.left.and.right",
                                     style: ChunkyStyle(top: Color(hex: 0x4C9BFF), bottom: UI.blueDeep, text: .white, size: 14, height: 48)) {
                            session.hostGame()
                            if session.screen == .title { session.screen = .lobby }
                        }
                        ChunkyButton(title: "JOIN SHIFT", icon: "person.2.fill",
                                     style: ChunkyStyle(top: Color(hex: 0x4C9BFF), bottom: UI.blueDeep, text: .white, size: 14, height: 48)) {
                            session.screen = .join
                            session.browseHosts()
                        }
                    }
                    HStack(spacing: 8) {
                        let small = ChunkyStyle(top: Color(hex: 0x4A5C86), bottom: Color(hex: 0x1F2C4E), text: .white, size: 11, corner: 12, height: 38)
                        ChunkyButton(title: "CUSTOMIZE", style: small) { session.screen = .customize }
                        ChunkyButton(title: "SETTINGS", style: small) { showSettings = true }
                        ChunkyButton(title: "CREDITS", style: small) { session.screen = .credits }
                    }
                    Spacer(minLength: 10)
                }
                .frame(width: 310)
            }
            .padding(.horizontal, 24)
        }
    }
}

// MARK: - Lobby

/// Lobby: pick your guard (4 cards over a live 3D stage, taken ones greyed) + your role (max 1 SUPERVISOR,
/// 1 DETECTIVE), the 4 slots with everybody's character + role, START (host) / READY (client). Bots fill at START.
struct LobbyView: View {
    @EnvironmentObject var session: GameSession

    private var players: [PlayerInfo] { session.lobby.isEmpty ? [session.me] : session.lobby }

    var body: some View {
        let mine = LobbyPicks.mine(session)
        ZStack {
            MallBackdrop()
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    BackButton { session.leave() }
                    Text(session.isHost ? "YOUR SHIFT" : "SHIFT LOBBY").font(UI.font(24, .black)).foregroundStyle(UI.gold)
                        .shadow(color: .black.opacity(0.5), radius: 0, x: 0, y: 2).fixedSize()
                    Spacer(minLength: 8)
                    if session.isHost {
                        MapPickerButton(compact: true).frame(width: 250)
                    } else if let m = session.connectionMessage {
                        Text(m).font(UI.font(12, .bold)).foregroundStyle(UI.gold).lineLimit(1)
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 8) {
                        CharacterPicker(height: 232)
                        RolePicker()
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 6) {
                        ForEach(0..<4, id: \.self) { i in slotRow(i, mySlot: mine.slot) }
                        if session.isHost {
                            Toggle(isOn: $session.botPartners) {
                                Text("BOTS FILL EMPTY SLOTS").font(UI.font(12, .black)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .tint(UI.gold)
                            .padding(.horizontal, 10).frame(height: 38).menuPanel(corner: 12)
                            ChunkyButton(title: "START SHIFT", icon: "play.fill", style: ChunkyStyle(top: Color(hex: 0x5BF09B), bottom: UI.greenDeep, text: Color(hex: 0x06210F), size: 20, height: 50)) {
                                AudioManager.shared.ui(.start)
                                session.startMatch()
                            }
                        } else {
                            ChunkyButton(title: session.me.ready ? "READY ✓" : "I'M READY", icon: "checkmark.circle.fill",
                                         style: session.me.ready ? ChunkyStyle(top: Color(hex: 0x5BF09B), bottom: UI.greenDeep, text: Color(hex: 0x06210F), size: 18, height: 50)
                                                                 : ChunkyStyle(size: 18, height: 50)) {
                                AudioManager.shared.ui(.ready)
                                session.setReady(!session.me.ready)
                            }
                            Text("The host starts the shift.").font(UI.font(11, .semibold)).foregroundStyle(.white.opacity(0.65))
                        }
                    }
                    .frame(width: 240)
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 10)
        }
        // the host may have corrected my pick (someone had that guard first): keep my procedural fallback look matching
        // what every phone shows. `me.character` / `me.role` are left to the session (it reconciles them after my last
        // pick settled; writing them here could undo a newer tap).
        .onChange(of: mine.character) { _, c in session.me.look = CharLooks.look(c) }
    }

    private func slotRow(_ i: Int, mySlot: Int) -> some View {
        let p = players.first { $0.slot == i }
        let isBot = p == nil && session.isHost && session.botPartners
        let me = p != nil && i == mySlot
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3).fill(UI.slot(i).opacity(p != nil ? 1 : 0.45)).frame(width: 6)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(p?.name ?? (isBot ? "BOT PARTNER" : "OPEN SLOT"))
                        .font(UI.font(15, .black)).foregroundStyle(p != nil ? .white : .white.opacity(0.45)).lineLimit(1).minimumScaleFactor(0.7)
                    if me {
                        Text("YOU").font(UI.font(9, .black)).foregroundStyle(Color(hex: 0x0A1224))
                            .padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(UI.slot(i))).fixedSize()
                    }
                }
                if let p {
                    CharTag(character: p.character, role: p.role)
                } else {
                    Text(isBot ? "joins at start" : "waiting…").font(UI.font(10, .bold)).foregroundStyle(.white.opacity(0.45))
                }
            }
            Spacer(minLength: 2)
            if let p {
                let ok = p.ready || p.slot == 0
                Image(systemName: ok ? "checkmark.circle.fill" : "ellipsis.circle")
                    .font(.system(size: 18, weight: .black)).foregroundStyle(ok ? UI.green : .white.opacity(0.4))
            }
        }
        .padding(.horizontal, 10).frame(height: 44)
        .menuPanel(corner: 12)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(me ? UI.gold.opacity(0.7) : .clear, lineWidth: 1.5))
    }
}

// MARK: - Join

struct JoinView: View {
    @EnvironmentObject var session: GameSession
    var body: some View {
        ZStack {
            MallBackdrop()
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 10) {
                ScreenHeader(title: "JOIN A SHIFT") { session.leave() }
                if session.hosts.isEmpty {
                    VStack(spacing: 12) {
                        Spacer()
                        ProgressView().progressViewStyle(.circular).tint(UI.gold).scaleEffect(1.6)
                        Text("Looking for nearby shifts…").font(UI.font(20, .black)).foregroundStyle(.white)
                        Text("Same Wi-Fi, or just stand close. The host taps HOST SHIFT.")
                            .font(UI.font(13, .semibold)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(session.hosts, id: \.self) { host in
                                // a host on another app version can't be joined (different wire format)
                                let ver = session.hostVersions[host] ?? Int(Codec.version)
                                let outdated = ver != Int(Codec.version)
                                Button { UI.tap(); if !outdated { session.join(host: host) } } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "shield.lefthalf.filled").font(.system(size: 24, weight: .black)).foregroundStyle(UI.gold)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(host).font(UI.font(20, .black)).foregroundStyle(.white).lineLimit(1)
                                            Text(outdated ? (ver > Int(Codec.version) || ver < 0 ? "UPDATE THE APP to join" : "their app is older: they must UPDATE THE APP")
                                                          : "tap to join")
                                                .font(UI.font(11, .semibold)).foregroundStyle(outdated ? Color(hex: 0xFF8A8A) : .white.opacity(0.6))
                                        }
                                        Spacer()
                                        Text(outdated ? "UPDATE" : "JOIN").font(UI.font(15, .black)).foregroundStyle(Color(hex: 0x1A1205))
                                            .padding(.horizontal, 16).padding(.vertical, 7)
                                            .background(Capsule().fill(LinearGradient(colors: outdated ? [Color(hex: 0x9A9AA0), Color(hex: 0x5A5A60)] : [UI.gold, UI.goldDeep], startPoint: .top, endPoint: .bottom)))
                                    }
                                    .padding(.horizontal, 14).frame(height: 62)
                                    .menuPanel(corner: 14)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .frame(maxWidth: 560)
                    }
                }
                if let m = session.connectionMessage {
                    Text(m).font(UI.font(13, .bold)).foregroundStyle(UI.gold)
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 12)
        }
    }
}

// MARK: - Settings (overlay)

struct SettingsView: View {
    @EnvironmentObject var session: GameSession
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.62).ignoresSafeArea().onTapGesture { done() }
            VStack(spacing: 8) {
                HStack {
                    Text("SETTINGS").font(UI.font(24, .black)).foregroundStyle(UI.gold)
                    Spacer()
                    Button { done() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .black)).foregroundStyle(.white)
                            .frame(width: 34, height: 34).background(Circle().fill(Color.white.opacity(0.16)))
                    }
                }
                HStack(alignment: .top, spacing: 22) {
                    VStack(spacing: 8) {
                        slider("LOOK SENSITIVITY", value: $session.settings.lookSensitivity, range: 0.4...2.5, fmt: "%.1fx")
                        slider("MUSIC", value: $session.settings.musicVolume, range: 0...1, fmt: "%.0f%%", scale: 100)
                        slider("SOUND FX", value: $session.settings.sfxVolume, range: 0...1, fmt: "%.0f%%", scale: 100)
                        Toggle("INVERT LOOK Y", isOn: $session.settings.invertY).tint(UI.gold)
                        Toggle("TUTORIAL TIPS", isOn: $session.settings.showTips).tint(UI.gold)
                    }
                    // graphics tier, field of view, night exposure, the FPS overlay
                    VStack(spacing: 8) {
                        graphicsPicker
                        slider("FIELD OF VIEW", value: $session.settings.fov, range: 60...80, fmt: "%.0f°")
                        slider("NIGHT BRIGHTNESS", value: $session.settings.nightBrightness, range: -0.4...0.6, fmt: "%+.1f")
                        Toggle("SHOW FPS", isOn: $session.settings.showFPS).tint(UI.gold)
                    }
                }
                ChunkyButton(title: "DONE", style: ChunkyStyle(size: 18, height: 44)) { done() }.padding(.top, 4)
            }
            .font(UI.font(14, .black)).foregroundStyle(.white)
            .padding(18)
            .frame(maxWidth: 780)
            .menuPanel()
            .padding(.horizontal, 12)
        }
        .onChange(of: session.settings) { _, s in
            AudioManager.shared.musicVolume = s.musicVolume
            AudioManager.shared.sfxVolume = s.sfxVolume
        }
    }

    private func done() {
        session.saveProfile()
        close()
    }

    /// GRAPHICS: AUTO (this phone's tier) / SMOOTH (one tier down, lower resolution) / PRETTY (one tier up).
    private var graphicsPicker: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("GRAPHICS")
                Spacer()
                Text("THIS PHONE: \(DeviceTier.detected.name)").font(UI.font(11, .heavy)).foregroundStyle(.white.opacity(0.6))
            }
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { i in
                    let on = session.settings.graphics == i
                    Button {
                        UI.tap()
                        session.settings.graphics = i
                    } label: {
                        Text(["AUTO", "SMOOTH", "PRETTY"][i]).font(UI.font(13, .black))
                            .foregroundStyle(on ? Color(hex: 0x1A1205) : .white)
                            .frame(maxWidth: .infinity).frame(height: 30)
                            .background(Capsule().fill(on ? UI.gold : Color.white.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func slider(_ title: String, value: Binding<Float>, range: ClosedRange<Float>, fmt: String, scale: Float = 1) -> some View {
        HStack(spacing: 10) {
            Text(title).frame(width: 150, alignment: .leading)
            Slider(value: value, in: range).tint(UI.gold)
            Text(String(format: fmt, value.wrappedValue * scale)).monospacedDigit().frame(width: 50, alignment: .trailing)
                .foregroundStyle(.white.opacity(0.8))
        }
    }
}

// MARK: - Credits

struct CreditsView: View {
    @EnvironmentObject var session: GameSession
    private static let fallback = """
    RENT-A-COP RUMBLE

    Night shift. Huge mall. Tiny salary.

    Built with Swift, SceneKit, SwiftUI and MultipeerConnectivity.
    Every store, brand and product in the mall is a parody. Any resemblance to a real pretzel is accidental.

    Friendly fire is on. Complaints are filed.
    """
    private var text: String {
        if let u = Bundle.main.url(forResource: "Credits", withExtension: "txt"), let s = try? String(contentsOf: u, encoding: .utf8), !s.isEmpty { return s }
        return CreditsView.fallback
    }
    var body: some View {
        ZStack {
            MallBackdrop()
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(spacing: 10) {
                ScreenHeader(title: "CREDITS") { session.screen = .title }
                ScrollView {
                    Text(text).font(UI.font(14, .semibold)).foregroundStyle(.white.opacity(0.92))
                        .frame(maxWidth: 560, alignment: .leading)
                        .padding(16)
                        .frame(maxWidth: .infinity)
                }
                .menuPanel(corner: 16)
            }
            .padding(.horizontal, 22).padding(.vertical, 12)
        }
    }
}

// MARK: - Fired

struct FiredView: View {
    @EnvironmentObject var session: GameSession
    var body: some View {
        let r = session.report ?? SampleData.report(fired: true)
        ZStack {
            LinearGradient(colors: [Color(hex: 0x3A0A0E), Color(hex: 0x14040A)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 8) {
                Spacer(minLength: 4)
                HStack(spacing: 14) {
                    Image(systemName: "shippingbox.fill").font(.system(size: 54, weight: .black)).foregroundStyle(Color(hex: 0xC8935A))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("YOU'RE ALL FIRED")
                            .font(.system(size: 46, weight: .black, design: .rounded))
                            .foregroundStyle(LinearGradient(colors: [Color(hex: 0xFF8A8A), UI.red], startPoint: .top, endPoint: .bottom))
                            .shadow(color: .black, radius: 0, x: 0, y: 4)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Text("Mall rating hit zero. Please return your badges to the vending machine.")
                            .font(UI.font(13, .semibold)).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
                    }
                }
                HStack(spacing: 10) {
                    stat("SHIFT", "\(r.team.shift)", "calendar")
                    stat("RESOLVED", "\(r.team.resolved)", "checkmark.seal.fill")
                    stat("FAILED", "\(r.team.failed)", "xmark.octagon.fill")
                    stat("STOLEN", "$\(r.team.stolen)", "bag.fill")
                    stat("DAMAGE", "$\(r.team.damage)", "hammer.fill")
                }
                VStack(spacing: 5) {
                    ForEach(Array(r.players.sorted { pts(r, $0) > pts(r, $1) }.enumerated()), id: \.element.slot) { i, p in
                        HStack(spacing: 8) {
                            Text("\(i + 1)").font(UI.font(13, .black)).foregroundStyle(.white.opacity(0.5)).frame(width: 16)
                            Circle().fill(UI.slot(p.slot)).frame(width: 10, height: 10)
                            Text(p.name).font(UI.font(15, .black)).foregroundStyle(.white).lineLimit(1)
                            Spacer()
                            Text("\(pts(r, p)) pts").font(UI.font(14, .heavy)).foregroundStyle(UI.gold).monospacedDigit()
                        }
                        .padding(.horizontal, 12).frame(height: 30)
                    }
                }
                .padding(.vertical, 6).frame(maxWidth: 420).menuPanel(corner: 14)
                ChunkyButton(title: "BACK TO TITLE", icon: "house.fill", style: .red) { session.quitToTitle() }
                    .frame(width: 280)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 24)
        }
    }

    private func pts(_ r: ShiftReport, _ p: PlayerInfo) -> Int { Int(r.stats[min(max(p.slot, 0), maxPlayers - 1)].points) }

    private func stat(_ t: String, _ v: String, _ icon: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 14, weight: .black)).foregroundStyle(.white.opacity(0.7))
            Text(v).font(UI.font(20, .black)).foregroundStyle(.white)
            Text(t).font(UI.font(9, .bold)).foregroundStyle(.white.opacity(0.55))
        }
        .frame(width: 84, height: 62).menuPanel(corner: 12)
    }
}

// MARK: - Sample data for `-screen` shots

enum SampleData {
    static var players: [PlayerInfo] {
        var a = PlayerInfo(slot: 0, name: "ACE", look: CharLooks.look(.terry), ready: true)
        a.character = .terry; a.role = .supervisor
        var b = PlayerInfo(slot: 1, name: "SCOUT", look: CharLooks.look(.luke), peer: "scout", ready: true)
        b.character = .luke; b.role = .newbie
        var c = PlayerInfo(slot: 2, name: "RANGER", look: CharLooks.look(.nacho), peer: "ranger", ready: false)
        c.character = .nacho; c.role = .detective
        return [a, b, c]
    }
    static func report(fired: Bool) -> ShiftReport {
        var t = TeamSnap()
        t.shift = 2; t.phase = fired ? .fired : .report; t.clock = 360; t.rating = fired ? 0 : 71
        t.stolen = 840; t.damage = 1260; t.resolved = 11; t.failed = 3; t.complaints = 5; t.grade = fired ? 4 : 1
        var s = Array(repeating: GuardStats(), count: maxPlayers)
        s[0].points = 1420; s[0].arrests = 5; s[0].tases = 6; s[0].suplexes = 2; s[0].falls = 4; s[0].resolved = 6; s[0].punches = 40
        s[0].kos = 4; s[0].strikes = 37; s[0].solved = 2; s[0].shots = 3
        s[1].points = 980; s[1].tasedTaken = 4; s[1].complaints = 3; s[1].friendlyTases = 1; s[1].yeets = 3; s[1].railingYeets = 1
        s[1].fumbles = 3; s[1].monsterGrabs = 2; s[1].wrongAccuse = 1
        s[2].points = 610; s[2].runOvers = 3; s[2].armbars = 2; s[2].friendlyTases = 3; s[2].tasedTaken = 1; s[2].subs = 3; s[2].shots = 14
        return ShiftReport(team: t, stats: s, players: players)
    }
}
