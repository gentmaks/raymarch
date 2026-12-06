import AppKit
import MetalKit

/// A glowing hexagon, drawn by a Metal shader in a click-through window above everything, that turns
/// around the mouse pointer while recording and transcribing: blue and slow. `busy` (transcribing) turns it faster.
/// `send` (transcribe:record_send, which presses Return) is hotter and harder: red and orange, jagged, a third
/// hexagon, and shock rings out from the pointer.
@MainActor
final class CursorHalo: NSObject, MTKViewDelegate {
    /// The window's side in points; the hexagon and its glow fit inside.
    private static let side: CGFloat = 220

    private var window: NSWindow?
    private var view: MTKView?
    private var pipeline: MTLRenderPipelineState?
    private var queue: MTLCommandQueue?
    private let start = CACurrentMediaTime()
    /// What show asked for, and what is drawn: the drawn values ease toward the asked ones, so the calm and
    /// the send hexagon blend into each other.
    private var busyTarget: Float = 0, sendTarget: Float = 0
    private var busy: Float = 0, send: Float = 0, fade: Float = 0
    /// Fading out after hide; the window goes when the fade ends.
    private var leaving = false
    /// Rotation angles, summed frame by frame, so a change of speed does not make the hexagons jump.
    private var turnA: Float = 0, turnB: Float = 0, turnC: Float = 0
    private var lastFrame = CACurrentMediaTime()
    private let radius: Float = 22

    /// Compiles the shader and makes the window ahead of time, so the first show is not late.
    func prepare() { if window == nil { _ = setUp() } }

    /// Shows the hexagon at the pointer; it follows the pointer every frame.
    func show(busy: Bool, send: Bool = false) {
        busyTarget = busy ? 1 : 0
        sendTarget = send ? 1 : 0
        guard let window, let view else { if setUp() { show(busy: busy, send: send) }; return }
        leaving = false   // shown again while fading out: fades back in from where it is
        guard view.isPaused else { return }
        fade = 0
        self.busy = busyTarget
        self.send = sendTarget
        lastFrame = CACurrentMediaTime()
        follow()
        window.orderFrontRegardless()
        view.isPaused = false
    }

    /// Fades out over 0.25 s, growing a little, so the hexagon is still there when the text lands.
    /// `now`: gone at once.
    func hide(now: Bool = false) {
        guard let view, !view.isPaused else { return }
        if now { remove() } else { leaving = true }
    }

    private func remove() {
        leaving = false
        view?.isPaused = true
        window?.orderOut(nil)
    }

    private func follow() {
        let p = NSEvent.mouseLocation, s = Self.side
        window?.setFrameOrigin(NSPoint(x: (p.x - s / 2).rounded(), y: (p.y - s / 2).rounded()))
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
        v.preferredFramesPerSecond = 120   // the display's maximum, if lower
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
        follow()
        let now = CACurrentMediaTime()
        let dt = Float(min(now - lastFrame, 0.1))
        lastFrame = now
        // In over 0.08 s, snapping in from larger, so it is there the moment the hotkey goes down.
        if leaving {
            fade = max(fade - dt / 0.25, 0)
            if fade == 0 { enc.endEncoding(); buffer.commit(); remove(); return }
        } else {
            fade = min(fade + dt / 0.08, 1)
        }
        let pop = 1 - fade
        let scale = 1 + 0.4 * pop * pop * pop
        let ease = 1 - exp(-dt / 0.15)
        busy += (busyTarget - busy) * ease
        send += (sendTarget - send) * ease
        func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
        turnA += dt * mix(mix(0.6, 1.6, busy), mix(3.1, 9.1, busy), send)
        turnB -= dt * mix(mix(0.4, 1.1, busy), mix(2.1, 6.2, busy), send)
        turnC += dt * 6
        var u: [Float] = [Float(now - start), busy, radius * scale, Float(Self.side), fade, send, turnA, turnB, turnC]
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&u, length: MemoryLayout<Float>.stride * u.count, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    // MARK: Shader

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Out { float4 position [[position]]; float2 uv; };
    struct Uniforms { float time; float busy; float radius; float side; float fade; float send; float turnA; float turnB; float turnC; };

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
        float s = u.send;
        // send: a harder, faster beat.
        float beat = mix(0.05 * sin(t * 5.0), 0.16 * pow(abs(sin(t * 7.0)), 6.0), s);
        float pulse = 1.0 + mix(u.busy, 1.0, s) * beat;
        float r = u.radius * pulse;

        // Hexagons turning against each other; the inner one smaller and fainter. Slow and calm; send turns them fast.
        float2 a = rotate(p, u.turnA);
        float2 b = rotate(p, u.turnB);
        float angle = atan2(a.y, a.x);
        // send: the outline shakes in teeth that run around it.
        float jag = s * 1.6 * sin(angle * 18.0 + t * 30.0);
        float outer = abs(hexagon(a, r + jag)) - mix(1.2, 1.8, s);
        float inner = abs(hexagon(b, r * 0.72)) - 0.7;
        float2 c = rotate(p, u.turnC + 0.5);
        float third = s > 0.001 ? abs(hexagon(c, r * 1.35)) - 0.8 : 1e3;

        // Blue, light to deep, drifting slowly around the outline; send runs hot, red to orange to magenta.
        float3 cool = mix(float3(0.2, 0.45, 1.0), float3(0.6, 0.88, 1.0), 0.5 + 0.5 * sin(angle * 2.0 + t * 1.2));
        float3 hot = mix(float3(1.0, 0.15, 0.05), float3(1.0, 0.6, 0.1), 0.5 + 0.5 * sin(angle * 3.0 + t * 8.0));
        hot = mix(hot, float3(1.0, 0.1, 0.5), 0.25 + 0.25 * sin(t * 5.0));
        float3 tint = mix(cool, hot, s);

        float line = smoothstep(1.0, 0.0, outer) + 0.6 * smoothstep(1.0, 0.0, inner) + 0.5 * s * smoothstep(1.0, 0.0, third);
        float glow = exp(-max(outer, 0.0) * mix(0.22, 0.12, s)) * mix(0.45, 0.8, s) + exp(-max(inner, 0.0) * 0.3) * 0.25;
        // send: shock rings out from the hexagon, fading as they go.
        float k = fract(t * 1.6);
        float ringR = mix(r, u.side * 0.42, k);
        float ring = s * smoothstep(2.0, 0.0, abs(hexagon(a, ringR))) * (1.0 - k) * 0.8;
        float edge = smoothstep(u.side * 0.5, u.side * 0.38, length(p));
        float alpha = clamp(line + glow + ring, 0.0, 1.0) * edge * u.fade;
        return float4(tint * alpha, alpha);
    }
    """
}
