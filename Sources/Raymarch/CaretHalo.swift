import AppKit
import ApplicationServices
import MetalKit

/// A glowing hexagon, drawn by a Metal shader in a click-through window above everything, that turns
/// around the text caret of the focused field, so it is clear where a transcription will go.
/// `busy` (transcribing) turns it faster and makes it pulse.
@MainActor
final class CaretHalo: NSObject, MTKViewDelegate {
    /// The window's side in points; the hexagon and its glow fit inside.
    private static let side: CGFloat = 220

    private var window: NSWindow?
    private var view: MTKView?
    private var pipeline: MTLRenderPipelineState?
    private var queue: MTLCommandQueue?
    private var tracker: Timer?
    private let start = CACurrentMediaTime()
    private var busy: Float = 0, radius: Float = 24, fade: Float = 0

    /// Shows the hexagon at the caret, following it while it moves.
    func show(busy: Bool) {
        self.busy = busy ? 1 : 0
        guard window != nil || setUp() else { return }
        if tracker == nil {
            fade = 0
            follow()
            tracker = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.follow() }
            }
        }
    }

    func hide() {
        tracker?.invalidate()
        tracker = nil
        view?.isPaused = true
        window?.orderOut(nil)
    }

    /// Moves the window over the caret, or hides it when there is no caret to find.
    private func follow() {
        guard let window, let view, let caret = Self.caret() else { window?.orderOut(nil); view?.isPaused = true; return }
        radius = Float(min(max(caret.height * 1.1, 16), 60))
        let s = Self.side
        window.setFrame(NSRect(x: caret.midX - s / 2, y: caret.midY - s / 2, width: s, height: s), display: false)
        if !window.isVisible { window.orderFrontRegardless() }
        view.isPaused = false
    }

    private func setUp() -> Bool {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return false }
        do {
            let lib = try device.makeLibrary(source: Self.shader, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: "halo_vertex")
            d.fragmentFunction = lib.makeFunction(name: "halo_fragment")
            let c = d.colorAttachments[0]!
            c.pixelFormat = .bgra8Unorm
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.sourceAlphaBlendFactor = .one
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try device.makeRenderPipelineState(descriptor: d)
        } catch {
            NSLog("raymarch: transcribe: caret effect shader failed: \(error)")
            return false
        }
        self.queue = queue
        let rect = NSRect(x: 0, y: 0, width: Self.side, height: Self.side)
        let v = MTKView(frame: rect, device: device)
        v.colorPixelFormat = .bgra8Unorm
        v.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        v.layer?.isOpaque = false
        v.preferredFramesPerSecond = 60
        v.isPaused = true
        v.delegate = self
        let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.isReleasedWhenClosed = false
        w.contentView = v
        window = w
        view = v
        return true
    }

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { render(view) }
    }

    private func render(_ view: MTKView) {
        guard let pipeline, let queue, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer(), let enc = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        fade = min(fade + 1 / 12, 1)
        var u: [Float] = [Float(CACurrentMediaTime() - start), busy, radius, Float(Self.side), fade, 0, 0, 0]
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&u, length: MemoryLayout<Float>.stride * u.count, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    // MARK: Caret

    /// The caret of the focused field in screen coordinates (origin at the bottom left), from Accessibility:
    /// the bounds of the selected text, else of the character at or before the caret, else a small field's frame.
    /// Bounds of an empty range are a last resort: AppKit gives them one line too high.
    private static func caret() -> NSRect? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        let field = ref as! AXUIElement
        var rect: CGRect?
        defer { if rect == nil { exposeText(of: field) } }
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
           let rangeRef, CFGetTypeID(rangeRef) == AXValueGetTypeID() {
            var range = CFRange()
            AXValueGetValue(rangeRef as! AXValue, .cfRange, &range)
            rect = range.length > 0 ? bounds(field, range) : caret(field, at: range.location)
        }
        if rect == nil, let f = frame(field), f.height <= 120 { rect = f }
        guard let rect, let primary = NSScreen.screens.first else { return nil }
        return NSRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Apps asked to build their full Accessibility tree, by process id, and when.
    private static var exposed: [pid_t: CFTimeInterval] = [:]

    /// Chromium browsers (Helium, Chrome, Arc) and Electron apps build the Accessibility tree of web content,
    /// and so expose the caret, only when asked. `AXManualAccessibility` asks without side effects;
    /// `AXEnhancedUserInterface`, set only when that is not enough, can slow window moves in some apps.
    private static func exposeText(of field: AXUIElement) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(field, &pid) == .success, pid != getpid() else { return }
        let now = CACurrentMediaTime()
        let app = AXUIElementCreateApplication(pid)
        switch exposed[pid] {
        case nil:
            exposed[pid] = now
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        case let t? where t > 0 && now - t > 0.5:
            exposed[pid] = 0
            guard let bundle = NSRunningApplication(processIdentifier: pid)?.bundleURL, isChromium(bundle) else { return }
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        default: break
        }
    }

    /// A Chromium or Electron app: it carries "<Product> Framework.framework", as they all do.
    private static func isChromium(_ bundle: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: bundle.appendingPathComponent("Contents/Frameworks").path)) ?? []
        return names.contains { $0.hasSuffix(" Framework.framework") }
    }

    /// A zero-width rect at character index `i`, in Accessibility coordinates (origin at the top left).
    private static func caret(_ field: AXUIElement, at i: Int) -> CGRect? {
        if let r = bounds(field, CFRange(location: i, length: 1)) {
            return CGRect(x: r.minX, y: r.minY, width: 0, height: r.height)
        }
        if i > 0, let r = bounds(field, CFRange(location: i - 1, length: 1)) {
            // After a final newline the caret is at the start of the next line.
            if text(field, CFRange(location: i - 1, length: 1)) == "\n" {
                let left = bounds(field, CFRange(location: 0, length: 1))?.minX ?? r.minX
                return CGRect(x: left, y: r.maxY, width: 0, height: r.height)
            }
            return CGRect(x: r.maxX, y: r.minY, width: 0, height: r.height)
        }
        return bounds(field, CFRange(location: i, length: 0))
    }

    private static func text(_ field: AXUIElement, _ range: CFRange) -> String? {
        var range = range
        guard let arg = AXValueCreate(.cfRange, &range) else { return nil }
        var out: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute as CFString, arg, &out) == .success else { return nil }
        return out as? String
    }

    private static func bounds(_ field: AXUIElement, _ range: CFRange) -> CGRect? {
        var range = range
        guard let arg = AXValueCreate(.cfRange, &range) else { return nil }
        var out: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(field, kAXBoundsForRangeParameterizedAttribute as CFString, arg, &out) == .success,
              let out, CFGetTypeID(out) == AXValueGetTypeID() else { return nil }
        var r = CGRect.zero
        AXValueGetValue(out as! AXValue, .cgRect, &r)
        return r.height > 0 ? r : nil
    }

    private static func frame(_ field: AXUIElement) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(field, kAXSizeAttribute as CFString, &s) == .success,
              let p, let s else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &origin)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return size.height > 0 ? CGRect(origin: origin, size: size) : nil
    }

    // MARK: Shader

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Out { float4 position [[position]]; float2 uv; };
    struct Uniforms { float time; float busy; float radius; float side; float fade; };

    vertex Out halo_vertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        Out o;
        o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
        o.uv = p;
        return o;
    }

    // Signed distance to a regular hexagon of inner radius r.
    float hexagon(float2 p, float r) {
        const float3 k = float3(-0.866025404, 0.5, 0.577350269);
        p = abs(p);
        p -= 2.0 * min(dot(k.xy, p), 0.0) * k.xy;
        p -= float2(clamp(p.x, -k.z * r, k.z * r), r);
        return length(p) * sign(p.y);
    }

    float2 rotate(float2 p, float a) {
        float c = cos(a), s = sin(a);
        return float2(c * p.x - s * p.y, s * p.x + c * p.y);
    }

    fragment float4 halo_fragment(Out in [[stage_in]], constant Uniforms& u [[buffer(0)]]) {
        float2 p = (in.uv - 0.5) * u.side;
        float t = u.time;
        float pulse = 1.0 + u.busy * 0.08 * sin(t * 9.0);
        float r = u.radius * pulse;

        // Two hexagons turning against each other; the inner one smaller and fainter.
        float2 a = rotate(p, t * mix(1.2, 3.5, u.busy));
        float2 b = rotate(p, -t * mix(0.8, 2.4, u.busy));
        float outer = abs(hexagon(a, r)) - 1.2;
        float inner = abs(hexagon(b, r * 0.72)) - 0.7;

        // Colour runs around the outline and drifts with time.
        float angle = atan2(a.y, a.x);
        float3 hue = 0.5 + 0.5 * cos(angle + t * 2.0 + float3(0.0, 2.1, 4.2));
        float3 tint = mix(hue, float3(0.55, 0.85, 1.0), 0.35);

        float line = smoothstep(1.0, 0.0, outer) + 0.6 * smoothstep(1.0, 0.0, inner);
        float glow = exp(-max(outer, 0.0) * 0.18) * 0.55 + exp(-max(inner, 0.0) * 0.3) * 0.25;
        float edge = smoothstep(u.side * 0.5, u.side * 0.38, length(p));
        float alpha = clamp(line + glow, 0.0, 1.0) * edge * u.fade;
        return float4(tint * alpha, alpha);
    }
    """
}
