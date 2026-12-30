import Foundation
import simd

// Per-character and per-world AI state.

struct Stop {
    var node: Int
    var dwell: Float = 0
    var act: Act = .none
    var sit = false
}

enum Brain: UInt8 {
    case idle = 0       // pick something to do
    case travel         // following ai.path toward the next plan stop
    case dwell          // lingering at a stop (browse / eat / sit / queue)
    case flee           // running away from a threat
    case gather         // walking to a ring around a fight
    case film           // standing, filming / laughing / cheering
    case follow         // staying near a leader (kids, teen groups, escorted elders)
    case leave          // heading for an exit to go home
    case stand          // stationary worker
    case script         // driven by an incident (troublemakers)
}

struct AIState {
    var goal: Int = -1              // nav node we're heading to
    var path: [Int] = []
    var pathI: Int = 0
    var wait: Float = 0
    var mood: Float = 0
    var brain: Brain = .idle
    var plan: [Stop] = []           // remaining plan stops, reversed so popLast is the next
    var sitting = false
    var seat: Int = -1              // nav node id of the seat we hold
    var leader: CharID = 0
    var threat: V3 = .zero
    var scared: Float = 0
    var reactCD: Float = 0
    var stuck: Float = 0
    var cur: Int = -1               // last nav node reached
    var speedMul: Float = 1
    var hasFinal = false
    var finalPos: V2 = .zero
    var wasDown = false
    var script: Int = 0             // incident-specific stage
    var timer: Float = 0
    var timer2: Float = 0
    var target: CharID = 0
    var leaveDelay: Float = 0
    var barkCD: Float = 0
    var cuffedT: Float = 0
    var progD: Float = .infinity    // best distance to the current path node (stuck watchdog)
    var progT: Float = 0
    var progPos: V2 = .zero
    var posT: Float = 0
    var directBan: Float = 0
    var homeNode: Int = -1
    // bots
    var botT: Float = 0
    var botCD: Float = 0
    var botTaserCD: Float = 0
    var botPunchSide = 0
    var botMode: Int = 0
    var botTarget: CharID = 0
    var botInc: IncID = 0
    var botRepath: Float = 0
    var botHolding: Float = 0
    // incidents scratch (per character)
    var tag: Int = 0                // role inside a callout (incident-specific: 1 main, 2 partner / parent...)
    var t3: Float = 0               // extra timer
    var once: UInt8 = 0             // one-shot bits (1 jump scare done, 2 complaint filed, 4 knocked, 8 revealed...)
    var lastPose: Pose = .stand     // pose last tick (hit detection on scripted characters)
    // bots
    var botStage: Int = 0           // multi-step bot jobs (LOCKUP / monster / interviews)
    var botAux: Int = -1            // exit / store / person the bot is working on
    var botAskT: Float = 0          // ASSIGN / ASK / ACCUSE pacing
}

/// Work in progress by a guard (FIX / SCRUB / MOP / TRASH): stand still near the target until done.
struct GuardWork {
    var kind: ContextKind = .none
    var inc: IncID = 0
    var decal: UInt16 = 0
    var pos: V3 = .zero
    var level: Int = 0
    var t: Float = 0
    var needed: Float = 3
    var fxT: Float = 0
    var startAmt: Float = 1
    var target: UInt16 = 0          // interview person / exit index / store index / CCTV incident
}

struct AIWorld {
    var botActions: [PlayerAction] = []     // GuardBots → Players.applyActions (same path as human presses)
    var nextIncidentT: Float = 10
    var evSeen = 0                          // how many of w.events AI already scanned
    var routesLeft = 5                      // A* budget per tick
    var seatTaken: Set<Int> = []
    var seatCheckT: Float = 0
    var arriveT: Float = 3
    var barkCD: Float = 0
    var lastTouch: [CharID: CharID] = [:]   // victim → last guard who hit/grabbed/tased/cuffed them
    var lastCuffer: [CharID: CharID] = [:]  // suspect → guard who cuffed them
    var work: [Int: GuardWork] = [:]        // guard slot → work in progress
    var processing: [CharID] = []           // arrested / finished troublemakers walking out
    var lastComplaint: [Float] = [-99, -99, -99, -99]
    var seq: UInt32 = 1
    var closingStarted = false
    var scream = 0
    // stats for the tests
    var spawned: [Int] = Array(repeating: 0, count: IncKind.allCases.count)
    var resolvedBy: [Int] = Array(repeating: 0, count: IncKind.allCases.count)
    var failedBy: [Int] = Array(repeating: 0, count: IncKind.allCases.count)
    var tasksDone = 0
    var taskIssued: [Int] = Array(repeating: 0, count: 8)
    var tasksStart: [Int: Float] = [:]
    var lastTaskKind: [Int: TaskKind] = [:]
    var hops = 0
    var pruneT: Float = 15
    var hopSpots: [V3] = []
    var hopInfo: [String] = []
    // dispatch
    var surgeT: Float = -1                  // s to the next surge (-1 = not scheduled yet)
    var surgeLeft = 0                       // incidents of the current surge still to spawn
    var surgeN = 0
    var surgeGap: Float = 0
    var surges = 0                          // surges this shift (tests)
    var scaryT: Float = 0                   // s to the next scary callout check
    var lock = LockupState()                // LOCKUP + monster (Sim/Lockup.swift)
    var supervisorT: Float = 0              // supervisor bot ASSIGN pacing
}
