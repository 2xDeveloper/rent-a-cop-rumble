import Foundation
import SceneKit
import SwiftUI
import simd
import Combine
import QuartzCore
import MultipeerConnectivity

// The app's game controller: screens, lobby, solo/host/client roles, the game loop on SceneKit's render thread,
// local movement prediction, input → actions, snapshot interpolation, HUD publishing, audio hooks.
// UI calls the @Published state + methods below.
//
// Threads: UI + lobby/meta handling on main; MPC callbacks on MPC's queues (decode, then either push to `gameBox`
// for the render thread or hop to main); the game loop on SceneKit's render thread under `frameLock`.

final class LockedValue<T> {
    private let l = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    var value: T {
        get { l.lock(); defer { l.unlock() }; return v }
        set { l.lock(); v = newValue; l.unlock() }
    }
}

private enum GameMsg {
    case input(PlayerInput)
    case action(PlayerAction)
    case snapshot(WorldSnapshot)
    case events([GameEvent])
    case pong(UInt32, Double)
}

private enum Cmd {
    case botify(Int)                // a client left mid-game: this guard becomes a bot
    case players([PlayerInfo])      // updated player list (bot flags)
    case newShift                   // host started the next shift: forget the old world, go back to the spawn
}

final class GameSession: NSObject, ObservableObject, SCNSceneRendererDelegate {
    enum Screen: Equatable { case title, customize, lobby, join, game, report, fired, credits }
    enum Role { case none, solo, host, client }

    @Published var screen: Screen = .title { didSet { screenChanged() } }
    @Published var hud = HUDState()
    @Published var me: PlayerInfo
    @Published var lobby: [PlayerInfo] = []
    @Published var selectedIncident: IncID = 0
    @Published var paused = false { didSet { pausedBox.value = paused } }
    @Published var hosts: [String] = []             // nearby hosts found while joining (display names)
    @Published var hostVersions: [String: Int] = [:] // host -> protocol version it advertises (!= Codec.version: UPDATE THE APP)
    @Published var connectionMessage: String? = nil // "Lost the host", "Joined ACE's shift"...
    @Published var report: ShiftReport? = nil       // filled when a shift ends (report / fired screens)
    @Published var botPartners = true               // host: fill empty guard slots with bots
    @Published var settings = GameSettings.load() { didSet { settingsBox.value = settings; applyAudioSettings() } }
    var isHost: Bool { role == .host || role == .solo }

    let input = InputBox()
    var mall: Mall { Mall.shared }
    @Published var map: MapKind = MapKind(rawValue: UInt8(UserDefaults.standard.integer(forKey: "map"))) ?? .mall {
        didSet { UserDefaults.standard.set(Int(map.rawValue), forKey: "map") }
    }
    private(set) var role: Role = .none
    private(set) var renderer: GameRenderer?

    // thread plumbing
    private let frameLock = NSLock()
    private let gameBox = Mailbox<GameMsg>()
    private let cmdBox = Mailbox<Cmd>(cap: 64)
    private let loopOn = LockedValue(false)
    private let pausedBox = LockedValue(false)
    private let settingsBox = LockedValue(GameSettings())
    private let hostPeerBox = LockedValue<MCPeerID?>(nil)
    private let slotBox = LockedValue<[MCPeerID: Int]>([:])
    private let chaseCamBox = LockedValue(false)
    private let badFromHost = LockedValue(0)        // client: host messages in a row this build couldn't read

    // networking (main thread)
    private var transport: NetTransport?
    private var hostPeer: MCPeerID?
    private var peerSlot: [MCPeerID: Int] = [:]
    private var joinedHost = false
    private var joinTarget = ""
    private var joinTimeout: DispatchWorkItem?
    private var lastHello: PlayerInfo?
    private var lastHelloAt = Date.distantPast      // client: when my last hello left (pick corrections wait for it)
    private var reconcileWork: DispatchWorkItem?
    private var inMatch = false
    private var shiftNumber = 1
    private var meSink: AnyCancellable?

    // game state (render thread, under frameLock)
    private var sim: Simulation?
    private var start: StartInfo?
    private var playersRT: [PlayerInfo] = []
    private var mover = Mover(pos: .zero)
    private var vs: VehicleState?
    private var drivingId: VehID = 0
    private var rideVeh: VehID = 0                  // the patrol car I ride as a passenger + its last yaw
    private var rideYaw: Float = 0
    private enum Mode { case walk, drive, follow }
    private var mode: Mode = .follow
    private var yaw: Float = 0
    private var pitch: Float = 0
    private var lastTime: TimeInterval = 0
    private var acc: Float = 0
    private var cur = WorldSnapshot()
    private var prev = WorldSnapshot()
    private var haveCur = false
    private var buf = SnapBuffer()
    private var clock: Double = 0
    private var clockInit = false
    private var local = LocalView()
    private var hudT: Float = 0
    private var hudRT = HUDState()
    private var recent: [GameEvent] = []
    private var actions: [PlayerAction] = []
    private var actionSeq: UInt32 = 0
    private var inputSeq: UInt32 = 0
    private var clientInputs: [Int: PlayerInput] = [:]
    private var pendingEvents: [GameEvent] = []
    private var heldEvents: [(at: Double, e: GameEvent)] = []
    private var sendT: Float = 0
    private var inputT: Float = 0
    private var pingT: Float = 0
    private var rtt: Double = 0.05
    private var taserAmmo = Tune.taserAmmo
    private var taserT: Float = 0
    private var reportShown = false
    private var awaitNewShift = false
    private var shake: Float = 0
    // passengers, combos, fear, NPC look seeds
    private var vehFollow = VehFollow()
    private var lastMove: MoveKind = .none
    private var lastMoveTime: Double = -99
    private var fear: Float = 0
    private var snapsSeen = 0                       // client: snapshots accepted this match (net log)
    private var seedPlan = SeedPlan()               // host: which NPC look seeds ride along (Core/NetSeeds.swift)
    private let seedCache = SeedCache()             // client: NPC look seeds the host sent (MPC queue)

    override init() {
        let d = UserDefaults.standard
        let tag = d.string(forKey: "gamertag") ?? "ROOKIE"
        var p = PlayerInfo(slot: 0, name: tag, look: Look.randomGuard(seed: UInt32.random(in: 0...99_999)))
        // my last character + role picks (saved by pickCharacter / pickRole); -char / -role override (not saved)
        p.character = GuardCharacter(rawValue: UInt8(clamping: d.integer(forKey: GameSession.charKey))) ?? .terry
        p.role = GuardRole(rawValue: UInt8(clamping: d.integer(forKey: GameSession.roleKey))) ?? .newbie
        if let c = DevArgs.character { p.character = c }
        if let r = DevArgs.role { p.role = r }
        me = p
        super.init()
        settingsBox.value = settings
        if !DevArgs.has("-mute") { AudioManager.shared.start() }
        applyAudioSettings()
        AudioManager.shared.music(.menu)
        meSink = $me.dropFirst().debounce(for: .milliseconds(350), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.pushProfile() }
        if DevArgs.has("-autoplay") { DispatchQueue.main.async { self.startSolo() } }
        if DevArgs.has("-autohost") || DevArgs.has("-autojoin") { startDevAutoNet() }
    }

    /// Launch flags: `-autohost` hosts and starts the shift once a client is in the lobby; `-autojoin` joins the first host found.
    private func startDevAutoNet() {
        var tries = 0
        var startedAt: Date? = nil
        var joined = false
        if let name = DevArgs.value("-name") { me.name = name }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            tries += 1
            if DevArgs.has("-autohost") {
                if self.role != .host && self.screen != .game { self.hostGame(); return }
                if self.screen == .lobby && self.lobby.filter({ !$0.bot }).count >= 2 {
                    if startedAt == nil { startedAt = Date() }
                    if let s = startedAt, Date().timeIntervalSince(s) > Double(DevArgs.float("-lobbywait") ?? 3) { self.startMatch(); timer.invalidate() }
                }
                if tries > 240 + Int(DevArgs.float("-lobbywait") ?? 0) { timer.invalidate() }
            } else {
                if self.screen == .game { timer.invalidate(); return }
                if self.screen == .lobby { if !self.me.ready { self.setReady(true) }; return }
                if self.hosts.isEmpty { if tries % 5 == 1 { self.browseHosts() }; return }
                if !joined || tries % 25 == 0 { joined = true; self.join(host: self.hosts[0]) }
                if tries > 240 { timer.invalidate() }
            }
        }
    }

    private func applyAudioSettings() {
        AudioManager.shared.musicVolume = settings.musicVolume
        AudioManager.shared.sfxVolume = settings.sfxVolume
    }

    private func screenChanged() {
        loopOn.value = screen == .game
        let track: MusicTrack
        switch screen {
        case .game: track = shiftNumber == 5 ? .blackFriday : .shift
        case .report: track = .report
        case .fired: track = .fired
        default: track = .menu
        }
        AudioManager.shared.music(track)
    }

    // MARK: - UI entry points

    func startSolo() {
        teardownNet()
        var players = [me]
        players[0].slot = 0
        players[0].peer = ""
        players[0].bot = false
        for i in 0..<min(DevArgs.int("-bots") ?? 0, 3) {
            players.append(PlayerInfo(slot: i + 1, name: "BOT \(i + 1)", look: Look.randomGuard(seed: UInt32(100 + i)), bot: true))
        }
        players = LobbyRules.assignBots(players)        // bots take leftover characters + free roles
        // -autopilot: a bot drives MY guard, with MY picks (marked as a bot only after the bots took the leftovers)
        if DevArgs.has("-autopilot"), let i = players.firstIndex(where: { $0.slot == 0 }) { players[i].bot = true }
        var mk = map
        if let v = DevArgs.value("-map"), let k = MapKind.allCases.first(where: { "\($0)" == v }) { mk = k }
        let s = StartInfo(seed: UInt64(DevArgs.int("-seed") ?? Int.random(in: 1...999_999)),
                          shift: DevArgs.int("-shift") ?? 1, players: players, map: mk)
        begin(s, localSlot: 0, role: .solo)
    }

    /// Become the host: advertise on the local network and open the lobby.
    func hostGame() {
        teardownNet()
        let t = NetTransport(tag: me.name)
        wire(t)
        transport = t
        role = .host
        me.slot = 0
        me.ready = true
        me.peer = ""
        lobby = [me]
        connectionMessage = nil
        t.startHosting()
        screen = .lobby
    }

    /// Client: start browsing for hosts (fills `hosts`).
    func browseHosts() {
        if transport == nil || role == .host || role == .solo {
            teardownNet()
            let t = NetTransport(tag: me.name)
            wire(t)
            transport = t
            role = .none
        }
        hosts = []
        transport?.startBrowsing()
    }

    /// Client: connect to that host; the lobby opens once the host answers.
    func join(host: String) {
        if transport == nil { browseHosts() }
        guard let t = transport else { return }
        guard let p = t.invite(hostNamed: host) else { connectionMessage = "Can't find \(host) any more"; return }
        role = .client
        hostPeer = p
        hostPeerBox.value = p
        joinedHost = false
        joinTarget = host
        connectionMessage = "Joining \(host)..."
        joinTimeout?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, !self.joinedHost, self.role == .client, self.screen != .lobby else { return }
            self.connectionMessage = "Couldn't reach \(self.joinTarget)"
            self.role = .none
            self.hostPeer = nil
            self.hostPeerBox.value = nil
        }
        joinTimeout = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: w)
    }

    func setReady(_ ready: Bool) {
        me.ready = ready
        pushProfile()
    }

    // MARK: lobby picks (the host validates them: unique character, max 1 SUPERVISOR + 1 DETECTIVE,
    // bots take the leftovers at START SHIFT)

    static let charKey = "character"
    static let roleKey = "role"

    /// Pick my guard (TINY TERRY / LUKE WARM / DEPUTY DEB / SGT. NACHO). Saved for next time. In a lobby the host validates it: when
    /// someone already has that guard I get a free one (`me` and `myLobbyInfo` show the corrected pick).
    func pickCharacter(_ c: GuardCharacter) {
        UserDefaults.standard.set(Int(c.rawValue), forKey: GameSession.charKey)
        me.character = c
        pushProfile()
    }
    /// Pick my role (SUPERVISOR / DETECTIVE / NEWBIE). Saved; validated like pickCharacter (max 1 SUPERVISOR, 1 DETECTIVE).
    func pickRole(_ r: GuardRole) {
        UserDefaults.standard.set(Int(r.rawValue), forKey: GameSession.roleKey)
        me.role = r
        pushProfile()
    }
    /// My entry as the HOST sees it (the validated picks every phone shows); `me` until the lobby has me.
    /// UI: read my character / role for the lobby from here (or `me`, which follows corrections within ~1 s).
    var myLobbyInfo: PlayerInfo {
        switch role {
        case .host: return lobby.first { $0.slot == 0 } ?? me
        case .client:
            if let full = transport?.fullName, let mine = lobby.first(where: { $0.peer == full }) { return mine }
            return me
        default: return me
        }
    }
    /// True when another lobby member already holds this limited role.
    func roleTaken(_ r: GuardRole) -> Bool {
        let mySlot = myLobbyInfo.slot
        return lobby.filter { $0.slot != mySlot && $0.role == r }.count >= RolePerks.maxCount(r)
    }

    /// Host: START SHIFT from the lobby.
    func startMatch() {
        guard role == .host, let t = transport else { if role != .client { startSolo() }; return }
        var players = lobby.filter { !$0.bot }.sorted { $0.slot < $1.slot }
        players = players.map { var p = $0; p.ready = false; return p }
        let seed = UInt64(DevArgs.int("-seed") ?? Int.random(in: 1...999_999))
        if botPartners {
            let names = ["BIG MIKE", "DONUT DAN", "COUPON CARL", "OVERTIME OTIS"]   // never a playable guard's title (TINY TERRY / LUKE WARM / ... are characters now)
            for slot in 0..<maxPlayers where !players.contains(where: { $0.slot == slot }) {
                players.append(PlayerInfo(slot: slot, name: names[slot % names.count], look: Look.randomGuard(seed: UInt32(truncatingIfNeeded: seed) &+ UInt32(slot) &* 77),
                                          bot: true))
            }
            players.sort { $0.slot < $1.slot }
        }
        players = LobbyRules.assignBots(players)        // legal roster (human clashes fixed, bots take leftovers)
        // -autopilot (launch flag): a bot drives the HOST's guard too, with the host's picks
        if DevArgs.has("-autopilot"), let i = players.firstIndex(where: { $0.slot == 0 }) { players[i].bot = true }
        var mk = map
        if let v = DevArgs.value("-map"), let k = MapKind.allCases.first(where: { "\($0)" == v }) { mk = k }
        let s = StartInfo(seed: seed, shift: DevArgs.int("-shift") ?? 1, players: players, map: mk)
        NetLog.say("host start: " + NetLog.roster(players))
        t.setAccepting(false)
        t.stopHosting()
        t.sendAll(Codec.encode(.start(s)), reliable: true)
        begin(s, localSlot: 0, role: .host)
    }

    /// Leave the lobby/game (client) or close the session (host).
    func leave() { goTitle(message: nil) }

    /// Host on the report card: start the next shift.
    func nextShift() {
        guard isHost else { return }
        frameLock.lock()
        guard let sim = sim else { frameLock.unlock(); return }
        sim.nextShift()
        _ = sim.takeEvents()
        resetForNewShift()
        gameBox.clear()
        let sp = mall.guardSpawns[local.slot % mall.guardSpawns.count]
        mover = Mover(pos: sp.pos, level: sp.level)
        yaw = sp.yaw; pitch = 0
        frameLock.unlock()
        shiftNumber = Int(sim.world.team.shift)
        transport?.sendAll(Codec.encode(.control(.nextShift)), reliable: true)
        report = nil
        paused = false
        screen = .game
    }

    func pause() {
        paused = true
        if role == .host { transport?.sendAll(Codec.encode(.control(.pause)), reliable: true) }
    }
    func resume() {
        paused = false
        if role == .host { transport?.sendAll(Codec.encode(.control(.resume)), reliable: true) }
    }
    func selectIncident(_ id: IncID) { selectedIncident = id }
    /// A HUD button. Context presses are resolved with ContextFinder on the next frame (against the freshest snapshot).
    func press(_ k: ActionKind) { input.press(k) }
    /// An option button (explicit kind / ctx / target / arg; the host re-validates).
    func press(_ o: ActionOption) { input.press(o.press) }
    /// An explicit press from a HUD panel (ASSIGN chips, interview questions, ACCUSE...).
    func press(_ p: InputPress) { var q = p; q.explicit = true; input.press(q) }
    /// Hold buttons (BLOCK, GAS, BRAKE, HANDBRAKE, HORN): down on touch-down, up on release.
    func hold(_ o: ActionOption, _ down: Bool) {
        if !o.holdKey.isEmpty { input.setHeld(o.holdKey, down) }
        if down && o.kind == .move && o.move == .block { input.press(o.press) }
    }
    func hold(_ k: HoldKeys, _ down: Bool) { input.setHeld(k, down) }
    /// Steering slider (nil = released: steer with the left stick).
    func setSteer(_ x: Float?) { input.setSteer(x) }
    /// Vehicle chase cam toggle (local only).
    func toggleChaseCam() { chaseCamBox.value.toggle() }
    var chaseCam: Bool { chaseCamBox.value }
    func saveProfile() {
        UserDefaults.standard.set(me.name, forKey: "gamertag")
        settings.save()
        pushProfile()
    }

    func quitToTitle() { goTitle(message: nil) }

    // MARK: - Teardown / flow

    private func goTitle(message: String?) {
        if let t = transport {
            if role == .host { t.sendAll(Codec.encode(.bye), reliable: true) }
            else if let h = hostPeer { t.send(Codec.encode(.bye), to: [h], reliable: true) }
        }
        teardownNet()
        frameLock.lock()
        sim = nil
        renderer = nil
        start = nil
        role = .none
        frameLock.unlock()
        loopOn.value = false
        inMatch = false
        lobby = []
        hosts = []
        report = nil
        paused = false
        connectionMessage = message
        screen = .title
    }

    private func teardownNet() {
        joinTimeout?.cancel()
        joinTimeout = nil
        reconcileWork?.cancel()
        reconcileWork = nil
        badFromHost.value = 0
        seedCache.reset()
        transport?.disconnect()
        transport = nil
        hostPeer = nil
        hostPeerBox.value = nil
        peerSlot.removeAll()
        slotBox.value = [:]
        joinedHost = false
        lastHello = nil
    }

    private func wire(_ t: NetTransport) {
        t.onData = { [weak self, weak t] peer, data in self?.receive(peer, data, via: t) }
        t.onState = { [weak self] peer, st in DispatchQueue.main.async { self?.peerState(peer, st) } }
        t.onHosts = { [weak self] names in DispatchQueue.main.async { self?.hosts = names } }
        t.onHostVersions = { [weak self] v in DispatchQueue.main.async { self?.hostVersions = v } }
        t.onError = { [weak self] msg in DispatchQueue.main.async { self?.connectionMessage = msg } }
    }

    // MARK: - Receive (MPC queue)

    private func receive(_ peer: MCPeerID, _ data: Data, via t: NetTransport?) {
        guard let m = Codec.decode(data, seeds: seedCache) else { undecodable(peer, data, via: t); return }
        switch m {
        case .input(var i):
            guard let s = slotBox.value[peer] else { return }
            i.slot = UInt8(s); gameBox.push(.input(i))
        case .action(var a):
            guard let s = slotBox.value[peer] else { return }
            a.slot = UInt8(s); gameBox.push(.action(a))
        case .snapshot(let s):
            if let h = hostPeerBox.value, h == peer { badFromHost.value = 0; gameBox.push(.snapshot(s)) }
        case .events(let e):
            if let h = hostPeerBox.value, h == peer { gameBox.push(.events(e)) }
        case .ping(let n, let tm):
            t?.send(Codec.encode(.pong(n, tm)), to: [peer], reliable: false)
        case .pong(let n, let tm):
            gameBox.push(.pong(n, tm))
        case .bye:
            let why = Codec.byeReason(data)
            DispatchQueue.main.async { [weak self] in self?.handleBye(from: peer, reason: why) }
        default:
            if let h = hostPeerBox.value, h == peer { badFromHost.value = 0 }
            DispatchQueue.main.async { [weak self] in self?.handleMeta(m, from: peer) }
        }
    }

    /// Bytes this build can't read (MPC queue). Another app version / build: the host answers a hello with a bye the
    /// other phone understands (Codec.byeFor) and drops it; a client leaves a host of another build. Anything
    /// else unreadable from my host, many times in a row (a build that slipped past the checks): leave, UPDATE THE APP.
    private func undecodable(_ peer: MCPeerID, _ data: Data, via t: NetTransport?) {
        if let mm = Codec.mismatch(data) {
            switch mm {
            case .hello(let v):
                t?.send(Codec.byeFor(version: v), to: [peer], reliable: true)
                DispatchQueue.main.async { [weak self] in self?.foreignClient(peer, version: v) }
            case .host(let v):
                DispatchQueue.main.async { [weak self] in self?.foreignHost(peer, version: v) }
            }
            return
        }
        guard let h = hostPeerBox.value, h == peer else { return }
        badFromHost.value += 1
        if badFromHost.value == 40 {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.role == .client, peer == self.hostPeer else { return }
                NetLog.say("client: 40 unreadable messages from the host")
                self.goTitle(message: GameSession.updateMessage)
            }
        }
    }

    static let updateMessage = "The host's app is a different version. UPDATE THE APP on both phones."

    /// Host (main): a phone with another app version / build tried to join. It got a bye; drop it in a moment.
    private func foreignClient(_ peer: MCPeerID, version v: UInt8) {
        guard role == .host else { return }
        NetLog.say("host: refused \(peer.displayName) (protocol \(v), another build)")
        transport?.kick(peer, after: 1.5)
        if !inMatch { connectionMessage = "\(NetTransport.shown(peer.displayName)) has another app version: UPDATE THE APP" }
    }

    /// Client (main): my host speaks another version / build.
    private func foreignHost(_ peer: MCPeerID, version v: UInt8) {
        guard role == .client, peer == hostPeer else { return }
        NetLog.say("client: host \(peer.displayName) has protocol \(v) / another build")
        goTitle(message: GameSession.updateMessage)
    }

    /// A bye (main): the host closed the game, or refused me because our apps differ (reason .update).
    private func handleBye(from peer: MCPeerID, reason: Codec.ByeReason) {
        if role == .client, peer == hostPeer {
            NetLog.say("client: bye from the host (reason \(reason))")
            goTitle(message: reason == .update ? "Your app and the host's don't match. UPDATE THE APP on both phones."
                                               : "The host ended the game")
        } else if role == .host { peerLeft(peer) }
    }

    // MARK: - Lobby + flow messages (main thread)

    private func handleMeta(_ m: NetMsg, from peer: MCPeerID) {
        switch m {
        case .hello(let info):
            guard role == .host, !inMatch else { return }
            hostHello(info, from: peer)
        case .lobby(let ps):
            guard role == .client, peer == hostPeer else { return }
            clientLobby(ps)
        case .start(let s):
            guard role == .client, peer == hostPeer, let t = transport else { return }
            let mine = s.players.first { !$0.bot && $0.peer == t.fullName }?.slot ?? me.slot
            begin(s, localSlot: mine, role: .client)
        case .control(let c):
            guard role == .client, peer == hostPeer else { return }
            clientControl(c)
        case .bye:
            handleBye(from: peer, reason: .none)
        default: break
        }
    }

    private func hostHello(_ info: PlayerInfo, from peer: MCPeerID) {
        var slot = peerSlot[peer] ?? 0
        if slot == 0 {
            let used = Set(peerSlot.values)
            guard let free = (1..<maxPlayers).first(where: { !used.contains($0) }) else { return }
            slot = free
        }
        var p = info
        p.slot = slot
        p.peer = peer.displayName
        p.bot = false
        p.name = String(p.name.trimmingCharacters(in: .whitespaces).prefix(14))
        if p.name.isEmpty { p.name = NetTransport.shown(peer.displayName) }
        let asked = p
        p = LobbyRules.validate(p, others: lobby)        // unique character, 1 supervisor, 1 detective
        if p.character != asked.character || p.role != asked.role {
            NetLog.say("host: \(p.name) asked \(asked.character.title) \(asked.role.title), gets \(p.character.title) \(p.role.title)")
        }
        peerSlot[peer] = slot
        slotBox.value = peerSlot
        if let i = lobby.firstIndex(where: { $0.slot == slot }) { lobby[i] = p } else { lobby.append(p) }
        lobby.sort { $0.slot < $1.slot }
        broadcastLobby()
    }

    private func broadcastLobby() {
        transport?.sendAll(Codec.encode(.lobby(lobby)), reliable: true)
    }

    private func clientLobby(_ ps: [PlayerInfo]) {
        guard let t = transport else { return }
        if ps != lobby { NetLog.say("client lobby: " + NetLog.roster(ps)) }
        lobby = ps
        if let mine = ps.first(where: { $0.peer == t.fullName }) {
            if me.slot != mine.slot { me.slot = mine.slot }
        }
        reconcilePicks()
        if inMatch {
            cmdBox.push(.players(ps))
        } else if screen != .lobby {
            joinedHost = true
            connectionMessage = "Joined \(joinTarget)'s shift"
            screen = .lobby
        }
    }

    /// Client: the host fixed my character / role (someone had it first): take the fix into `me`, but only once my
    /// last hello has surely been answered (a lobby sent before the host saw my newest pick would undo it).
    private func reconcilePicks() {
        guard role == .client, !inMatch, let t = transport, let mine = lobby.first(where: { $0.peer == t.fullName }) else { return }
        if mine.character == me.character && mine.role == me.role { return }
        let quiet = Date().timeIntervalSince(lastHelloAt)
        if quiet < GameSession.pickSettle {
            reconcileWork?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.reconcilePicks() }
            reconcileWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + (GameSession.pickSettle - quiet) + 0.05, execute: w)
            return
        }
        NetLog.say("client: host changed my pick to \(mine.character.title) \(mine.role.title)")
        lastHello?.character = mine.character
        lastHello?.role = mine.role
        me.character = mine.character
        me.role = mine.role
    }
    static let pickSettle: TimeInterval = 1.2

    private func clientControl(_ c: ControlMsg) {
        switch c {
        case .pause: paused = true
        case .resume: paused = false
        case .nextShift:
            shiftNumber += 1
            cmdBox.push(.newShift)
            report = nil
            paused = false
            if inMatch { screen = .game }
        case .toLobby:
            frameLock.lock(); sim = nil; renderer = nil; start = nil; frameLock.unlock()
            inMatch = false
            screen = .lobby
        case .quit: goTitle(message: "The host ended the shift")
        case .restart: break
        }
    }

    private func peerState(_ peer: MCPeerID, _ state: MCSessionState) {
        guard let t = transport else { return }
        switch state {
        case .connected:
            if role == .client, peer == hostPeer {
                joinedHost = true
                lastHello = nil
                sendHello()
            } else if role == .host {
                t.send(Codec.encode(.lobby(lobby)), to: [peer], reliable: true)
            }
        case .notConnected:
            if role == .client {
                guard peer == hostPeer else { return }
                if joinedHost || inMatch { goTitle(message: "Lost the host") }
                else { connectionMessage = "\(joinTarget) didn't let you in"; role = .none; hostPeer = nil; hostPeerBox.value = nil }
            } else if role == .host {
                peerLeft(peer)
            }
        default: break
        }
    }

    /// Host: a client dropped.
    private func peerLeft(_ peer: MCPeerID) {
        guard let slot = peerSlot[peer] else { return }
        peerSlot[peer] = nil
        slotBox.value = peerSlot
        let name = lobby.first { $0.slot == slot }?.name ?? "A guard"
        lobby.removeAll { $0.slot == slot }
        if inMatch {
            cmdBox.push(.botify(slot))
            connectionMessage = "\(name) left, a bot took over"
        } else {
            broadcastLobby()
        }
    }

    private func sendHello() {
        guard role == .client, let t = transport, let h = hostPeer else { return }
        var p = me
        p.peer = t.fullName
        p.bot = false
        t.send(Codec.encode(.hello(p)), to: [h], reliable: true)
        lastHello = p
        lastHelloAt = Date()
    }

    /// Name / look / ready changes: tell the host (or update the lobby when hosting).
    private func pushProfile() {
        guard role == .host || role == .client, !inMatch else { return }
        if role == .host {
            guard transport != nil else { return }
            var m = me
            m.slot = 0; m.peer = ""
            m = LobbyRules.validate(m, others: lobby)    // my own picks too (a client may already have them)
            if m.character != me.character || m.role != me.role {
                NetLog.say("host: my pick \(me.character.title) \(me.role.title) is taken, using \(m.character.title) \(m.role.title)")
                me.character = m.character
                me.role = m.role
            }
            if let i = lobby.firstIndex(where: { $0.slot == 0 }) { if lobby[i] == m { return }; lobby[i] = m } else { lobby.insert(m, at: 0) }
            broadcastLobby()
        } else if role == .client {
            if let l = lastHello, l.name == me.name, l.look == me.look, l.ready == me.ready, l.character == me.character, l.role == me.role { return }
            sendHello()
        }
    }

    // MARK: - Game start

    private func begin(_ s: StartInfo, localSlot: Int, role newRole: Role) {
        if Mall.shared.kind != s.map { Mall.use(s.map) }   // switch maps before anything reads Mall.shared
        var newSim: Simulation?
        if newRole == .host || newRole == .solo {
            let sim = Simulation(mall: mall, start: s)
            // launch flags -spawn / -look place my guard in the host sim too (else the first frame snaps the mover back to the
            // office spawn: "the host disagrees by a lot"), so -skip also runs with the guard there
            if let p = DevArgs.floats("-spawn"), p.count >= 3, let g = sim.world.guardChar(slot: localSlot) {
                g.pos = V3(p[0], p[1], p[2]); g.vel = .zero; g.level = Mall.levelOf(y: p[1])
                if let l = DevArgs.floats("-look"), l.count >= 2 { g.yaw = l[0]; g.pitch = l[1] }
            }
            for k in DevArgs.list("-incident") {
                if let kind = IncKind.allCases.first(where: { "\($0)" == k }) { Incidents.start(sim.world, kind: kind) }
            }
            if let skip = DevArgs.float("-skip") {
                var t: Float = 0
                while t < skip { sim.tick(dt: 1 / Tune.tickRate, inputs: [:], actions: []); _ = sim.takeEvents(); t += 1 / Tune.tickRate }
            }
            newSim = sim
        }
        let r = GameRenderer(mall: mall, players: s.players, localSlot: localSlot, quality: DeviceTier.quality)

        frameLock.lock()
        role = newRole
        start = s
        sim = newSim
        renderer = r
        playersRT = s.players
        resetForNewShift()
        let sp = mall.guardSpawns[localSlot % mall.guardSpawns.count]
        mover = Mover(pos: sp.pos, level: sp.level)
        yaw = sp.yaw
        pitch = 0
        if let p = DevArgs.floats("-spawn"), p.count >= 3 { mover.pos = V3(p[0], p[1], p[2]); mover.level = Mall.levelOf(y: p[1]) }
        if let l = DevArgs.floats("-look"), l.count >= 2 { yaw = l[0]; pitch = l[1] }
        local = LocalView()
        local.slot = localSlot
        snapsSeen = 0
        seedPlan.reset()
        lastTime = 0
        clientInputs.removeAll()
        hudRT = HUDState()
        mode = .walk
        frameLock.unlock()

        gameBox.clear()
        cmdBox.clear()
        badFromHost.value = 0
        seedCache.reset()
        NetLog.say("\(newRole) begins shift \(s.shift) on \(s.map), I am slot \(localSlot): " + NetLog.roster(s.players))
        inMatch = true
        shiftNumber = s.shift
        paused = false
        report = nil
        connectionMessage = nil
        screen = .game
    }

    /// Clears per-shift loop state (caller holds frameLock).
    private func resetForNewShift() {
        acc = 0; sendT = 0; inputT = 0; pingT = 0
        cur = WorldSnapshot(); prev = WorldSnapshot(); haveCur = false
        buf.clear(); clockInit = false; clock = 0
        pendingEvents.removeAll(); heldEvents.removeAll(); recent.removeAll(); actions.removeAll()
        reportShown = false
        awaitNewShift = false
        taserAmmo = Tune.taserAmmo; taserT = 0
        shake = 0
        vehFollow.reset(); lastMove = .none; lastMoveTime = -99; fear = 0
        input.clearHeld()
        vs = nil; drivingId = 0
        mode = .walk
        local.guide = []; local.guideTarget = nil
    }

    // MARK: - Game loop (SceneKit render thread)

    func renderer(_ r: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let perfT0 = PerfLog.on ? CACurrentMediaTime() : 0
        defer { if PerfLog.on { PerfLog.addCPU(CACurrentMediaTime() - perfT0) } }
        frameLock.lock()
        defer { frameLock.unlock() }
        guard loopOn.value, let renderer = renderer, start != nil else { return }
        let host = role == .host || role == .solo
        let dt: Float = lastTime == 0 ? 1 / 60 : Float(min(0.1, max(0.0005, time - lastTime)))
        lastTime = time
        let inp = input.take()
        let isPaused = pausedBox.value
        let cfg = settingsBox.value

        // commands from the main thread
        for c in cmdBox.drain() { run(c) }
        // network inbox
        for m in gameBox.drain() {
            switch m {
            case .input(let i):
                if host, Int32(bitPattern: i.seq &- (clientInputs[Int(i.slot)]?.seq ?? i.seq &- 1)) > 0 { clientInputs[Int(i.slot)] = i }
            case .action(let a):
                if host && !isPaused { actions.append(a) }
            case .snapshot(let s):
                if !host { accept(s) }
            case .events(let es):
                if !host { for e in es { heldEvents.append((time + Tune.interpDelay, e)) } }
            case .pong(_, let t):
                rtt = rtt * 0.7 + max(0, CACurrentMediaTime() - t) * 0.3
            }
        }
        if isPaused { return }

        // look
        let sens = Tune.lookSensitivity * cfg.lookSensitivity
        yaw = wrapAngle(yaw - inp.look.x * sens)
        pitch = clampf(pitch - inp.look.y * sens * (cfg.invertY ? -1 : 1), -Tune.pitchLimit, Tune.pitchLimit)

        // authoritative state as of now
        let auth: WorldSnapshot? = host ? (haveCur ? cur : nil) : buf.latest
        let slot = local.slot
        let authMe = auth?.guardChar(slot: slot)
        let isBot = playersRT.first { $0.slot == slot }?.bot ?? false
        let escStopped = auth?.escStopped ?? 0

        // movement mode
        var newMode: Mode = .walk
        var driven: VehSnap? = nil
        if isBot { newMode = .follow } else if let m = authMe {
            if m.pose == .stand { newMode = .walk }
            else if m.pose == .ride, let v = auth?.veh(m.veh), v.driver == m.id { newMode = .drive; driven = v }
            else { newMode = .follow }
        }
        if newMode != mode {
            if newMode == .drive, let v = driven {
                vs = VehicleState(kind: v.kind, pos: v.pos, yaw: v.yaw, speed: v.speed, steer: v.steer, level: Int(v.level))
                drivingId = v.id
            } else { vs = nil; drivingId = 0 }
            if newMode == .walk, let m = authMe {
                mover = Mover(pos: m.pos, vel: m.vel, level: Int(m.level), esc: Int(m.esc))
            }
            mode = newMode
        } else if mode == .drive, let v = driven, v.id != drivingId {
            vs = VehicleState(kind: v.kind, pos: v.pos, yaw: v.yaw, speed: v.speed, steer: v.steer, level: Int(v.level))
            drivingId = v.id
        }

        // button presses → actions
        var jump = false
        let holding = (authMe?.hold ?? 0) != 0
        let myInfo = playersRT.first { $0.slot == slot }
        for p in inp.presses {
            switch p.kind {
            case .jump:
                jump = true
            case .context where !p.explicit:
                if let d = auth, var cm = authMe {
                    cm.pos = mover.pos
                    if let c = ContextFinder.find(snap: d, mall: mall, me: cm, eye: mover.pos + V3(0, Tune.eyeHeight, 0), yaw: yaw, pitch: pitch) {
                        emit(InputPress(kind: .context, ctx: c.kind, target: c.target, explicit: true), host: host, time: time)
                    }
                }
            case .taser:
                if taserAmmo > 0 { taserAmmo -= 1; if taserAmmo == 0 { taserT = Tune.taserReload } }
                emit(p, host: host, time: time)
            default:
                emit(p, host: host, time: time)
            }
        }
        if jump && holding { emit(InputPress(kind: .suplex), host: host, time: time); jump = false }
        if taserT > 0 { taserT -= dt; if taserT <= 0 { taserAmmo = Tune.taserAmmo } }

        // local movement
        switch mode {
        case .walk where !isBot:
            // analog speed from the stick (walk 1.6 / jog 3.6 / sprint 6.4, newbie +12%): Core/RolePerks.swift
            let wish = MoveSpeed.wish(stick: inp.move, sprint: inp.sprint, role: myInfo?.role ?? .newbie, yaw: yaw)
            Locomotion.step(&mover, wish: wish, jump: jump, dt: dt, mall: mall, escStopped: escStopped)
            // the host disagrees by a lot (teleport, respawn, shove): trust it
            if let m = authMe, simd_length(mover.pos - m.pos) > 2 + simd_length(mover.vel) * 0.3 {
                mover = Mover(pos: m.pos, vel: m.vel, level: Int(m.level), esc: Int(m.esc))
            }
        case .drive:
            if var v = vs {
                VehInput.drive(&v, yaw: &yaw, frame: inp, dt: dt, mall: mall, escStopped: escStopped)   // pedals, handbrake, view turns with the car
                vs = v
                mover.pos = v.pos; mover.level = v.level; mover.esc = v.esc; mover.grounded = v.grounded
                mover.vel = fwd(v.yaw) * v.speed
            }
        default:
            if let m = authMe {
                mover.pos = m.pos; mover.vel = m.vel; mover.level = Int(m.level); mover.esc = Int(m.esc)
                if isBot { yaw = m.yaw; pitch = m.pitch }
            }
        }

        // this phone's input for the host
        var pin = PlayerInput()
        pin.slot = UInt8(slot); pin.seq = inputSeq
        pin.pos = mover.pos; pin.vel = mover.vel; pin.yaw = yaw; pin.pitch = pitch
        pin.level = UInt8(clamping: mover.level); pin.esc = Int8(clamping: mover.esc)
        pin.move = inp.move; pin.sprint = inp.sprint; pin.grounded = mover.grounded
        pin.held = inp.held
        if mode == .drive, let v = vs {
            pin.veh = drivingId; pin.vehPos = v.pos; pin.vehYaw = v.yaw; pin.vehSpeed = v.speed; pin.vehSteer = v.steer
        }

        var events: [GameEvent] = []
        var disp = WorldSnapshot()
        var haveDisp = false

        if host, let sim = sim {
            // fixed-step simulation
            acc += dt
            let step = 1 / Tune.tickRate
            let sendEvery = 1 / Tune.snapshotRate - 0.001
            var n = 0
            var inputs = clientInputs
            if !isBot { inputs[slot] = pin }
            let clients = transport?.connectedPeers ?? []
            let simT0 = PerfLog.on ? CACurrentMediaTime() : 0
            defer { if PerfLog.on { PerfLog.addSec(0, CACurrentMediaTime() - simT0) } }
            while acc >= step && n < 4 {
                sim.tick(dt: step, inputs: inputs, actions: actions)
                actions.removeAll(keepingCapacity: true)
                let ev = sim.takeEvents()
                events += ev
                acc -= step
                n += 1
                prev = haveCur ? cur : sim.snapshot()
                cur = sim.snapshot()
                haveCur = true
                if !clients.isEmpty {
                    pendingEvents += ev
                    sendT += step
                    if sendT >= sendEvery {
                        sendT = max(0, sendT - 1 / Tune.snapshotRate)
                        sendWorld(to: clients)
                    }
                }
            }
            if n == 4 { acc = 0 }
            if !haveCur { cur = sim.snapshot(); prev = cur; haveCur = true }
            disp = SnapInterp.blend(prev, cur, t: saturate(acc / step))
            haveDisp = true
        } else if !host {
            // client: send input + keep the interpolation clock in step with the host
            inputT += dt
            if inputT >= 1 / Tune.inputRate, let t = transport, let h = hostPeer {
                inputT = 0
                inputSeq &+= 1
                pin.seq = inputSeq
                t.send(Codec.encode(.input(pin)), to: [h], reliable: false)
            }
            pingT += dt
            if pingT > 2, let t = transport, let h = hostPeer {
                pingT = 0
                t.send(Codec.encode(.ping(0, CACurrentMediaTime())), to: [h], reliable: false)
            }
            if let l = buf.latest {
                let delay = Tune.interpDelay + min(0.12, max(0, rtt * 0.5 - 0.03))
                let target = l.time - delay
                if !clockInit { clock = target; clockInit = true } else {
                    clock += Double(dt)
                    let err = target - clock
                    if abs(err) > 0.5 { clock = target } else { clock += err * Double(min(1, dt * 4)) }
                }
                if let s = buf.sample(at: clock) { disp = s; haveDisp = true }
            }
            // events whose time has come
            if !heldEvents.isEmpty {
                var keep = 0
                for i in 0..<heldEvents.count {
                    if heldEvents[i].at <= time { events.append(heldEvents[i].e) } else { heldEvents[keep] = heldEvents[i]; keep += 1 }
                }
                heldEvents.removeLast(heldEvents.count - keep)
            }
        }
        guard haveDisp else { return }
        if mall.lockedExits != disp.team.exitsLocked { mall.lockedExits = disp.team.exitsLocked }   // LOCKUP shutters
        if mode == .follow { vehFollow.apply(&disp, myId: authMe?.id ?? 0, dt: dt) }   // passengers

        // put this phone's own (predicted) guard + vehicle into what the renderer sees
        var dispMe: CharSnap?
        if let i = disp.chars.firstIndex(where: { $0.arch == .officer && Int($0.slot) == slot }) {
            if mode == .walk || mode == .drive {
                disp.chars[i].pos = mover.pos
                disp.chars[i].vel = mover.vel
                disp.chars[i].yaw = yaw
                disp.chars[i].pitch = pitch
                disp.chars[i].level = UInt8(clamping: mover.level)
            }
            dispMe = disp.chars[i]
        }
        if mode == .drive, let v = vs, let j = disp.vehs.firstIndex(where: { $0.id == drivingId }) {
            VehFollow.carry(&disp, j: j, to: v.pos, yaw: v.yaw, myId: authMe?.id ?? 0)   // my seat + riders ride my predicted car
            disp.vehs[j].pos = v.pos; disp.vehs[j].yaw = v.yaw; disp.vehs[j].speed = v.speed; disp.vehs[j].steer = v.steer
            disp.vehs[j].level = UInt8(clamping: v.level)
        }

        // local view
        if let myId = authMe?.id {
            for e in events where e.a == myId || e.b == myId {
                let mineA = e.a == myId
                switch e.kind {
                case .knockdown: if mineA { shake = 1 }
                case .tased, .runOver, .crash: shake = 1
                case .land: if mineA && e.value > 150 { shake = 1 }
                case .punch, .slap, .tackleHit: if !mineA { shake = max(shake, 0.6) }
                // hits (Events.swift: a = attacker / top / shooter, b = victim / bottom)
                case .strike:
                    let res = StrikeResult(rawValue: UInt8(truncatingIfNeeded: e.value >> 8)) ?? .hit
                    if !mineA { shake = max(shake, res == .knockout ? 1 : res == .blocked ? 0.3 : res == .parried ? 0.2 : 0.6) }
                    else if e.b != 0 && (res == .hit || res == .knockout) { shake = max(shake, 0.18) }
                case .groundPound: if !mineA { shake = max(shake, 0.6) }
                case .takedown, .reversal: shake = max(shake, 0.5)
                case .faceplant: if mineA { shake = max(shake, 0.8) }
                case .driveStun: if !mineA { shake = max(shake, 0.8) }
                case .gunshot: shake = max(shake, mineA ? 0.22 : 1)
                case .monsterGrab, .monsterThrow: if !mineA { shake = 1 }
                default: break
                }
            }
        }
        shake = max(0, shake - dt * 3)
        // a passenger's view turns with the patrol car (+ the look pad's offset), like the driver's
        // (VehInput.drive); from the displayed (interpolated) car, so it turns smoothly, and the aim follows the view
        if mode == .follow && !isBot, let m = dispMe, m.pose == .ride, let v = disp.veh(m.veh), v.kind == .patrolCar, v.yaw.isFinite {
            if rideVeh == v.id { yaw = wrapAngle(yaw + wrapAngle(v.yaw - rideYaw)) }
            rideVeh = v.id
            rideYaw = v.yaw
        } else { rideVeh = 0 }
        local.charId = authMe?.id ?? 0
        local.yaw = yaw
        local.pitch = pitch
        local.pose = authMe?.pose ?? .stand
        local.poseT = authMe?.poseT ?? 0
        local.act = authMe?.act ?? .none
        local.veh = authMe?.veh ?? 0
        local.holding = authMe?.hold ?? 0
        local.taserAmmo = taserAmmo
        local.shake = shake
        if mode == .follow, let d = dispMe {
            local.pos = d.pos; local.level = Int(d.level); local.speed = d.speed; local.grounded = true
        } else {
            local.pos = mover.pos; local.level = mover.level
            local.speed = mode == .drive ? abs(vs?.speed ?? 0) : simd_length(V2(mover.vel.x, mover.vel.z))
            local.grounded = mover.grounded
        }
        // ragdoll / held / tased, and grapples on the floor or underneath = chase cam, unless the head-bone
        // camera handles them (CharCam.headCameraHandlesGround): Core/NetFirstPerson.swift
        local.firstPerson = FirstPersonRule.wanted(local.pose)
        local.guide = hudRT.guide
        local.guideTarget = hudRT.guideTarget
        // character, role, weapon
        local.character = myInfo?.character ?? .terry
        local.role = myInfo?.role ?? .newbie
        let gear = slot >= 0 && slot < disp.gear.count ? disp.gear[slot] : GuardGear()
        local.gear = gear
        local.weapon = gear.weapon
        local.partner = authMe?.partner ?? 0
        local.seat = -1
        if let m = authMe, m.veh != 0, let v = disp.veh(m.veh) {
            if v.driver == m.id { local.seat = 0 } else if let i = v.riders.firstIndex(of: m.id) { local.seat = i + 1 }
        }
        local.chaseCam = chaseCamBox.value
        let fearNow = Fear.level(snap: disp, pos: local.pos, level: local.level)
        fear += (fearNow - fear) * min(1, dt * (fearNow > fear ? 3 : 0.8))
        local.fear = fear
        local.blocking = inp.held.contains(.block)
        local.steer = inp.steer ?? inp.move.x
        local.pedals = inp.held.intersection([.gas, .brake, .handbrake])
        local.lastMove = lastMove
        local.moveAge = Float(min(99, max(0, time - lastMoveTime)))
        local.sprinting = inp.sprint || simd_length(inp.move) >= Tune.moveSprintAt
        local.stick = inp.move

        renderer.settings = cfg             // graphics / FOV / night brightness / FPS overlay, live
        let rT0 = PerfLog.on ? CACurrentMediaTime() : 0
        renderer.update(snap: disp, events: events, local: local, dt: dt, time: time)
        let aT0 = PerfLog.on ? CACurrentMediaTime() : 0
        if PerfLog.on { PerfLog.addSec(1, aT0 - rT0) }
        AudioManager.shared.handle(events, snap: disp, local: local)
        AudioManager.shared.update(snap: disp, local: local, dt: dt)
        if PerfLog.on { PerfLog.addSec(2, CACurrentMediaTime() - aT0) }

        // HUD
        recent += events
        if recent.count > 80 { recent.removeFirst(recent.count - 80) }
        hudT += dt
        if hudT > 1 / 15 {
            hudT = 0
            let h = HUDBuilder.build(snap: disp, local: local, players: playersRT, recent: recent,
                                     selected: selectedIncident, prev: hudRT, mall: mall, dt: 1 / 15)
            recent.removeAll(keepingCapacity: true)
            hudRT = h
            DispatchQueue.main.async { self.hud = h }
        }

        // shift flow
        if let a = auth, !reportShown, a.team.phase == .report || a.team.phase == .fired {
            reportShown = true
            let rep = ShiftReport(team: a.team, stats: a.stats, players: playersRT)
            let fired = a.team.phase == .fired
            DispatchQueue.main.async {
                self.report = rep
                self.paused = false
                self.screen = fired ? .fired : .report
            }
        }
    }

    // MARK: - Loop helpers (frameLock held)

    private func run(_ c: Cmd) {
        switch c {
        case .botify(let slot):
            clientInputs[slot] = nil
            if let i = playersRT.firstIndex(where: { $0.slot == slot }) { playersRT[i].bot = true }
            if let sim = sim {
                if let i = sim.world.players.firstIndex(where: { $0.slot == slot }) { sim.world.players[i].bot = true }
                sim.world.guardChar(slot: slot)?.flags.insert(.bot)
            }
        case .players(let ps):
            playersRT = ps
        case .newShift:
            resetForNewShift()
            awaitNewShift = true
            let sp = mall.guardSpawns[local.slot % mall.guardSpawns.count]
            mover = Mover(pos: sp.pos, level: sp.level)
            yaw = sp.yaw; pitch = 0
        }
    }

    private func accept(_ s: WorldSnapshot) {
        snapsSeen += 1
        if snapsSeen == 200 { NetLog.say("client: 200 snapshots in (\(s.chars.count) chars, phase \(s.team.phase), clock \(Int(s.team.clock)))") }
        if awaitNewShift {
            guard s.team.phase != .report && s.team.phase != .fired else { return }
            awaitNewShift = false
            buf.clear(); clockInit = false
        }
        buf.add(s)
    }

    /// Queue a button press: the host's own go straight to the sim, a client's go to the host (reliable).
    private func emit(_ p: InputPress, host: Bool, time: Double) {
        actionSeq &+= 1
        var a = PlayerAction()
        a.slot = UInt8(local.slot); a.seq = actionSeq; a.kind = p.kind; a.ctx = p.ctx; a.target = p.target; a.arg = p.arg
        a.eye = mover.pos + V3(0, Tune.eyeHeight, 0); a.yaw = yaw; a.pitch = pitch
        if host { actions.append(a) }
        else if let t = transport, let h = hostPeer { t.send(Codec.encode(.action(a)), to: [h], reliable: true) }
        renderer?.cue(p.kind)
        local.armsCue = p.kind
        local.armsCueSeq &+= 1
        if p.kind == .move {
            let m = MoveKind(rawValue: UInt8(truncatingIfNeeded: p.arg)) ?? .none
            local.moveCue = m
            lastMove = m
            lastMoveTime = time
        }
    }

    /// Host: snapshot (unreliable) + pending events (reliable) to every connected client.
    private func sendWorld(to clients: [MCPeerID]) {
        guard let t = transport else { pendingEvents.removeAll(); return }
        if !pendingEvents.isEmpty {
            var i = 0
            while i < pendingEvents.count {
                let end = min(i + 120, pendingEvents.count)
                t.send(Codec.encode(.events(Array(pendingEvents[i..<end]))), to: clients, reliable: true)
                i = end
            }
            pendingEvents.removeAll(keepingCapacity: true)
        }
        seedPlan.plan(cur)
        t.send(Codec.encodeSnapshot(cur, seedMask: seedPlan.mask), to: clients, reliable: false)
    }
}

/// Player settings (persisted).
struct GameSettings: Codable, Equatable {
    var lookSensitivity: Float = 1.0    // multiplier on Tune.lookSensitivity
    var invertY = false
    var musicVolume: Float = 0.7
    var sfxVolume: Float = 1.0
    var showTips = true
    // GRAPHICS 0 AUTO / 1 SMOOTH / 2 PRETTY, SHOW FPS, NIGHT BRIGHTNESS (exposure added at night
    // only), FIELD OF VIEW (vertical degrees). The renderer reads them live (GameRenderer.settings, every frame).
    var graphics = 0
    var showFPS = false
    var nightBrightness: Float = 0.2
    var fov: Float = 66
    init() {}
    /// Missing keys keep their defaults (settings saved by an older build still load).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GameSettings()
        lookSensitivity = try c.decodeIfPresent(Float.self, forKey: .lookSensitivity) ?? d.lookSensitivity
        invertY = try c.decodeIfPresent(Bool.self, forKey: .invertY) ?? d.invertY
        musicVolume = try c.decodeIfPresent(Float.self, forKey: .musicVolume) ?? d.musicVolume
        sfxVolume = try c.decodeIfPresent(Float.self, forKey: .sfxVolume) ?? d.sfxVolume
        showTips = try c.decodeIfPresent(Bool.self, forKey: .showTips) ?? d.showTips
        graphics = try c.decodeIfPresent(Int.self, forKey: .graphics) ?? d.graphics
        showFPS = try c.decodeIfPresent(Bool.self, forKey: .showFPS) ?? d.showFPS
        nightBrightness = try c.decodeIfPresent(Float.self, forKey: .nightBrightness) ?? d.nightBrightness
        fov = try c.decodeIfPresent(Float.self, forKey: .fov) ?? d.fov
    }
    static func load() -> GameSettings {
        guard let d = UserDefaults.standard.data(forKey: "settings"), let s = try? JSONDecoder().decode(GameSettings.self, from: d) else { return GameSettings() }
        return s
    }
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "settings") } }
}

/// SwiftUI host for the SCNView. The session is the SceneKit delegate (game loop).
struct GameSceneView: UIViewRepresentable {
    let session: GameSession
    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero, options: nil)
        session.renderer?.configure(v)
        v.delegate = session
        return v
    }
    func updateUIView(_ v: SCNView, context: Context) {}
}
