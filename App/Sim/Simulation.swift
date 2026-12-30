import Foundation
import simd

// Host-only simulation, fixed 30 Hz tick. The tick ORDER matters: later systems read what earlier ones wrote.

final class Simulation {
    let mall: Mall
    let world: World

    init(mall: Mall = .shared, start: StartInfo) {
        self.mall = mall
        world = World(mall: mall, players: start.players, seed: start.seed, shift: start.shift)
        Players.setup(world)        // guards at the security office (all slots in start.players, humans + bots)
        Vehicles.setup(world)       // scooters + carts at their spawns
        AI.setup(world)             // shoppers, clerks, food workers
        Shift.begin(world)          // briefing phase for start.shift
    }

    /// One fixed step. `inputs`: latest input per human slot. `actions`: button presses since the last tick.
    func tick(dt: Float, inputs: [Int: PlayerInput], actions: [PlayerAction]) {
        let w = world
        w.time += Double(dt)
        w.tick &+= 1
        GuardBots.tick(w, dt: dt)                       // bot guards decide (fills w.aiw.botActions)
        Players.applyInputs(w, inputs: inputs, dt: dt)  // human guards: trusted positions / vehicle driving
        Players.applyActions(w, actions: actions + w.aiw.botActions)
        w.aiw.botActions.removeAll(keepingCapacity: true)
        AI.tick(w, dt: dt)                              // NPC decisions → c.wish / c.act, NPC attacks via Combat
        Incidents.tick(w, dt: dt)                       // spawn, progress, resolve, fail
        Tasks.tick(w, dt: dt)                           // personal patrol tasks
        Combat.tick(w, dt: dt)                          // timers: stagger, down, tased, held, cuffs, armbars, taser reload
        Physics.tick(w, dt: dt)                         // move NPCs/bots (Locomotion), ragdolls, falls, spills, separation
        Vehicles.tick(w, dt: dt)                        // riders, run-overs, unattended vehicles
        Shift.tick(w, dt: dt)                           // clock, phases, rating, end of shift
        for c in w.chars { c.poseT += dt; c.actT += dt }
        w.sweep()
        w.mall.lockedExits = w.exitsLocked              // locked exits are solid for everyone (LOCKUP)
    }

    func snapshot() -> WorldSnapshot { SnapshotBuilder.build(world) }

    /// Events since the last call (then cleared).
    func takeEvents() -> [GameEvent] {
        let e = world.events
        world.events.removeAll(keepingCapacity: true)
        return e
    }

    /// Host pressed NEXT SHIFT on the report card.
    func nextShift() { Shift.next(world) }
}
