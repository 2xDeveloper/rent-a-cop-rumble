import Foundation

/// Every balance number lives here. Edit freely (host and clients run the same build).
enum Tune {
    // Time
    static let tickRate: Float = 30
    static let snapshotRate: Float = 20
    static let inputRate: Float = 30
    static let interpDelay: Double = 0.10
    static let shiftSeconds: Float = 360          // 6 real minutes = 4 PM → 10 PM
    static let closingAtClock: Float = 330        // 9:30 PM (minutes since 4 PM)
    static let briefingSeconds: Float = 7

    // Bodies
    static let bodyRadius: Float = 0.34
    static let bodyHeight: Float = 1.75
    static let eyeHeight: Float = 1.62
    static let kidScale: Float = 0.62
    static let gravity: Float = 20

    // Guard movement
    static let walkSpeed: Float = 3.4
    static let sprintSpeed: Float = 6.2
    static let accel: Float = 22
    static let airControl: Float = 0.35
    static let jumpSpeed: Float = 6.4
    static let lookSensitivity: Float = 0.0085      // radians per point dragged
    static let pitchLimit: Float = 1.35

    // NPC movement
    static let npcWalk: Float = 1.35
    static let npcHurry: Float = 2.6
    static let thiefRun: Float = 5.4                 // a bit slower than a sprinting guard
    static let skaterSpeed: Float = 7.0
    static let mascotRun: Float = 4.8
    static let escalatorSpeed: Float = 1.1

    // Combat
    static let punchRange: Float = 1.75
    static let punchCone: Float = 0.62              // radians half-angle
    static let punchCooldown: Float = 0.30
    static let slapCooldown: Float = 0.50
    static let staggerTime: Float = 0.45
    static let dazeToKnock: Int = 3
    static let dazeWindow: Float = 4
    static let knockTime: Float = 2.6
    static let thrownKnockTime: Float = 3.2
    static let getUpTime: Float = 0.7
    static let grabRange: Float = 1.9
    static let throwSpeed: Float = 10.5
    static let throwUp: Float = 4.8
    static let npcEscapeTime: Float = 3.0
    static let guardEscapeTaps: Int = 8
    static let tackleSpeed: Float = 8.0
    static let tackleTime: Float = 0.45
    static let tackleCooldown: Float = 2.4
    static let tackleSelfDown: Float = 0.9
    static let taserRange: Float = 10.5
    static let taserAmmo: Int = 2
    static let taserReload: Float = 3.5
    static let tasedStiff: Float = 1.8
    static let tasedDown: Float = 3.0
    static let cuffTime: Float = 0.9
    static let armbarTime: Float = 1.6
    static let subduedExtra: Float = 6
    static let suplexDown: Float = 3.6
    static let fallDamageHeight: Float = 3.0          // falls higher than this make a big splat

    // Vehicles
    static let scooterSpeed: Float = 9.5
    static let cartSpeed: Float = 11.0
    static let cartTurn: Float = 1.9                  // rad/s at full lock
    static let runOverSpeed: Float = 3.0

    // Scoring
    static let ratingStart: Float = 60
    static let pointsArrest = 100
    static let pointsResolve = 150
    static let pointsTask = 50
    static let pointsStyle = 25                       // suplex / armbar / railing throw on a suspect
    static let pointsComplaint = -50
    static let ratingResolve: Float = 4
    static let ratingTask: Float = 1.5
    static let ratingFail: Float = -6
    static let ratingComplaint: Float = -3
    static let ratingPer100Stolen: Float = -1.2
    static let ratingPer100Damage: Float = -1.0

    // Crowd + incidents by shift (index = shift - 1, clamped)
    static let shoppers: [Int] = [26, 30, 34, 40, 46, 48]
    static let incidentGap: [Float] = [34, 28, 22, 17, 11, 10]
    static func shiftIndex(_ shift: Int) -> Int { max(0, min(shift - 1, shoppers.count - 1)) }
}
