import SwiftUI
import SceneKit

// `-harness <name>` shows a test scene instead of the game (chars, arms → CharHarness).

struct HarnessView: UIViewRepresentable {
    let name: String
    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero, options: nil)
        if let h = CharHarness.make(name) {
            v.scene = h.scene
            v.pointOfView = h.camera
        }
        v.antialiasingMode = .multisampling2X
        v.isPlaying = true
        v.rendersContinuously = true
        v.backgroundColor = .darkGray
        v.showsStatistics = DevArgs.has("-fps")
        return v
    }
    func updateUIView(_ v: SCNView, context: Context) {}
}
