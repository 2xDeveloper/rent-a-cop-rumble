import SceneKit
import Foundation
import UIKit

// `-stats`: after a few seconds, write per-subtree geometry stats (nodes, draw elements, triangles, materials) to
// tmp/rac-stats.txt in the app container.

enum DevStats {
    private static var done = false

    static func maybeDump(scene: SCNScene, time: Double, startTime: inout Double) {
        guard DevArgs.has("-stats"), !done else { return }
        if startTime < 0 { startTime = time; return }
        guard time - startTime > 6 else { return }
        done = true
        var out = "subtree | nodes | geomNodes | elements | triangles | hidden\n"
        var total = (0, 0, 0, 0)
        for child in scene.rootNode.childNodes {
            var s = (0, 0, 0, 0, 0)
            walk(child, &s, hiddenParent: false)
            let name = child.name ?? String(describing: type(of: child))
            out += "\(name) | \(s.0) | \(s.1) | \(s.2) | \(s.3) | \(s.4)\n"
            total.0 += s.0; total.1 += s.1; total.2 += s.2; total.3 += s.3
        }
        out += "TOTAL | \(total.0) | \(total.1) | \(total.2) | \(total.3)\n"
        // the biggest geometry nodes
        var big: [(String, Int, Int)] = []
        func collect(_ n: SCNNode, _ path: String) {
            if let g = n.geometry {
                let tris = g.elements.reduce(0) { $0 + ($1.primitiveType == .triangles ? $1.primitiveCount : $1.primitiveCount) }
                big.append((path + "/" + (n.name ?? "?"), g.elements.count, tris))
            }
            for c in n.childNodes { collect(c, path + "/" + (n.name ?? "?")) }
        }
        for c in scene.rootNode.childNodes { collect(c, "") }
        if let props = scene.rootNode.childNode(withName: "mallProps", recursively: false) {
            out += "\nmallProps children (geom nodes, tris, material kinds):\n"
            for c in props.childNodes {
                var st = (0, 0, 0, 0, 0)
                walk(c, &st, hiddenParent: false)
                var mats: [String: Int] = [:]
                c.enumerateHierarchy { n, _ in
                    guard let g = n.geometry else { return }
                    for m in g.materials {
                        let k = (m.emission.contents != nil ? "E" : "") + (m.diffuse.contents is UIImage ? "T" : "") + (m.transparency < 1 ? "A" : "") + (m.lightingModel == .constant ? "C" : "P")
                        mats[k, default: 0] += 1
                    }
                }
                out += "\(c.name ?? "?") | \(st.1) | \(st.3) | \(mats)\n"
            }
        }
        out += "\nTop 25 by elements:\n"
        for b in big.sorted(by: { $0.1 > $1.1 }).prefix(25) { out += "\(b.0) elems=\(b.1) tris=\(b.2)\n" }
        out += "\nTop 25 by triangles:\n"
        for b in big.sorted(by: { $0.2 > $1.2 }).prefix(25) { out += "\(b.0) elems=\(b.1) tris=\(b.2)\n" }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("rac-stats.txt")
        try? out.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func walk(_ n: SCNNode, _ s: inout (Int, Int, Int, Int, Int), hiddenParent: Bool) {
        let hidden = hiddenParent || n.isHidden
        s.0 += 1
        if let g = n.geometry {
            s.1 += 1
            if hidden { s.4 += 1 } else {
                s.2 += g.elements.count
                s.3 += g.elements.reduce(0) { $0 + $1.primitiveCount }
            }
        }
        for c in n.childNodes { walk(c, &s, hiddenParent: hidden) }
    }
}
