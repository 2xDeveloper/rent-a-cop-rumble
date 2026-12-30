import Foundation
import simd

// Touch input -> game loop (thread-safe). The UI writes from the main thread, the game loop reads on the render
// thread: explicit presses (InputPress: kind / ctx / target / arg, from ActionOption.press), held keys (BLOCK, GAS,
// BRAKE, HANDBRAKE, HORN) and an optional steering override (HUD steering slider; nil = left stick x).

/// Everything the game loop gets each frame.
struct InputFrame {
    var move = V2.zero              // joystick -1...1 (y = forward)
    var sprint = false
    var look = V2.zero              // look drag (points) since the last frame
    var presses: [InputPress] = []
    var held: HoldKeys = []
    var steer: Float? = nil         // steering override (-1...1) while the HUD slider is touched
}

final class InputBox {
    private let lock = NSLock()
    private var move = V2.zero
    private var sprint = false
    private var look = V2.zero
    private var presses: [InputPress] = []
    private var held: HoldKeys = []
    private var steer: Float? = nil

    func setMove(_ v: V2, sprint s: Bool) { lock.lock(); move = v; sprint = s; lock.unlock() }
    func addLook(_ d: V2) { lock.lock(); look += d; lock.unlock() }
    /// Plain press (ctx/target resolved by the game loop: ContextFinder for .context).
    func press(_ k: ActionKind) { lock.lock(); presses.append(InputPress(kind: k)); lock.unlock() }
    /// Explicit press (from an ActionOption or the HUD panels).
    func press(_ p: InputPress) { lock.lock(); presses.append(p); lock.unlock() }
    func setHeld(_ k: HoldKeys, _ on: Bool) {
        lock.lock()
        if on { held.insert(k) } else { held.remove(k) }
        lock.unlock()
    }
    func clearHeld() { lock.lock(); held = []; lock.unlock() }
    func setSteer(_ x: Float?) { lock.lock(); steer = x.map { max(-1, min(1, $0)) }; lock.unlock() }

    /// Everything since the last call (look and presses are cleared; move / held / steer persist).
    func take() -> InputFrame {
        lock.lock(); defer { lock.unlock() }
        let r = InputFrame(move: move, sprint: sprint, look: look, presses: presses, held: held, steer: steer)
        look = .zero
        presses.removeAll(keepingCapacity: true)
        return r
    }
}
