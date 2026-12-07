import AppKit

/// The eye at the right of the search bar, after the Raymarch logo. It has three parts that move apart
/// from each other: the lid (the almond outline) stays in place, the iris turns toward the mouse pointer, and
/// the pupil goes further the same way, so it slides inside the iris. One color: the lid's line and the iris
/// are in it, and the pupil is a hole in the iris. While transcribe records and transcribes, the pupil glows:
/// in appearance.eye_recording, and in eye_sending for record_send, as the hexagon at the pointer does.
@MainActor
final class EyeView: NSView {
    /// Width of the eye for a height of 1.
    static let aspect: CGFloat = 2.4
    enum State { case idle, recording, sending }
    /// What transcribe does; set by TranscribeExtension.
    static var state = State.idle {
        didSet { if state != oldValue { NotificationCenter.default.post(name: busyChanged, object: nil) } }
    }
    private static let busyChanged = Notification.Name("EyeView.busyChanged")
    private var color = NSColor.gray, hole = NSColor.black, recording: NSColor?, sending: NSColor?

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

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        ball.mask = clip
        ball.addSublayer(iris)
        ball.addSublayer(pupil)
        layer?.addSublayer(ball)
        layer?.addSublayer(lid)
        NotificationCenter.default.addObserver(self, selector: #selector(paint), name: Self.busyChanged, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// `color` draws the lid's line and the iris; `hole` (the background) fills the pupil.
    /// While transcribe is busy the pupil is in `recording`, or in `sending` for record_send, and glows; nil = no change.
    func style(color: NSColor, hole: NSColor, recording: NSColor?, sending: NSColor?) {
        self.color = color
        self.hole = hole
        self.recording = recording
        self.sending = sending
        lid.fillColor = nil
        lid.strokeColor = color.cgColor
        lid.lineJoin = .round
        iris.fillColor = color.cgColor
        paint()
    }

    @objc private func paint() {
        let glow: NSColor? = switch Self.state {
        case .idle: nil
        case .recording: recording
        case .sending: sending ?? recording
        }
        // Gently from one color to the next, as the hexagon goes from blue to red.
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.7)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        pupil.fillColor = (glow ?? hole).cgColor
        pupil.shadowColor = (glow ?? hole).cgColor
        pupil.shadowOffset = .zero
        pupil.shadowRadius = max(2, bounds.height * 0.2)
        pupil.shadowOpacity = glow == nil ? 0 : 1
        CATransaction.commit()
        if glow == nil {
            pupil.removeAnimation(forKey: "glow")
        } else if pupil.animation(forKey: "glow") == nil {
            // The glow breathes while the recording goes on.
            let pulse = CABasicAnimation(keyPath: "shadowOpacity")
            pulse.fromValue = 1
            pulse.toValue = 0.45
            pulse.duration = 0.8
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pupil.add(pulse, forKey: "glow")
        }
    }

    /// Follows the pointer while on; the panel turns it off when it closes.
    func setActive(_ on: Bool) {
        if !on {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        lastTick = CACurrentMediaTime()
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
        lid.lineWidth = max(1, (bounds.height / 16).rounded())
        lid.path = almond()
        clip.path = almond()
        let ir = bounds.height * 0.36, pr = bounds.height * 0.15
        for (layer, r) in [(iris, ir), (pupil, pr)] {
            layer.bounds = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)
            layer.path = CGPath(ellipseIn: layer.bounds, transform: nil)
        }
        CATransaction.commit()
        place()
    }

    /// The lid's shape: two arcs between the corners, with room for the line inside the bounds.
    private func almond() -> CGPath {
        let inset = lid.lineWidth, w = bounds.width, h = bounds.height - inset, mid = bounds.midY
        let p = CGMutablePath()
        p.move(to: CGPoint(x: inset, y: mid))
        p.addQuadCurve(to: CGPoint(x: w - inset, y: mid), control: CGPoint(x: w / 2, y: mid + h))
        p.addQuadCurve(to: CGPoint(x: inset, y: mid), control: CGPoint(x: w / 2, y: mid - h))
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
    }
}
