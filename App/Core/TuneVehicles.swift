import Foundation

// Patrol car numbers (bicycle model, parking lot only).

extension Tune {
    // engine + brakes
    static let carTopSpeed: Float = 22            // m/s (~49 mph)
    static let carReverseSpeed: Float = 6
    static let carAccel: Float = 6.5              // m/s^2 at full gas from a standstill (fades toward top speed)
    static let carReverseAccel: Float = 4
    static let carBrake: Float = 14
    static let carCoast: Float = 1.6              // rolling resistance with no pedal
    static let carDrag: Float = 0.0026            // aero drag (m/s^2 per (m/s)^2)
    static let carHandbrakeDecel: Float = 4.5     // the handbrake also slows the car (rear wheels locked)
    // steering + tires (dynamic bicycle model, sub-stepped)
    static let carWheelBase: Float = 2.7          // m
    static let carCGFront: Float = 1.3           // CG -> front axle (m); CG -> rear = wheelBase - this
    static let carMaxSteer: Float = 0.6           // rad front wheel lock at a standstill
    static let carHighSpeedSteer: Float = 0.3     // fraction of the lock left at top speed
    static let carSteerRate: Float = 3.2          // 1/s steering input smoothing (full lock in ~0.3 s)
    static let carGrip: Float = 9                 // lateral grip (m/s^2) before sliding (~0.92 g)
    static let carHandbrakeGrip: Float = 0.35     // rear grip multiplier with the handbrake
    static let carMass: Float = 1900              // kg (police SUV)
    static let carYawInertia: Float = 3400        // kg m^2
    static let carCornerStiff: Float = 85000      // N/rad per axle
    static let carAssist: Float = 1.6             // 1/s yaw stability assist when not handbraking (fun > frustration)
    static let carSkidSlip: Float = 2.2           // m/s of tire side-slip = sliding (screech + tire marks)
    // body + collisions
    static let carRadius: Float = 1.05            // collision circles (2 along the body)
    static let carCircleOffset: Float = 1.4       // circle centers along the body (+-)
    static let carHalfWidth: Float = 0.99
    static let carHalfLength: Float = 2.48
    static let carBounce: Float = 0.15            // wall restitution
    // people
    static let carRunOverSpeed: Float = 3.0
    static let carRunOverKnock: Float = 1.4       // extra seconds on the floor after a car hit
    static let carMonsterPush: Float = 9          // m/s the monster is shoved back when rammed
    static let carSeats: Int = 4                  // driver + 3 passengers
    static let carEnterRange: Float = 1.25        // RIDE / DRIVE shows within this distance of the car body
    static let carEnterCenter: Float = 2.85       // ... and within this distance of the car center (host: 2.9)
    static let carDoorTime: Float = 0.7           // enterCar / exitCar act + door close
    // lights
    static let carHeadlightsAt: Float = 190       // mall clock (7:10 PM): headlights on while someone drives
    // host bots + tire marks
    static let carBotCruise: Float = 12           // m/s bot cruising speed around the building
    static let carBotEscape: Float = 18           // m/s when ordered somewhere (monster escape)
    static let carTireMarksMax: Int = 8           // host DecalKind.tireMark decals kept (oldest removed)
    static let carTireMarkEvery: Float = 7        // m of sliding between host tire mark decals
}
