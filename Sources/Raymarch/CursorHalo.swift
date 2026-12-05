import AppKit
import MetalKit

/// A glowing hexagon, drawn by a Metal shader in a click-through window above everything, that turns
/// around the mouse pointer while recording and transcribing. `busy` (transcribing) turns it faster and makes it pulse.
@MainActor
final class CursorHalo: NSObject, MTKViewDelegate {
    /// The window's side in points; the hexagon and its glow fit inside.
    private static let side: CGFloat = 220

    private var window: NSWindow?
    private var view: MTKView?
    private var pipeline: MTLRenderPipelineState?
    private var queue: MTLCommandQueue?
    private let start = CACurrentMediaTime()
    private var busy: Float = 0, fade: Float = 0
    private let radius: Float = 22

    /// Shows the hexagon at the pointer; it follows the pointer every frame.
    func show(busy: Bool) {
        self.busy = busy ? 1 : 0
        guard let window, let view else { if setUp() { show(busy: busy) }; return }
        guard view.isPaused else { return }
        fade = 0
        follow()
        window.orderFrontRegardless()
        view.isPaused = false
    }

    func hide() {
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
        follow()
        fade = min(fade + 1 / 12, 1)
        var u: [Float] = [Float(CACurrentMediaTime() - start), busy, radius, Float(Self.side), fade, 0, 0, 0]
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
