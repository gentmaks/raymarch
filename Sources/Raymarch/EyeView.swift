import AppKit

/// The eye at the right of the search bar, after the Raymarch logo. It has three parts that move apart
/// from each other: the lid (the almond outline) stays in place, the iris turns toward the mouse pointer, and
/// the pupil goes further the same way, so it slides inside the iris. One color: the lid's line and the iris
/// are in it, and the pupil is a hole in the iris. While transcribe records and transcribes (`busy`), the
/// color is appearance.eye_recording and the eye glows in it.
@MainActor
final class EyeView: NSView {
    /// Width of the eye for a height of 1.
    static let aspect: CGFloat = 2.4
    /// Transcribe records or transcribes; set by TranscribeExtension.
    static var busy = false {
        didSet { if busy != oldValue { NotificationCenter.default.post(name: busyChanged, object: nil) } }
    }
    private static let busyChanged = Notification.Name("EyeView.busyChanged")
    private var color = NSColor.gray, hole = NSColor.black, recording: NSColor?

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
        layer?.masksToBounds = false
        NotificationCenter.default.addObserver(self, selector: #selector(paint), name: Self.busyChanged, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// `color` draws the lid's line and the iris; `hole` (the background) fills the pupil.
    /// `recording` replaces `color` while transcribe is busy, with a glow; nil = no change.
    func style(color: NSColor, hole: NSColor, recording: NSColor?) {
        self.color = color
        self.hole = hole
        self.recording = recording
        paint()
    }

    @objc private func paint() {
        let glow = Self.busy ? recording : nil, c = (glow ?? color).cgColor
        lid.fillColor = nil
        lid.strokeColor = c
        lid.lineJoin = .round
        iris.fillColor = c
        pupil.fillColor = hole.cgColor
        guard let layer else { return }
        layer.shadowColor = c
        layer.shadowOffset = .zero
        layer.shadowRadius = max(3, bounds.height * 0.3)
        layer.shadowOpacity = glow == nil ? 0 : 1
        layer.removeAnimation(forKey: "glow")
        if glow != nil {
            // The glow breathes while the recording goes on.
            let pulse = CABasicAnimation(keyPath: "shadowOpacity")
            pulse.fromValue = 1
            pulse.toValue = 0.45
            pulse.duration = 0.8
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(pulse, forKey: "glow")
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
