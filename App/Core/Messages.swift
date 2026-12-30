import Foundation
import simd

// Network protocol. Binary encoding lives in Codec.swift. MPC: snapshot + input = unreliable,
// everything else reliable.

struct PlayerInfo: Codable, Equatable {
    var slot: Int                   // 0...3
    var name: String                // gamer tag (max 14 chars)
    var look: Look
    var peer: String = ""           // MPC display name (empty for the host / bots)
    var ready: Bool = false
    var bot: Bool = false
    // picked in the lobby. character is unique per lobby; role: supervisor max 1, detective max 1, newbie any.
    var character: GuardCharacter = .terry
    var role: GuardRole = .newbie
}

struct StartInfo: Codable, Equatable {
    var seed: UInt64
    var shift: Int
    var players: [PlayerInfo]       // includes bot guards (bot = true)
    var map: MapKind = .mall
}

/// Client → host ~30x/s (unreliable). The host trusts pos/yaw/pitch while the guard's pose is .stand / .ride.
struct PlayerInput {
    var slot: UInt8 = 0
    var seq: UInt32 = 0
    var pos: V3 = .zero
    var vel: V3 = .zero
    var yaw: Float = 0
    var pitch: Float = 0
    var level: UInt8 = 0
    var esc: Int8 = -1
    var move: V2 = .zero            // joystick (-1...1), y = forward
    var sprint: Bool = false
    var grounded: Bool = true
    var veh: VehID = 0              // vehicle I'm driving (0 = none)
    var vehPos: V3 = .zero
    var vehYaw: Float = 0
    var vehSpeed: Float = 0
    var vehSteer: Float = 0
    var held: HoldKeys = []         // buttons held right now (BLOCK, pedals, handbrake, horn)
}

/// Client → host button presses (reliable). eye/yaw/pitch = where the player was looking at that moment.
struct PlayerAction {
    var slot: UInt8 = 0
    var seq: UInt32 = 0
    var kind: ActionKind = .punch
    var ctx: ContextKind = .none
    var target: UInt16 = 0          // char / vehicle / incident / prop id, depends on ctx
    var eye: V3 = .zero
    var yaw: Float = 0
    var pitch: Float = 0
    var arg: Int16 = 0              // emote index etc.
}

enum ControlMsg: UInt8 { case pause = 0, resume, nextShift, toLobby, quit, restart }

enum NetMsg {
    case hello(PlayerInfo)                  // client → host when connected / when look/name changes
    case lobby([PlayerInfo])                // host → all (slot assignment)
    case start(StartInfo)                   // host → all
    case input(PlayerInput)                 // client → host
    case action(PlayerAction)               // client → host
    case snapshot(WorldSnapshot)            // host → clients
    case events([GameEvent])                // host → clients
    case control(ControlMsg)                // host → all
    case ping(UInt32, Double)
    case pong(UInt32, Double)
    case bye
}
