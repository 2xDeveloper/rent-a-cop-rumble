import Foundation

// Dispatch / night / LOCKUP / monster / investigation numbers.

extension Tune {
    // callout overload
    static let surgeFromShift: Int = 2
    static let surgeEvery: [Float] = [0, 150, 120, 100, 80, 70]   // s between surges by shift index (0 = never)
    static let surgeSize: ClosedRange<Int> = 3...5
    static let surgeWindow: Float = 20            // s over which a surge's incidents spawn
    static let surgeExtraCap: Int = 3             // a surge may go this far past the normal cap
    static let maxIncidentsExtra: [Int] = [0, 2, 2, 3, 4, 4]   // + guards
    // night
    static let nightAtClock: Float = 270          // 8:30 PM: scary callouts may start
    static let scaryMax: [Int] = [0, 1, 1, 1, 2, 2]   // scary callouts at once, by shift index
    static let scaryGap: Float = 22               // s between scary callouts
    static let lockupAtClock: Float = 360         // 10 PM: LOCKUP phase
    static let lockupSeconds: Float = 230         // hard cap on the whole LOCKUP phase (checklist + monster), then the report
    static let lockupChecklist: Float = 80        // s to lock every exit + sweep the flagged stores
    static let lockTime: Float = 1.5              // LOCK at an exit
    static let searchTime: Float = 2.0            // SEARCH a store for stragglers
    static let stragglers: [Int] = [1, 2, 2, 3, 3, 3]   // flagged stores per shift index
    static let monsterFromShift: Int = 2
    static let monsterHeight: Float = 2.6
    static let monsterWalk: Float = 2.2
    static let monsterRun: Float = 5.9            // a sprinting guard (6.4) can just outrun it
    static var monsterSurvive: Float = 110        // s to survive (or get everyone safe); the stalk eats ~25 s of it (var: tests)
    static let monsterSpawnDelay: Float = 22      // "last walk to the cars": it shows up when someone steps outside, or after this
    static let monsterGrabRange: Float = 1.8
    static let monsterGrabHold: Float = 1.2       // s it holds a guard before the throw
    static let monsterThrowSpeed: Float = 12
    static let monsterThrowDown: Float = 4.0      // s a thrown guard stays down
    static let monsterCarSafe: Float = 60         // patrol car this far from its parking spot = safe
    // the stalk before the hunt (Sim/LockupStalk.swift): dread first, then the chase
    static var monsterStalkOn = true              // false = an instant hunt (spawn roar + charge), used by the tests
    static let monsterStalk: [Float] = [18, 18, 26, 26, 26, 26]   // s from its appearance to the roar + charge, by shift index (2: 18, 3+: 26)
    static let monsterSpawnDist: Float = 34       // it appears this far from the nearest guard, behind the parked cars
    static let monsterWatchRange: Float = 40      // WATCH: a human keeping it in view (this close, this cone) makes it duck
    static let monsterWatchCone: Float = 0.35
    static let monsterStalkRange: Float = 45      // STALK: it only moves while no human has it in view
    static let monsterStalkCone: Float = 0.62
    static let monsterKeepOff: Float = 9          // the stalk never comes closer than this
    static let monsterCreep: Float = 2.5          // crouched creep / hop speed
    // funny callouts
    static let clawOpenTime: Float = 4.0          // FIX the claw machine (kid inside)
    static let breakerTime: Float = 3.0           // FIX the breaker (lights out)
    static let hogAsks: Int = 3                   // interviews until the massage-chair hog leaves
    static let kiddieSpeed: Float = 3.0           // ride-on kiddie car through the food court
    // investigation
    static let investigateTime: Float = 150       // s to ACCUSE before the case goes cold (fail)
    static let witnessCount: ClosedRange<Int> = 1...3
    static let witnessRange: Float = 16
    static let interviewRange: Float = 2.6        // INTERVIEW option / host check
    static let cctvRange: Float = 2.6             // CCTV option near the security-office desk
    static let pointsSolved = 200
    static let pointsWrongAccuse = -100
    static let botAccuseRight: Float = 0.75       // bot detectives pick the real aggressor this often (2+ clues)
    static let fightCaseChance: Float = 0.35      // 2-person fights from shift 2 that turn into a case (INVESTIGATE)
    static let pointsStatement = 25               // a fresh statement / witness clue
    // LOCKUP + monster points
    static let pointsLock = 20
    static let pointsStraggler = 60
    static let pointsSafe = 50
    static let pointsSurvive = 100
}
