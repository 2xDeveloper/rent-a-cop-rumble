import Foundation

// Low-volume network log lines ("RACNET ...": lobby rosters, pick corrections, version refusals, match start) in the
// device log, for tests with two simulators and for debugging on phones. On with -netlog, -autohost or
// -autojoin; silent otherwise.

enum NetLog {
    static let on = DevArgs.has("-netlog") || DevArgs.has("-autohost") || DevArgs.has("-autojoin")

    static func say(_ s: @autoclosure () -> String) {
        guard on else { return }
        NSLog("RACNET %@", s())
    }

    /// "0 ACE TINY TERRY SUPERVISOR, 1 ZOE LUKE WARM NEWBIE, 2 BIG MIKE DEPUTY DEB DETECTIVE bot"
    static func roster(_ ps: [PlayerInfo]) -> String {
        ps.sorted { $0.slot < $1.slot }
            .map { "\($0.slot) \($0.name) \($0.character.title) \($0.role.title)\($0.bot ? " bot" : "")" }
            .joined(separator: ", ")
    }
}
