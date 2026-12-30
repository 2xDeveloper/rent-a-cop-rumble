import Foundation

// Launch arguments for simulator testing and screenshots.
//   -autoplay            skip menus, start a solo shift at once
//   -autopilot           a bot drives your guard (moves, fights, cuffs), for unattended screenshots
//   -shift N             start at shift N
//   -incident a,b        force these incidents right away (IncKind names: shoplifter, fight, tagger, angryGuest...)
//   -skip S              fast-forward the simulation S seconds at start (no rendering while skipping)
//   -cam x,y,z,yaw,pitch freeze the camera there (screenshots of any spot in the mall)
//   -spawn x,y,z         start your guard here (level from y)
//   -look yaw,pitch      start looking this way
//   -clock M             mall clock at start (minutes since 4 PM)
//   -npcs N              override the shopper count
//   -bots N              add N bot guards (fill slots)
//   -screen NAME         open a UI screen directly: title, customize, lobby, join, report, fired, credits, pause, game
//   -harness NAME        a test scene instead of the game: chars, arms, vehicles, props
//   -quality low|medium|high
//   -mute                no audio
//   -fps                 show the SceneKit statistics bar
//   -seed N              world seed
//   -char NAME           my guard: terry | luke | deb | nacho (not saved; solo, host and client)
//   -role NAME           my lobby role: newbie | supervisor | detective (not saved; the host still validates it)
//   -name TAG            gamer tag for -autohost / -autojoin
//   -lobbywait S         -autohost waits S seconds in the lobby after a client joined (default 3)
//   -netlog              print lobby / start / version lines ("RACNET ...") to the device log (on with -autohost/-autojoin)
//   -fakeschema          with -autojoin: this phone acts like another app build (tests UPDATE THE APP)
enum DevArgs {
    static let args = ProcessInfo.processInfo.arguments
    static func has(_ flag: String) -> Bool { args.contains(flag) }
    static func value(_ flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    static func int(_ flag: String) -> Int? { value(flag).flatMap { Int($0) } }
    static func float(_ flag: String) -> Float? { value(flag).flatMap { Float($0) } }
    static func floats(_ flag: String) -> [Float]? {
        guard let v = value(flag) else { return nil }
        let parts = v.split(separator: ",").compactMap { Float($0.trimmingCharacters(in: .whitespaces)) }
        return parts.isEmpty ? nil : parts
    }
    static func list(_ flag: String) -> [String] {
        value(flag)?.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) } ?? []
    }
    /// `-char terry|luke|deb|nacho` (or the full title, e.g. "tiny terry"; also "sgt", "sgt. nacho"; case-insensitive).
    static var character: GuardCharacter? { value("-char").flatMap { parseCharacter($0) } }
    /// `-role newbie|supervisor|detective` (also "sup", "det", "rookie").
    static var role: GuardRole? { value("-role").flatMap { parseRole($0) } }
    static func parseCharacter(_ s: String) -> GuardCharacter? {
        let k = s.lowercased().trimmingCharacters(in: .whitespaces)
        if let c = GuardCharacter.allCases.first(where: { "\($0)" == k || $0.title.lowercased() == k }) { return c }
        if k == "sgt" || k == "sgt nacho" { return .nacho }
        return nil
    }
    static func parseRole(_ s: String) -> GuardRole? {
        let k = s.lowercased().trimmingCharacters(in: .whitespaces)
        if let r = GuardRole.allCases.first(where: { "\($0)" == k }) { return r }
        switch k {
        case "sup", "boss": return .supervisor
        case "det", "detect": return .detective
        case "rookie", "new": return .newbie
        default: return nil
        }
    }
}
