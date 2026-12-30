import SceneKit
import UIKit
import simd

// The parking-lot monster's glowing eyes ride its HEAD BONE, so they stay on the face when the mocap leans, runs or
// roars. CharacterNode.buildMesh adds
// `CharMeshProps.monsterEyes` to the monster's head bone; NightFX drives the shared material + light every frame
// (ignite when it stands up, blink, brighter while it roars). Only one monster exists at a time, so the material and
// the light are shared statics. A procedural (non-mesh) monster keeps NightFX's own root-placed eyes as a fallback.

enum MonsterEyes {
    static let color: UInt32 = 0xFF2A10
    static let glow: CGFloat = 2.6                      // emission at full burn (blooms)
    static let lightLumens: CGFloat = 80                // tiers S + A: red light on whatever it faces (your face)

    /// Shared by both eyes (and the fallback eyes): `apply` dims it, never MatLib's cached emissive.
    static let material: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = uiColor(color)
        m.emission.contents = uiColor(color)
        m.emission.intensity = glow
        return m
    }()

    /// A forward spot from the eyes: it lights what the monster faces (your face when it grabs you), never its own
    /// body (a dark silhouette with two red points; an omni light would paint the whole monster red).
    static let light: SCNLight = {
        let l = SCNLight()
        l.type = .spot
        l.spotInnerAngle = 30
        l.spotOuterAngle = 80
        l.color = UIColor(red: 1, green: 0.16, blue: 0.06, alpha: 1)
        l.intensity = lightLumens
        l.attenuationStartDistance = 0.2
        l.attenuationEndDistance = 2.5
        l.castsShadow = false
        return l
    }()

    /// The head-bone eyes of the monster that is on screen now (nil = no mesh monster: NightFX shows its fallback).
    static weak var node: SCNNode?
    /// Its two eye spheres (scaled up with distance so they stay two red points at the 30-40 m glimpse range).
    static weak var eyeA: SCNNode?
    static weak var eyeB: SCNNode?
    fileprivate static var lastScale: Float = 1

    private static var lastK: Float = -1
    private static var lastGlow: Float = -1
    private static var lastLight: Float = -1

    /// k 0...1 = how open / lit the eyes are (0 = hidden), glowMul = extra burn (roar), lightMul = light scale.
    static func apply(k: Float, glowMul: Float, lightMul: Float, scale: Float = 1) {
        if abs(scale - lastScale) > 0.02 {
            lastScale = scale
            let s = V3(1.3, 0.72, 0.6) * scale
            eyeA?.simdScale = s
            eyeB?.simdScale = s
        }
        let hidden = k < 0.02
        if let n = node, n.isHidden != hidden { n.isHidden = hidden }
        if abs(k - lastK) > 0.004 {
            lastK = k
            material.diffuse.intensity = CGFloat(min(1, k))
        }
        let g = k * glowMul
        if abs(g - lastGlow) > 0.004 {
            lastGlow = g
            material.emission.intensity = glow * CGFloat(g)
        }
        let li = k * lightMul
        if abs(li - lastLight) > 0.004 {
            lastLight = li
            light.intensity = lightLumens * CGFloat(li)
        }
    }

    /// Two almond-shaped glowing spheres (radius 0.024) for the fallback / the head bone.
    static func pair(spacing: Float, radius: Float) -> SCNNode {
        let n = SCNNode()
        n.name = "monsterEyes"
        for sx in [-spacing, spacing] {
            let s = SCNSphere(radius: CGFloat(radius))
            s.segmentCount = 10
            s.firstMaterial = material
            let e = SCNNode(geometry: s)
            e.simdPosition = V3(sx, 0, 0)
            e.simdScale = V3(1.3, 0.72, 0.6)
            e.castsShadow = false
            n.addChildNode(e)
        }
        n.castsShadow = false
        return n
    }
}

extension CharMeshProps {
    /// The monster's eyes on its head bone (mon_parking: head 0.36 m tall, eye sockets ~0.17 m above the head joint,
    /// 0.044 m either side of the middle and ~0.17 m in front of it, measured from the .rcmesh head vertices).
    /// Node frame = the model frame at rest (y up, -z forward), so the offsets read as face offsets.
    static func monsterEyes(_ m: CharModel, quality: GraphicsQuality) -> SCNNode {
        let root = SCNNode()
        let i = m.local[CharModel.B.head]
        root.simdOrientation = i >= 0 ? m.restWorldQ[i].inverse : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        root.castsShadow = false
        let s = m.height / 2.6                         // the measurements are for the 2.6 m monster
        let eyes = MonsterEyes.pair(spacing: 0.044 * s, radius: 0.024 * s)
        eyes.simdPosition = V3(0, 0.172, -0.172) * s
        root.addChildNode(eyes)
        MonsterEyes.eyeA = eyes.childNodes.first
        MonsterEyes.eyeB = eyes.childNodes.last
        MonsterEyes.lastScale = 1
        if quality != .low {
            let l = SCNNode()
            l.light = MonsterEyes.light
            l.simdPosition = V3(0, 0.172, -0.2) * s      // at the eyes, shining forward (spot: local -z = the face's front)
            root.addChildNode(l)
        }
        MonsterEyes.node = root
        return root
    }
}
