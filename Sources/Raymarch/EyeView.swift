import AppKit

/// The eye at the right of the search bar, after the Raymarch logo. It has three parts that move apart
/// from each other: the lid (the almond shape) stays in place and blinks, the iris turns toward the mouse
/// pointer, and the pupil goes further the same way, so it slides inside the iris.
@MainActor
final class EyeView: NSView {
    /// Width of the eye for a height of 1.
    static let aspect: CGFloat = 2.4

    private let lid = CAShapeLayer()
    /// Holds the iris and the pupil, clipped to the lid's shape.
    private let ball = CALayer()
    private let clip = CAShapeLayer()
    private let iris = CAShapeLayer()
    private let pupil = CAShapeLayer()
    private var timer: Timer?
    /// Where the eye looks, -1...1 on each axis, y up; eased toward the pointer frame by frame.
    private var look = CGPoint.zero
    private var lastTick = CACurrentMediaTime()
    private var nextBlink = CACurrentMediaTime()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(lid)
        ball.mask = clip
        ball.addSublayer(iris)
        ball.addSublayer(pupil)
        layer?.addSublayer(ball)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func style(lid: NSColor, iris: NSColor, pupil: NSColor) {
        self.lid.fillColor = lid.cgColor
        self.iris.fillColor = iris.cgColor
        self.pupil.fillColor = pupil.cgColor
    }

    /// Follows the pointer and blinks while on; the panel turns it off when it closes.
    func setActive(_ on: Bool) {
        if !on {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        lastTick = CACurrentMediaTime()
        nextBlink = lastTick + .random(in: 1.5...4)
        let t = Timer(timeInterval: 1.0 / 60, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lid.frame = bounds
        ball.frame = bounds
        clip.frame = bounds
        lid.path = almond(1)
        clip.path = almond(1)
        let ir = bounds.height * 0.36, pr = bounds.height * 0.15
        for (layer, r) in [(iris, ir), (pupil, pr)] {
            layer.bounds = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)
            layer.path = CGPath(ellipseIn: layer.bounds, transform: nil)
        }
        CATransaction.commit()
        place()
    }

    /// The lid's shape: two arcs between the corners. `open` 1 is wide open, near 0 is shut.
    private func almond(_ open: CGFloat) -> CGPath {
        let w = bounds.width, h = bounds.height, mid = bounds.midY
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: mid))
        p.addQuadCurve(to: CGPoint(x: w, y: mid), control: CGPoint(x: w / 2, y: mid + h * open))
        p.addQuadCurve(to: CGPoint(x: 0, y: mid), control: CGPoint(x: w / 2, y: mid - h * open))
        p.closeSubpath()
        return p
    }

    private func place() {
        let w = bounds.width, h = bounds.height
        let c = CGPoint(x: bounds.midX + look.x * w * 0.2, y: bounds.midY + look.y * h * 0.16)
        let slide = h * 0.36 * 0.4
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        iris.position = c
        pupil.position = CGPoint(x: c.x + look.x * slide, y: c.y + look.y * slide)
        CATransaction.commit()
    }

    @objc private func tick() {
        guard let window, window.isVisible else { setActive(false); return }
        let now = CACurrentMediaTime(), dt = min(0.1, now - lastTick)
        lastTick = now
        let center = window.convertPoint(toScreen: convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil))
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - center.x, dy = mouse.y - center.y, d = hypot(dx, dy)
        // A pointer close by turns the eye a little, one far away all the way.
        let reach = d / (d + 60)
        let target = d > 0 ? CGPoint(x: dx / d * reach, y: dy / d * reach) : .zero
        let k = 1 - exp(-dt * 16)
        let next = CGPoint(x: look.x + (target.x - look.x) * k, y: look.y + (target.y - look.y) * k)
        if abs(next.x - look.x) > 0.0005 || abs(next.y - look.y) > 0.0005 {
            look = next
            place()
        }
        if now >= nextBlink {
            nextBlink = now + .random(in: 2.5...7)
            blink()
        }
    }

    private func blink() {
        for layer in [lid, clip] {
            let a = CABasicAnimation(keyPath: "path")
            a.fromValue = almond(1)
            a.toValue = almond(0.04)
            a.duration = 0.09
            a.autoreverses = true
            a.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer.add(a, forKey: "blink")
        }
    }
}
