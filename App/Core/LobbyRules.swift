import Foundation

// Lobby rules (pure functions: the host applies them, tests check them headless).
// Characters are unique per lobby; SUPERVISOR and DETECTIVE max 1 each (RolePerks.maxCount); NEWBIE any.
// The host validates every hello against the lobby (and its own picks against the clients); at START SHIFT
// `assignBots` makes the whole roster legal: humans keep their picks unless two of them clash (lowest slot = the host
// wins), bots take the leftover characters and fill SUPERVISOR first, then DETECTIVE, when no human holds them.

enum LobbyRules {
    /// The host fixes up a player's picks against everybody else already in the lobby.
    static func validate(_ p: PlayerInfo, others: [PlayerInfo]) -> PlayerInfo {
        var q = p
        let rest = others.filter { $0.slot != p.slot }
        let taken = Set(rest.map { $0.character })
        if taken.contains(q.character), let free = GuardCharacter.allCases.first(where: { !taken.contains($0) }) { q.character = free }
        if rest.filter({ $0.role == q.role }).count >= RolePerks.maxCount(q.role) { q.role = .newbie }
        return q
    }

    /// True when nobody shares a character and the limited roles are within their max.
    static func isLegal(_ players: [PlayerInfo]) -> Bool {
        if Set(players.map { $0.character }).count != players.count && players.count <= GuardCharacter.allCases.count { return false }
        for r in GuardRole.allCases where players.filter({ $0.role == r }).count > RolePerks.maxCount(r) { return false }
        return true
    }

    /// The START SHIFT roster: humans keep their picks (a clash between two humans: the lower slot keeps it, the other
    /// gets a character nobody asked for / the NEWBIE role); bots (bot == true) take unique leftover characters and the
    /// free limited roles (SUPERVISOR first, then DETECTIVE).
    static func assignBots(_ players: [PlayerInfo]) -> [PlayerInfo] {
        var out = players.sorted { $0.slot < $1.slot }
        let wanted = Set(out.filter { !$0.bot }.map { $0.character })
        var used = Set<GuardCharacter>()
        var roleCount: [GuardRole: Int] = [:]
        for i in out.indices where !out[i].bot {
            if used.contains(out[i].character) {
                let free = GuardCharacter.allCases.first { !used.contains($0) && !wanted.contains($0) }
                    ?? GuardCharacter.allCases.first { !used.contains($0) }
                if let c = free { out[i].character = c }
            }
            used.insert(out[i].character)
            if roleCount[out[i].role, default: 0] >= RolePerks.maxCount(out[i].role) { out[i].role = .newbie }
            roleCount[out[i].role, default: 0] += 1
        }
        for i in out.indices where out[i].bot {
            if let c = GuardCharacter.allCases.first(where: { !used.contains($0) }) { out[i].character = c; used.insert(c) }
            var r = GuardRole.newbie
            for want in [GuardRole.supervisor, .detective] where roleCount[want, default: 0] < RolePerks.maxCount(want) { r = want; break }
            out[i].role = r
            roleCount[r, default: 0] += 1
        }
        return out
    }
}
