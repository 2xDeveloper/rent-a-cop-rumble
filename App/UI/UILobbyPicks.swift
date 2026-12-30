import SwiftUI
import SceneKit
import simd

// Lobby + customize picks: the 4-card character select (TINY TERRY / LUKE WARM / DEPUTY DEB / SGT. NACHO) with ONE shared 3D
// stage behind the cards (CharacterNode(..., character:): the skinned models when they are installed, else the procedural
// guard), the role chips (SUPERVISOR / DETECTIVE / NEWBIE, max 1 + 1), taken picks greyed out.
// My picks are read from MY LOBBY ENTRY (what the host validated), not from `session.me`.

enum UIRoles {
    static func color(_ r: GuardRole) -> Color {
        switch r {
        case .supervisor: return UI.gold
        case .detective: return Color(hex: 0x8C6CFF)
        case .newbie: return Color(hex: 0x5BE08E)
        }
    }
    static func text(_ r: GuardRole) -> Color { r == .detective ? .white : Color(hex: 0x0A1224) }
    static func icon(_ r: GuardRole) -> String {
        switch r {
        case .supervisor: return "star.fill"
        case .detective: return "magnifyingglass"
        case .newbie: return "graduationcap.fill"
        }
    }
    static func blurb(_ r: GuardRole) -> String {
        let s = Lines.text("hud.role.\(r)")
        return s.isEmpty ? RolePerks.blurb(r) : s
    }
    /// Order on screen (the boss first).
    static let order: [GuardRole] = [.supervisor, .detective, .newbie]
}

enum CharLooks {
    /// Procedural fallback look per playable guard (close to the skinned models: big bald bearded Tiny Terry, tall messy
    /// blond Luke Warm, Deputy Deb with her dark bun, bald mustached Sgt. Nacho with aviators). Picking a character also
    /// sets my Look so the fallback matches in game.
    static func look(_ c: GuardCharacter) -> Look {
        var l = Look()
        l.top = TopStyle.uniform.rawValue
        l.hat = HatStyle.none.rawValue
        switch c {
        case .terry:
            l.skin = 2; l.hair = HairStyle.bald.rawValue; l.hairColor = 0; l.facial = FacialHair.beard.rawValue
            l.body = BodyType.buff.rawValue; l.height = 4; l.eyes = EyeStyle.normal.rawValue
        case .luke:
            l.skin = 1; l.hair = HairStyle.spiky.rawValue; l.hairColor = 3; l.facial = FacialHair.stubble.rawValue
            l.body = BodyType.average.rawValue; l.height = 3; l.eyes = EyeStyle.sleepy.rawValue
        case .deb:
            l.skin = 3; l.hair = HairStyle.bun.rawValue; l.hairColor = 0; l.facial = FacialHair.none.rawValue
            l.body = BodyType.skinny.rawValue; l.height = 1; l.eyes = EyeStyle.normal.rawValue
        case .nacho:
            l.skin = 3; l.hair = HairStyle.bald.rawValue; l.hairColor = 6; l.facial = FacialHair.mustache.rawValue
            l.body = BodyType.chunky.rawValue; l.height = 4; l.eyes = EyeStyle.sleepy.rawValue; l.glasses = GlassesStyle.aviators.rawValue
        }
        return l
    }
    static func blurb(_ c: GuardCharacter) -> String {
        let s = Lines.text("hud.char.\(c)")
        if !s.isEmpty { return s }
        switch c {
        case .terry: return "Six foot six. Gentle. Mostly."
        case .luke: return "Zero urgency. Great hair."
        case .deb: return "Sees everything."
        case .nacho: return "28 years. No promotions."
        }
    }
    static func color(_ c: GuardCharacter) -> Color {
        switch c {
        case .terry: return Color(hex: 0x2F80ED)
        case .luke: return Color(hex: 0xE5383B)
        case .deb: return Color(hex: 0x3DDC84)
        case .nacho: return UI.gold
        }
    }
}

/// My picks as the host validated them, the taken picks, and picking.
enum LobbyPicks {
    /// My lobby entry (host: slot 0; client: my slot) or `me` when I'm not in a lobby (solo / customize).
    static func mine(_ s: GameSession) -> PlayerInfo {
        guard s.screen == .lobby, !s.lobby.isEmpty else { return s.me }
        if s.isHost { return s.lobby.first { $0.slot == 0 } ?? s.me }
        return s.lobby.first { $0.slot == s.me.slot && !$0.bot } ?? s.me
    }
    /// Who else holds this character (name), if anyone.
    static func holder(_ s: GameSession, _ c: GuardCharacter) -> String? {
        guard s.screen == .lobby else { return nil }
        let my = mine(s).slot
        return s.lobby.first { $0.slot != my && $0.character == c }?.name
    }
    static func roleTaken(_ s: GameSession, _ r: GuardRole) -> Bool {
        guard s.screen == .lobby, r != .newbie else { return false }
        let my = mine(s).slot
        return s.lobby.filter { $0.slot != my && $0.role == r }.count >= RolePerks.maxCount(r)
    }
    static func pick(_ s: GameSession, _ c: GuardCharacter) {
        s.me.look = CharLooks.look(c)
        s.pickCharacter(c)
    }
}

// MARK: - 3D stage (one SCNView behind the 4 cards)

final class CharStageCoordinator: NSObject, SCNSceneRendererDelegate {
    let scene = SCNScene()
    let camera = SCNNode()
    private let lock = NSLock()
    private var size = CGSize(width: 400, height: 180)
    private var selected: GuardCharacter? = nil
    private var dim: Set<GuardCharacter> = []
    private var nodes: [CharacterNode] = []
    private var spin: [Float] = [0, 0, 0, 0]
    private var lastTime: TimeInterval = 0
    let count: Int
    let only: GuardCharacter?
    private static let vfov: Float = 22
    private static let bottomY: Float = -0.42
    private static let topY: Float = 2.02

    init(only: GuardCharacter? = nil) {
        self.only = only
        count = only == nil ? GuardCharacter.allCases.count : 1
        super.init()
        scene.background.contents = UIColor.clear
        scene.lightingEnvironment.contents = CharStageCoordinator.envImage()
        scene.lightingEnvironment.intensity = 1.35
        let cam = SCNCamera()
        cam.fieldOfView = CGFloat(CharStageCoordinator.vfov)
        cam.zNear = 0.1
        cam.zFar = 50
        camera.camera = cam
        let hh = (CharStageCoordinator.topY - CharStageCoordinator.bottomY) / 2
        let d = hh / tan(CharStageCoordinator.vfov * .pi / 360)
        let cy = (CharStageCoordinator.topY + CharStageCoordinator.bottomY) / 2
        camera.simdPosition = V3(0, cy, d)
        camera.simdOrientation = simd_quatf(angle: 0, axis: V3(0, 1, 0))
        scene.rootNode.addChildNode(camera)

        let key = SCNLight(); key.type = .directional; key.intensity = 1250
        let keyNode = SCNNode(); keyNode.light = key; keyNode.eulerAngles = SCNVector3(-0.55, 0.6, 0)
        scene.rootNode.addChildNode(keyNode)
        let rim = SCNLight(); rim.type = .directional; rim.intensity = 650; rim.color = UIColor(red: 1, green: 0.8, blue: 0.45, alpha: 1)
        let rimNode = SCNNode(); rimNode.light = rim; rimNode.eulerAngles = SCNVector3(-0.3, .pi * 0.85, 0)
        scene.rootNode.addChildNode(rimNode)
        let fill = SCNLight(); fill.type = .ambient; fill.intensity = 260; fill.color = UIColor(red: 0.6, green: 0.7, blue: 1, alpha: 1)
        let fillNode = SCNNode(); fillNode.light = fill
        scene.rootNode.addChildNode(fillNode)

        let chars = only.map { [$0] } ?? GuardCharacter.allCases
        for c in chars {
            var s = CharSnap()
            s.id = CharID(c.rawValue) + 1; s.arch = .officer; s.slot = Int8(c.rawValue)
            let n = CharacterNode(snap: s, look: CharLooks.look(c), name: nil, slotColor: nil, quality: .high, character: c)
            n.setFirstPersonHidden(false)
            scene.rootNode.addChildNode(n)
            nodes.append(n)
            // little gold-rimmed stage disc under each one
            let disc = SCNCylinder(radius: 0.5, height: 0.04)
            let m = SCNMaterial(); m.lightingModel = .physicallyBased
            m.diffuse.contents = UIColor(red: 0.07, green: 0.11, blue: 0.22, alpha: 1); m.roughness.contents = 0.4; m.metalness.contents = 0.2
            disc.firstMaterial = m
            let dn = SCNNode(geometry: disc); dn.name = "disc\(c.rawValue)"; dn.position = SCNVector3(0, -0.02, 0)
            let ring = SCNTorus(ringRadius: 0.5, pipeRadius: 0.018)
            let gm = SCNMaterial(); gm.lightingModel = .physicallyBased
            gm.diffuse.contents = UIColor(red: 1, green: 0.77, blue: 0.24, alpha: 1); gm.metalness.contents = 0.9; gm.roughness.contents = 0.25
            ring.firstMaterial = gm
            dn.addChildNode(SCNNode(geometry: ring))
            scene.rootNode.addChildNode(dn)
        }
    }

    static func envImage() -> UIImage {
        let size = CGSize(width: 64, height: 32)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            let cols = [UIColor(red: 0.80, green: 0.87, blue: 1, alpha: 1).cgColor, UIColor(red: 0.55, green: 0.6, blue: 0.7, alpha: 1).cgColor,
                        UIColor(red: 0.2, green: 0.2, blue: 0.26, alpha: 1).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: cs, colors: cols, locations: [0, 0.5, 1]) {
                ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
        }
    }

    func set(size s: CGSize) { lock.lock(); size = s; lock.unlock() }
    func set(selected c: GuardCharacter?, dim d: Set<GuardCharacter>) { lock.lock(); selected = c; dim = d; lock.unlock() }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        lock.lock(); let sz = size; let sel = selected; let dm = dim; lock.unlock()
        let dt = lastTime == 0 ? Float(1.0 / 60) : Float(min(0.1, time - lastTime))
        lastTime = time
        let hh = (CharStageCoordinator.topY - CharStageCoordinator.bottomY) / 2
        let w = Float(max(1, sz.width)), h = Float(max(1, sz.height))
        let chars = only.map { [$0] } ?? GuardCharacter.allCases
        for (i, c) in chars.enumerated() where i < nodes.count {
            // card centers: the stage is split into `count` equal cards
            let sx = w * (Float(i) + 0.5) / Float(count)
            let x = (sx - w / 2) / (h / 2) * hh
            // selected: a full turntable; the rest face you and sway
            let on = sel == c || only != nil
            spin[i] += dt * (on ? 1.1 : 0)
            let face: Float = .pi + (on ? spin[i] : sin(Float(time) * 0.6 + Float(i) * 1.7) * 0.35)
            var s = CharSnap()
            s.id = CharID(c.rawValue) + 1; s.arch = .officer; s.slot = Int8(c.rawValue)
            s.pos = V3(x, 0, 0)
            s.yaw = face
            s.pose = .stand
            let n = nodes[i]
            n.apply(s, dt: dt, time: time)
            n.opacity = dm.contains(c) ? 0.35 : 1
            if let disc = scene.rootNode.childNode(withName: "disc\(c.rawValue)", recursively: false) {
                disc.simdPosition = V3(x, -0.02, 0)
            }
        }
    }
}

final class CharStageView: SCNView {
    weak var coord: CharStageCoordinator?
    override func layoutSubviews() {
        super.layoutSubviews()
        coord?.set(size: bounds.size)
    }
}

struct CharStage: UIViewRepresentable {
    var selected: GuardCharacter?
    var dim: Set<GuardCharacter> = []
    var only: GuardCharacter? = nil

    func makeCoordinator() -> CharStageCoordinator { CharStageCoordinator(only: only) }

    func makeUIView(context: Context) -> CharStageView {
        let v = CharStageView(frame: .zero, options: nil)
        let c = context.coordinator
        v.coord = c
        v.scene = c.scene
        v.pointOfView = c.camera
        v.delegate = c
        v.antialiasingMode = .multisampling4X
        v.isPlaying = true
        v.rendersContinuously = true
        v.preferredFramesPerSecond = 30
        v.backgroundColor = .clear
        v.isOpaque = false
        v.isUserInteractionEnabled = false
        c.set(selected: selected, dim: dim)
        return v
    }

    func updateUIView(_ v: CharStageView, context: Context) {
        context.coordinator.set(selected: selected, dim: dim)
        context.coordinator.set(size: v.bounds.size)
    }
}

// MARK: - Cards + role chips

/// The 4 guards side by side over one 3D stage. Taken ones are greyed with who has them.
struct CharacterPicker: View {
    @EnvironmentObject var session: GameSession
    var height: CGFloat = 190

    var body: some View {
        let mine = LobbyPicks.mine(session)
        let all = GuardCharacter.allCases
        let taken = Set(all.filter { LobbyPicks.holder(session, $0) != nil })
        ZStack {
            HStack(spacing: 8) {
                ForEach(all, id: \.self) { c in cardBack(c, selected: mine.character == c) }
            }
            CharStage(selected: mine.character, dim: taken)
                .allowsHitTesting(false)
            HStack(spacing: 8) {
                ForEach(all, id: \.self) { c in cardFront(c, selected: mine.character == c, holder: LobbyPicks.holder(session, c)) }
            }
        }
        .frame(height: height)
    }

    private func cardBack(_ c: GuardCharacter, selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(LinearGradient(colors: [selected ? Color(hex: 0x2E4A8C) : Color(hex: 0x1B2D58), Color(hex: 0x0B1430)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .top) {
                Rectangle().fill(CharLooks.color(c).opacity(selected ? 0.9 : 0.45)).frame(height: 5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .frame(maxWidth: .infinity)
    }

    private func cardFront(_ c: GuardCharacter, selected: Bool, holder: String?) -> some View {
        let taken = holder != nil
        return Button {
            guard !taken else { UI.back(); return }
            UI.tap()
            LobbyPicks.pick(session, c)
        } label: {
            ZStack(alignment: .bottom) {
                if taken {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.35))
                }
                VStack(spacing: 1) {
                    Text(c.title).font(UI.font(c == .nacho ? 16 : 19, .black)).foregroundStyle(selected ? UI.gold : .white)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    if let h = holder {
                        Text("TAKEN · \(h)").font(UI.font(10, .black)).foregroundStyle(Color(hex: 0xFF8A8A)).lineLimit(1).minimumScaleFactor(0.6)
                    } else {
                        Text(CharLooks.blurb(c)).font(UI.font(10, .bold)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                .padding(.horizontal, 6).padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .background(LinearGradient(colors: [.clear, Color.black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                if selected {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 20, weight: .black)).foregroundStyle(UI.gold)
                        .background(Circle().fill(Color(hex: 0x0A1224)).padding(2))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(8)
                }
                if taken {
                    Image(systemName: "lock.fill").font(.system(size: 22, weight: .black)).foregroundStyle(.white.opacity(0.8))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // full card height for every card (a free, unselected card shrank to its label and floated mid-card)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(selected ? UI.gold : Color.white.opacity(0.16), lineWidth: selected ? 3 : 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}

/// SUPERVISOR / DETECTIVE / NEWBIE chips (max 1 supervisor + 1 detective: taken ones greyed).
struct RolePicker: View {
    @EnvironmentObject var session: GameSession

    var body: some View {
        let mine = LobbyPicks.mine(session)
        HStack(spacing: 8) {
            ForEach(UIRoles.order, id: \.self) { r in
                let on = mine.role == r
                let taken = !on && LobbyPicks.roleTaken(session, r)
                Button {
                    guard !taken else { UI.back(); return }
                    UI.tap()
                    session.pickRole(r)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: taken ? "lock.fill" : UIRoles.icon(r)).font(.system(size: 17, weight: .black))
                            .foregroundStyle(on ? UIRoles.text(r) : (taken ? .white.opacity(0.4) : UIRoles.color(r)))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(r.title).font(UI.font(15, .black)).lineLimit(1).minimumScaleFactor(0.6)
                                .foregroundStyle(on ? UIRoles.text(r) : (taken ? .white.opacity(0.45) : .white))
                            Text(taken ? "TAKEN" : UIRoles.blurb(r)).font(UI.font(9, .bold)).lineLimit(1).minimumScaleFactor(0.6)
                                .foregroundStyle(on ? UIRoles.text(r).opacity(0.8) : .white.opacity(taken ? 0.4 : 0.6))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(on ? AnyShapeStyle(LinearGradient(colors: [UIRoles.color(r), UIRoles.color(r).opacity(0.75)], startPoint: .top, endPoint: .bottom))
                                 : AnyShapeStyle(Color(hex: 0x14213D, alpha: taken ? 0.6 : 0.92))))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(on ? Color.white.opacity(0.6) : UIRoles.color(r).opacity(taken ? 0.15 : 0.45), lineWidth: on ? 2 : 1.5))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Small character + role tag for lobby rows and the pause team list.
struct CharTag: View {
    let character: GuardCharacter
    let role: GuardRole
    var body: some View {
        HStack(spacing: 5) {
            Text(character.title).font(UI.font(12, .black)).foregroundStyle(CharLooks.color(character)).lineLimit(1).fixedSize()
            RoleBadge(role: role, size: 9)
        }
    }
}
