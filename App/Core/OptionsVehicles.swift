import Foundation
import simd

// Option provider: ENTER / EXIT the patrol car (primary), and the driving pad while driving (slot .drive): GAS +
// BRAKE pedals (hold, holdKey .gas / .brake), HANDBRAKE (hold), SIREN (kind .siren), HORN (kind .horn, hold .horn).
// The CAM toggle is the HUD's own button (local only: GameSession.toggleChaseCam()) whenever LocalView.seat >= 0.
// Steering = left stick x or the HUD steering slider (GameSession.setSteer).
// Scooters + carts use the plain context button (ContextFinder's RIDE / GET OFF via OptionsTasks).
//
// Hold buttons: the HUD calls GameSession.hold(option, down) (the pedals only set HoldKeys; `kind` is never sent for
// them, it's .jump = harmless if a HUD presses it by mistake). Distinct `arg`s keep ActionOption.key unique (EXIT /
// DRIVE use arg 1 so they don't collide with the plain GET OFF / RIDE from OptionsTasks; the host ignores arg there).

extension ActionOptions {
    /// Drive pad args (ActionOption.arg) so a HUD can tell the buttons apart without reading labels.
    enum DrivePad {
        static let gas: Int16 = 1, brake: Int16 = 2, handbrake: Int16 = 3, horn: Int16 = 4, siren: Int16 = 5
    }

    static func vehicleOptions(_ x: OptionInput, _ out: inout [ActionOption]) {
        let me = x.me
        if me.veh != 0 {
            guard let v = x.snap.veh(me.veh), v.kind == .patrolCar else { return }
            // EXIT beats the plain GET OFF (same press, the car's own label)
            var exit = ActionOption(kind: .context, ctx: .getOff, target: UInt16(v.id), arg: 1, label: "EXIT",
                                    icon: "door.left.hand.open", slot: .primary, prio: Prio.exit + 1)
            exit.pos = v.pos
            out.append(exit)
            guard v.driver == me.id else { return }
            // the driving pad (driver only)
            out.append(ActionOption(kind: .jump, arg: DrivePad.gas, label: "GAS", icon: "arrow.up.circle.fill", slot: .drive,
                                    prio: 50, hold: true, holdKey: .gas, color: 0x3DDC84))
            out.append(ActionOption(kind: .jump, arg: DrivePad.brake, label: abs(v.speed) < 0.6 ? "REVERSE" : "BRAKE",
                                    icon: "arrow.down.circle.fill", slot: .drive, prio: 40, hold: true, holdKey: .brake,
                                    color: 0xFF4F4F))
            out.append(ActionOption(kind: .jump, arg: DrivePad.handbrake, label: "DRIFT", icon: "exclamationmark.octagon.fill",
                                    slot: .drive, prio: 30, hold: true, holdKey: .handbrake, color: 0xFFC53D))
            let on = v.flags.contains(.siren)
            out.append(ActionOption(kind: .siren, arg: DrivePad.siren, label: on ? "SIREN OFF" : "SIREN",
                                    icon: on ? "light.beacon.max.fill" : "light.beacon.min", slot: .drive, prio: 20,
                                    color: on ? 0x3D7BFF : 0))
            out.append(ActionOption(kind: .horn, arg: DrivePad.horn, label: "HORN", icon: "speaker.wave.3.fill", slot: .drive,
                                    prio: 10, hold: true, holdKey: .horn))
            return
        }
        // on foot next to a patrol car with a free seat: DRIVE (driver seat free) / RIDE
        guard me.pose == .stand, me.hold == 0 else { return }
        var best: VehSnap? = nil
        var bestD: Float = 2.2
        for v in x.snap.vehs where v.kind == .patrolCar && abs(v.pos.y - me.pos.y) < 2.5 {
            let d = MallCar.enterDistance(v, me.pos)
            if d < bestD && MallCar.hasFreeSeat(v) { bestD = d; best = v }
        }
        guard let v = best else { return }
        var o = ActionOption(kind: .context, ctx: .ride, target: UInt16(v.id), arg: 1, label: v.driver == 0 ? "DRIVE" : "RIDE",
                             icon: v.driver == 0 ? "car.fill" : "car.side.fill", slot: .primary, prio: Prio.ride + 1)
        o.pos = v.pos
        out.append(o)
    }
}
