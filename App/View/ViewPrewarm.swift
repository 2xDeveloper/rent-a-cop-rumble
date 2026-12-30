import SceneKit

// Avoids a stutter: the first time a character model shows a level of detail (a shopper walking within 9 m = LOD0, its
// 1024 px textures + a new skinned shader), SceneKit decodes / uploads the textures and builds the shader on the render
// thread = a 25-35 ms freeze, many times per shift. At match start this builds one throwaway
// skinned rig per model and LOD on a background queue and has the view prepare them (texture upload + shader
// compile off the render thread). The rigs are never added to the scene.
enum Prewarm {
    private static var done = false
    private static let lock = NSLock()

    static func start(view: SCNView) {
        lock.lock()
        if done { lock.unlock(); return }
        done = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).async { [weak view] in
            let t0 = CACurrentMediaTime()
            var n = 0
            for name in CharModelName.all {
                guard let m = CharModel.named(name) else { continue }
                for l in 0..<m.lodCount {
                    guard let v = view else { return }
                    let rig = CharRig(model: m, variant: .normal)
                    rig.setLOD(l)
                    _ = v.prepare(rig.root, shouldAbortBlock: nil)
                    n += 1
                }
            }
            if PerfLog.on { print(String(format: "RACPERF prewarm %d rigs in %.0f ms", n, (CACurrentMediaTime() - t0) * 1000)) }
        }
    }
}
