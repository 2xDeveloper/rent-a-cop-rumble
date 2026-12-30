import Foundation

// Appearance. Guards pick theirs in the Customize screen (all guards wear the same security uniform).
// NPC looks are derived deterministically from (seed, archetype) on every phone: `Look.npc(seed:arch:)`.

enum HairStyle: UInt8, CaseIterable { case bald = 0, buzz, short, curly, afro, mohawk, ponytail, long, bun, mullet, spiky, sidePart }
enum FacialHair: UInt8, CaseIterable { case none = 0, stubble, mustache, goatee, beard, chinstrap }
enum BodyType: UInt8, CaseIterable { case skinny = 0, average, buff, chunky }
enum EyeStyle: UInt8, CaseIterable { case normal = 0, sleepy, angry, wide }
enum HatStyle: UInt8, CaseIterable { case none = 0, cap, campaign, beanie, headband }
enum GlassesStyle: UInt8, CaseIterable { case none = 0, aviators, nerd, round }
enum TopStyle: UInt8, CaseIterable { case tee = 0, hoodie, polo, buttonUp, tank, dress, suit, tracksuit, jersey, cardigan, uniform, mascotSuit, apron }
enum BottomStyle: UInt8, CaseIterable { case jeans = 0, shorts, slacks, skirt, sweats, leggings }

struct Look: Codable, Equatable {
    var skin: UInt8 = 2          // index into Look.skins
    var hair: UInt8 = 2          // HairStyle
    var hairColor: UInt8 = 0     // index into Look.hairColors
    var facial: UInt8 = 0        // FacialHair
    var body: UInt8 = 1          // BodyType
    var height: UInt8 = 2        // 0...4 → heightScale
    var eyes: UInt8 = 0          // EyeStyle
    var hat: UInt8 = 1           // HatStyle
    var glasses: UInt8 = 0       // GlassesStyle
    var top: UInt8 = 10          // TopStyle (guards: .uniform)
    var topColor: UInt8 = 0      // index into Look.cloth
    var bottom: UInt8 = 2        // BottomStyle
    var bottomColor: UInt8 = 1
    var shoeColor: UInt8 = 0

    var heightScale: Float { 0.92 + Float(min(height, 4)) * 0.04 }

    static let skins: [UInt32] = [0xFFE0C4, 0xF2C8A0, 0xE0AC7E, 0xC68A5E, 0xA86E44, 0x8A5432, 0x6B3E24, 0x4A2A18]
    static let hairColors: [UInt32] = [0x231A14, 0x4B3020, 0x7A4E2C, 0xC8A060, 0xE8D8A8, 0xA83A20, 0x9A9A9A, 0x2A55E0]
    /// Clothing palette (tops, bottoms, shoes).
    static let cloth: [UInt32] = [0x1D2A44, 0x24324F, 0x3A3A3E, 0xF2F2F2, 0xD8343A, 0x2F7DE1, 0x2FAF5A, 0xF2C230,
                                  0xF07A1A, 0x8E44C8, 0xF29CC0, 0x6B4A2E, 0xB8A27A, 0x111111, 0x7FD4D0, 0x9BBF4A]
    /// Security uniform colors.
    static let uniformShirt: UInt32 = 0x1D2A44
    static let uniformPants: UInt32 = 0x16161A

    /// A random guard look (for bots and the "shuffle" button).
    static func randomGuard(seed: UInt32) -> Look {
        var l = Look()
        l.skin = UInt8(hash32(seed &+ 1) % UInt32(skins.count))
        l.hair = UInt8(hash32(seed &+ 2) % UInt32(HairStyle.allCases.count))
        l.hairColor = UInt8(hash32(seed &+ 3) % 7)
        l.facial = UInt8(hash32(seed &+ 4) % UInt32(FacialHair.allCases.count))
        l.body = UInt8(hash32(seed &+ 5) % UInt32(BodyType.allCases.count))
        l.height = UInt8(hash32(seed &+ 6) % 5)
        l.eyes = UInt8(hash32(seed &+ 7) % UInt32(EyeStyle.allCases.count))
        l.hat = UInt8(hash32(seed &+ 8) % 3)
        l.glasses = hash32(seed &+ 9) % 4 == 0 ? 1 : 0
        l.top = TopStyle.uniform.rawValue
        return l
    }

    /// Deterministic NPC look. Same on every phone.
    static func npc(seed: UInt32, arch: Archetype) -> Look {
        func r(_ salt: UInt32, _ n: Int) -> UInt8 { UInt8(hash32(seed ^ (salt &* 0x9E3779B1)) % UInt32(max(n, 1))) }
        var l = Look()
        l.skin = r(1, skins.count)
        l.hair = r(2, HairStyle.allCases.count)
        l.hairColor = r(3, 7)
        l.facial = r(4, 3) == 0 ? r(5, FacialHair.allCases.count) : 0
        l.body = r(6, BodyType.allCases.count)
        l.height = r(7, 5)
        l.eyes = r(8, EyeStyle.allCases.count)
        l.hat = r(9, 6) == 0 ? r(10, HatStyle.allCases.count) : 0
        l.glasses = r(11, 5) == 0 ? r(12, GlassesStyle.allCases.count) : 0
        let casual: [TopStyle] = [.tee, .hoodie, .polo, .buttonUp, .tank, .dress, .tracksuit, .jersey, .cardigan]
        l.top = casual[Int(r(13, casual.count))].rawValue
        l.topColor = r(14, cloth.count)
        l.bottom = r(15, BottomStyle.allCases.count)
        l.bottomColor = r(16, cloth.count)
        l.shoeColor = r(17, cloth.count)
        switch arch {
        case .officer: l.top = TopStyle.uniform.rawValue
        case .elder: l.hairColor = 6; l.top = r(18, 2) == 0 ? TopStyle.cardigan.rawValue : TopStyle.buttonUp.rawValue; l.bottom = BottomStyle.slacks.rawValue
        case .mallWalker: l.top = TopStyle.tracksuit.rawValue; l.bottom = BottomStyle.sweats.rawValue; l.hairColor = 6; l.hat = HatStyle.headband.rawValue
        case .kid: l.facial = 0; l.height = 0; l.glasses = 0; l.hat = r(19, 3) == 0 ? HatStyle.cap.rawValue : 0
        case .teen: l.facial = 0; l.top = r(20, 2) == 0 ? TopStyle.hoodie.rawValue : TopStyle.tee.rawValue
        case .thief, .pickpocket: l.top = TopStyle.hoodie.rawValue; l.topColor = r(21, 3); l.hat = HatStyle.beanie.rawValue
        case .brawler: l.top = r(22, 2) == 0 ? TopStyle.tank.rawValue : TopStyle.jersey.rawValue; l.body = BodyType.buff.rawValue
        case .tagger: l.top = TopStyle.hoodie.rawValue; l.hat = HatStyle.cap.rawValue
        case .smasher: l.body = BodyType.chunky.rawValue; l.top = TopStyle.tank.rawValue
        case .angryGuest: l.top = TopStyle.cardigan.rawValue; l.hair = HairStyle.sidePart.rawValue; l.hairColor = 4; l.facial = 0; l.glasses = GlassesStyle.aviators.rawValue
        case .drunk: l.top = TopStyle.buttonUp.rawValue; l.facial = FacialHair.stubble.rawValue
        case .mascot: l.top = TopStyle.mascotSuit.rawValue
        case .skater: l.top = TopStyle.tee.rawValue; l.hat = HatStyle.cap.rawValue; l.bottom = BottomStyle.shorts.rawValue
        case .influencer: l.top = TopStyle.dress.rawValue; l.hair = HairStyle.long.rawValue; l.facial = 0
        case .lotionGuy: l.top = TopStyle.buttonUp.rawValue; l.hair = HairStyle.sidePart.rawValue; l.facial = 0
        case .clerk, .foodWorker: l.top = TopStyle.apron.rawValue
        case .cop: l.top = TopStyle.uniform.rawValue; l.topColor = 13; l.hat = HatStyle.cap.rawValue
        default: break
        }
        return l
    }
}
