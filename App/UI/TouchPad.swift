import SwiftUI
import UIKit

// ONE UIKit view for the two analog controls so both thumbs work at once: a floating joystick in the left half
// (push to the edge = sprint) and a look pad in the right half.

final class PadView: UIView {
    var input: InputBox?
    var sensitivity: Float = 1
    var invertY = false
    /// Hide the dashed idle joystick ring (patrol car driver: the steering slider sits there).
    var hideIdle = false { didSet { if hideIdle != oldValue { showStick(moveTouch != nil) } } }

    private var moveTouch: UITouch?
    private var lookTouch: UITouch?
    private var origin = CGPoint.zero
    private var lookLast = CGPoint.zero
    private var sprinting = false
    private let radius: CGFloat = 62

    private let idleRing = CAShapeLayer()
    private let baseRing = CAShapeLayer()
    private let knob = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isOpaque = false
        for l in [idleRing, baseRing, knob] { layer.addSublayer(l) }
        idleRing.fillColor = UIColor.white.withAlphaComponent(0.05).cgColor
        idleRing.strokeColor = UIColor.white.withAlphaComponent(0.22).cgColor
        idleRing.lineWidth = 2
        idleRing.lineDashPattern = [6, 6]
        baseRing.fillColor = UIColor.white.withAlphaComponent(0.10).cgColor
        baseRing.strokeColor = UIColor.white.withAlphaComponent(0.45).cgColor
        baseRing.lineWidth = 3
        baseRing.opacity = 0
        knob.fillColor = UIColor.white.withAlphaComponent(0.55).cgColor
        knob.strokeColor = UIColor.white.withAlphaComponent(0.9).cgColor
        knob.lineWidth = 2
        knob.opacity = 0
    }
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let c = CGPoint(x: min(bounds.width * 0.18, 120) + 20, y: bounds.height - 105)
        idleRing.path = UIBezierPath(ovalIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)).cgPath
        baseRing.path = UIBezierPath(ovalIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)).cgPath
        knob.path = UIBezierPath(ovalIn: CGRect(x: -26, y: -26, width: 52, height: 52)).cgPath
        CATransaction.commit()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        if newWindow == nil { releaseAll() }
    }

    private func releaseAll() {
        moveTouch = nil; lookTouch = nil; sprinting = false
        input?.setMove(.zero, sprint: false)
        showStick(false)
    }

    private func showStick(_ on: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        baseRing.opacity = on ? 1 : 0
        knob.opacity = on ? 1 : 0
        idleRing.opacity = on || hideIdle ? 0 : 1
        CATransaction.commit()
    }

    private func updateStick(_ p: CGPoint) {
        var dx = p.x - origin.x, dy = p.y - origin.y
        let d = hypot(dx, dy)
        if d > radius {
            // the base trails the finger so the stick never "runs out" of room
            let k = (d - radius) / d
            origin.x += dx * k; origin.y += dy * k
            dx = p.x - origin.x; dy = p.y - origin.y
        }
        let m = min(1, hypot(dx, dy) / radius)
        var vx = Float(dx / radius), vy = Float(-dy / radius)
        if m < 0.12 { vx = 0; vy = 0 }
        if sprinting { if m < 0.8 { sprinting = false } } else if m > 0.95 { sprinting = true }
        input?.setMove(V2(vx, vy), sprint: sprinting)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        baseRing.position = origin
        knob.position = CGPoint(x: origin.x + dx, y: origin.y + dy)
        knob.fillColor = (sprinting ? UIColor(red: 1, green: 0.77, blue: 0.24, alpha: 0.85) : UIColor.white.withAlphaComponent(0.55)).cgColor
        baseRing.strokeColor = (sprinting ? UIColor(red: 1, green: 0.77, blue: 0.24, alpha: 0.9) : UIColor.white.withAlphaComponent(0.45)).cgColor
        CATransaction.commit()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let p = t.location(in: self)
            if p.x < bounds.midX {
                if moveTouch == nil {
                    moveTouch = t; origin = p; sprinting = false
                    showStick(true)
                    updateStick(p)
                }
            } else if lookTouch == nil {
                lookTouch = t; lookLast = p
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let p = t.location(in: self)
            if t === moveTouch {
                updateStick(p)
            } else if t === lookTouch {
                let s = CGFloat(sensitivity)
                let dx = (p.x - lookLast.x) * s, dy = (p.y - lookLast.y) * s * (invertY ? -1 : 1)
                lookLast = p
                input?.addLook(V2(Float(dx), Float(dy)))
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }

    private func finish(_ touches: Set<UITouch>) {
        for t in touches {
            if t === moveTouch {
                moveTouch = nil; sprinting = false
                input?.setMove(.zero, sprint: false)
                showStick(false)
            } else if t === lookTouch {
                lookTouch = nil
            }
        }
    }
}

struct TouchPad: UIViewRepresentable {
    let input: InputBox
    let sensitivity: Float
    let invertY: Bool
    var hideIdle = false
    func makeUIView(context: Context) -> PadView {
        let v = PadView()
        v.input = input
        v.sensitivity = sensitivity
        v.invertY = invertY
        v.hideIdle = hideIdle
        return v
    }
    func updateUIView(_ v: PadView, context: Context) {
        v.input = input
        v.sensitivity = sensitivity
        v.invertY = invertY
        v.hideIdle = hideIdle
    }
}
