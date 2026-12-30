import SceneKit
import UIKit
import simd

// The objective beacon (tall translucent light pillar + bobbing arrow + floor ring at local.guideTarget) and the
// GPS guide: glowing chevrons that flow along local.guide on the floor (next ~25 m only; they tilt with
// escalator slopes).

final class FXGuide {
    let node = SCNNode()
    private let pillar = SCNNode()
    private let arrow = SCNNode()
    private let ringNode = SCNNode()
    private var chevs: [SCNNode] = []
    private var cum: [Float] = []
    private static let spacing: Float = 1.7
    private static let window: Float = 25
    // a beacon that reads as a light in the world, not a UI overlay. The renderer says when it's
    // night (fear, after hours, LOCKUP): then no pillar, dimmer + colder chevrons that flow slower, so the dark stays dark.
    static var night = false
    private var nightK: Float = 0
    private var shownK: Float = -1
    private var flowT: Float = 0
    private var lastTime: Float = -1
    private let chevMat = SCNMaterial()
    private let ringMat = SCNMaterial()
    private static let dayChev = uiColor(0x66F0FF)
    private static let nightChev = uiColor(0xCFE8FF)

    init() {
        node.name = "guide"
        // pillar (9 m, thin: a soft column of light over the target)
        let cyl = SCNCylinder(radius: 0.3, height: 9)
        cyl.radialSegmentCount = 20
        let pm = SCNMaterial()
        pm.lightingModel = .constant
        pm.diffuse.contents = SceneTex.beam
        pm.multiply.contents = uiColor(0xFFC83D)
        pm.blendMode = .add
        pm.isDoubleSided = true
        pm.writesToDepthBuffer = false
        cyl.firstMaterial = pm
        pillar.geometry = cyl
        pillar.renderingOrder = 30
        pillar.castsShadow = false
        node.addChildNode(pillar)
        // arrow (cone pointing down)
        let cone = SCNCone(topRadius: 0, bottomRadius: 0.4, height: 0.75)
        cone.radialSegmentCount = 4
        let am = SCNMaterial()
        am.lightingModel = .constant
        am.diffuse.contents = uiColor(0xFFD23D)
        am.emission.contents = uiColor(0xFFD23D)
        am.emission.intensity = 2.2
        cone.firstMaterial = am
        arrow.geometry = cone
        arrow.eulerAngles.x = .pi
        arrow.castsShadow = false
        node.addChildNode(arrow)
        // floor ring
        let rp = SCNPlane(width: 1, height: 1)
        let rm = ringMat
        rm.lightingModel = .constant
        rm.diffuse.contents = SceneTex.ring
        rm.multiply.contents = uiColor(0xFFC83D)
        rm.blendMode = .add
        rm.writesToDepthBuffer = false
        rm.isDoubleSided = true
        rp.firstMaterial = rm
        ringNode.geometry = rp
        ringNode.simdOrientation = simd_quatf(angle: -.pi / 2, axis: V3(1, 0, 0))
        ringNode.renderingOrder = 31
        ringNode.castsShadow = false
        node.addChildNode(ringNode)
        // chevrons share geometry + material
        let cp = SCNPlane(width: 0.8, height: 0.8)
        let cm = chevMat
        cm.lightingModel = .constant
        cm.diffuse.contents = SceneTex.chevron
        cm.multiply.contents = uiColor(0x66F0FF)
        cm.emission.contents = SceneTex.chevron
        cm.emission.intensity = 0.8
        cm.blendMode = .add
        cm.writesToDepthBuffer = false
        cm.isDoubleSided = true
        cp.firstMaterial = cm
        for _ in 0..<Int(FXGuide.window / FXGuide.spacing) + 1 {
            let n = SCNNode(geometry: cp)
            n.castsShadow = false
            n.renderingOrder = 25
            n.isHidden = true
            node.addChildNode(n)
            chevs.append(n)
        }
        cum.reserveCapacity(64)
        pillar.isHidden = true
        arrow.isHidden = true
        ringNode.isHidden = true
    }

    func update(local: LocalView, time: Float, camQ: simd_quatf, camPos: V3) {
        let dt = lastTime < 0 ? 0 : clampf(time - lastTime, 0, 0.1)
        lastTime = time
        nightK = approach(nightK, FXGuide.night ? 1 : 0, dt * 1.5)
        if abs(nightK - shownK) > 0.01 {
            shownK = nightK
            chevMat.emission.intensity = CGFloat(lerpf(0.8, 0.35, nightK))
            chevMat.multiply.contents = nightK > 0.5 ? FXGuide.nightChev : FXGuide.dayChev
            ringMat.transparency = CGFloat(lerpf(1, 0.45, nightK))
            chevMat.transparency = CGFloat(lerpf(1, 0.5, nightK))
        }
        flowT += dt * lerpf(1, 0.6, nightK)
        updateBeacon(local: local, time: time, camPos: camPos)
        updateChevrons(local: local, time: flowT)
    }

    private func updateBeacon(local: LocalView, time: Float, camPos: V3) {
        guard let t = local.guideTarget else {
            pillar.isHidden = true; arrow.isHidden = true; ringNode.isHidden = true
            return
        }
        let d = simd_length(camPos - t)
        let near = smooth01((d - 1.5) / 4)
        // the pillar fades in from 4 m out (never fills the view inside a store) and is gone at night
        let pk = saturate((d - 4) / 12) * 0.55 * (1 - nightK)
        pillar.isHidden = pk < 0.01
        arrow.isHidden = false
        ringNode.isHidden = false
        pillar.simdPosition = t + V3(0, 4.5, 0)
        pillar.opacity = CGFloat(pk)
        let k = clampf(d / 14, 1, 3)
        arrow.simdPosition = t + V3(0, (2.7 + 0.25 * sin(time * 3)) * k, 0)
        arrow.simdScale = V3(k, k, k)
        arrow.opacity = CGFloat(near)
        arrow.eulerAngles.y = time * 1.8
        let pulse = 1.2 + 0.25 * sin(time * 3.2)
        ringNode.simdPosition = t + V3(0, 0.05, 0)
        ringNode.simdScale = V3(pulse * 2.4, pulse * 2.4, 1)
        ringNode.opacity = CGFloat(0.9 * near + 0.1)
    }

    private func updateChevrons(local: LocalView, time: Float) {
        let g = local.guide
        if g.count < 2 {
            for c in chevs where !c.isHidden { c.isHidden = true }
            return
        }
        cum.removeAll(keepingCapacity: true)
        cum.append(0)
        for i in 1..<g.count { cum.append(cum[i - 1] + simd_length(g[i] - g[i - 1])) }
        let total = cum[g.count - 1]
        let window = min(total, FXGuide.window)
        let count = min(chevs.count, Int(window / FXGuide.spacing))
        if count < 1 {
            for c in chevs where !c.isHidden { c.isHidden = true }
            return
        }
        let loop = Float(count) * FXGuide.spacing
        let flow = time * 2.4
        for i in 0..<chevs.count {
            let c = chevs[i]
            if i >= count { if !c.isHidden { c.isHidden = true }; continue }
            let d = (Float(i) * FXGuide.spacing + flow).truncatingRemainder(dividingBy: loop)
            var s = 0
            while s < g.count - 2 && cum[s + 1] < d { s += 1 }
            let segLen = cum[s + 1] - cum[s]
            let f = segLen > 0.001 ? saturate((d - cum[s]) / segLen) : 0
            let a = g[s], b = g[s + 1]
            let dir3 = segLen > 0.001 ? (b - a) / segLen : V3(0, 0, -1)
            let pos = a + (b - a) * f + V3(0, 0.07, 0)
            // plane +y = travel direction, plane +z = floor normal
            let fwdv = dir3
            var upN = V3(0, 1, 0) - fwdv * fwdv.y
            let ul = simd_length(upN)
            upN = ul > 0.001 ? upN / ul : V3(0, 1, 0)
            let xAxis = simd_normalize(simd_cross(fwdv, upN))
            let m = simd_float3x3(columns: (xAxis, fwdv, upN))
            c.simdOrientation = simd_quatf(m)
            c.simdPosition = pos
            let fade = smooth01(d / 2.5) * smooth01((window - d) / 7) * (0.7 + 0.3 * sin(time * 5 - d * 0.9))
            c.opacity = CGFloat(fade)
            c.isHidden = fade < 0.02
        }
    }
}
