import CoreGraphics
import Foundation
import ImageIO
import RaymarchCore
import UniformTypeIdentifiers

/// Draws the app icon from `Config.Icon`. Figures are laid out in unit coordinates over the icon's body
/// (the plate inside Apple's 1024 grid margin), y up.
enum AppIcon {
    static func image(_ icon: Config.Icon, pixels: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let s = CGFloat(pixels)
        // macOS icons sit on an 824pt plate inside the 1024 canvas.
        let inset = s * 100 / 1024
        let body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
        if let art = art(icon.style) {
            ctx.interpolationQuality = .high
            ctx.draw(art, in: body)
            return ctx.makeImage()!
        }
        let plate: CGPath
        switch icon.shape {
        case .squircle: plate = CGPath(roundedRect: body, cornerWidth: body.width * 0.225, cornerHeight: body.width * 0.225, transform: nil)
        case .circle: plate = CGPath(ellipseIn: body, transform: nil)
        case .square: plate = CGPath(rect: body, transform: nil)
        }
        ctx.addPath(plate)
        ctx.setFillColor(cg(icon.background))
        ctx.fillPath()
        ctx.addPath(plate)
        ctx.clip()
        ctx.translateBy(x: body.minX, y: body.minY)
        ctx.scaleBy(x: body.width, y: body.height)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        Figure(ctx: ctx, fg: cg(icon.foreground), accent: cg(icon.accent), bg: cg(icon.background)).draw(icon.style)
        return ctx.makeImage()!
    }

    /// The picture of a picture style; nil for a drawn figure.
    private static func art(_ style: Config.Icon.Style) -> CGImage? {
        guard let text = IconArt.png[style.rawValue], let data = Data(base64Encoded: text),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw ConfigError("cannot write \(url.path)")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw ConfigError("cannot write \(url.path)") }
    }

    /// Writes an .iconset directory for iconutil.
    static func writeIconset(_ icon: Config.Icon, to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            try writePNG(image(icon, pixels: size), to: dir.appendingPathComponent("icon_\(size)x\(size).png"))
            try writePNG(image(icon, pixels: size * 2), to: dir.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
        }
    }

    /// Every style side by side in the configured colors and shape.
    static func sheet(_ icon: Config.Icon, pixels: Int = 256) -> CGImage {
        let styles = Config.Icon.Style.allCases
        let ctx = CGContext(data: nil, width: pixels * styles.count, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (i, style) in styles.enumerated() {
            var v = icon
            v.style = style
            ctx.draw(image(v, pixels: pixels), in: CGRect(x: i * pixels, y: 0, width: pixels, height: pixels))
        }
        return ctx.makeImage()!
    }

    private static func cg(_ c: RGBA) -> CGColor {
        CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [c.r, c.g, c.b, c.a])!
    }
}

private struct Figure {
    let ctx: CGContext
    let fg, accent, bg: CGColor
    let line: CGFloat = 0.05

    func draw(_ style: Config.Icon.Style) {
        switch style {
        case .trace: trace()
        case .march: march()
        case .orbit: orbit()
        case .rings: rings()
        case .prism: prism()
        case .grid: grid()
        case .chevron: chevron()
        case .sphere: sphere()
        case .eyeLight, .eyeGreen, .eyeDark: break   // pictures, drawn by AppIcon.image
        }
    }

    /// Four sphere-tracing steps toward a sloped surface. Each circle is tangent to the surface,
    /// and its radius is the distance advanced along the ray to the next sample.
    func trace() {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // Use the same coordinates as the Figma study, with the plate filling the 8...192 area.
        ctx.translateBy(x: 0, y: 1)
        ctx.scaleBy(x: 1, y: -1)
        ctx.scaleBy(x: 1 / 184, y: 1 / 184)
        ctx.translateBy(x: -8, y: -8)
        ctx.translateBy(x: 100, y: 100)
        ctx.rotate(by: -35 * .pi / 180)
        ctx.translateBy(x: -100, y: -100)

        let slope: CGFloat = 0.48, end: CGFloat = 149
        var x: CGFloat = 57
        var positions: [CGFloat] = []
        for i in 0..<4 {
            let radius = (end - x) * slope / sqrt(1 + slope * slope)
            ring(CGPoint(x: x, y: 100), radius, fg, width: 2.3, alpha: 0.42 + CGFloat(i) * 0.08)
            positions.append(x)
            x += radius
        }
        stroke([CGPoint(x: 42, y: 100), CGPoint(x: end, y: 100)], fg, width: 3.5)
        for position in positions { disc(CGPoint(x: position, y: 100), 2.4, fg) }
        stroke([CGPoint(x: 75, y: 100 + slope * (75 - end)),
                CGPoint(x: 174, y: 100 + slope * (174 - end))], accent, width: 4)
        disc(CGPoint(x: end, y: 100), 6.5, accent)
    }

    /// Sphere tracing: each step along the ray is as long as the distance to the surface, drawn as a circle.
    func march() {
        let target = CGPoint(x: 0.65, y: 0.65), r: CGFloat = 0.14
        let dir = CGPoint(x: -cos(CGFloat.pi / 4), y: -sin(CGFloat.pi / 4))
        let at = { (d: CGFloat) in CGPoint(x: target.x + dir.x * (r + d), y: target.y + dir.y * (r + d)) }
        let steps: [CGFloat] = [0.27, 0.14, 0.07]
        for d in steps { ring(at(d), d, fg, width: line * 0.5, alpha: 0.5) }
        stroke([at(steps[0]), at(0)], fg)
        disc(target, r, accent)
        for d in steps { disc(at(d), line * 0.9, fg) }
    }

    func orbit() {
        ring(CGPoint(x: 0.5, y: 0.5), 0.3, fg, width: line)
        disc(CGPoint(x: 0.5, y: 0.5), 0.13, fg)
        let a = CGFloat.pi / 4
        disc(CGPoint(x: 0.5 + 0.3 * cos(a), y: 0.5 + 0.3 * sin(a)), 0.075, accent)
    }

    func rings() {
        for r in [0.33, 0.23] as [CGFloat] { ring(CGPoint(x: 0.5, y: 0.5), r, fg, width: line) }
        disc(CGPoint(x: 0.5, y: 0.5), 0.1, accent)
    }

    /// A ray enters a triangle and leaves as the accent.
    func prism() {
        let a = CGPoint(x: 0.5, y: 0.75), b = CGPoint(x: 0.26, y: 0.33), c = CGPoint(x: 0.74, y: 0.33)
        stroke([CGPoint(x: 0.08, y: 0.42), CGPoint(x: 0.4, y: 0.54)], fg)
        stroke([CGPoint(x: 0.6, y: 0.52), CGPoint(x: 0.92, y: 0.4)], accent)
        stroke([a, b, c, a], fg)
    }

    func grid() {
        for i in 0..<3 { for j in 0..<3 {
            let p = CGPoint(x: 0.27 + CGFloat(i) * 0.23, y: 0.27 + CGFloat(j) * 0.23)
            disc(p, 0.07, i == 2 && j == 2 ? accent : fg)
        } }
    }

    /// A shell prompt.
    func chevron() {
        stroke([CGPoint(x: 0.26, y: 0.66), CGPoint(x: 0.44, y: 0.5), CGPoint(x: 0.26, y: 0.34)], fg, width: line * 1.4)
        stroke([CGPoint(x: 0.54, y: 0.34), CGPoint(x: 0.74, y: 0.34)], accent, width: line * 1.4)
    }

    /// A lit sphere drawn as a crescent.
    func sphere() {
        let c = CGPoint(x: 0.5, y: 0.5)
        disc(c, 0.3, fg)
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: c.x - 0.3, y: c.y - 0.3, width: 0.6, height: 0.6))
        ctx.clip()
        disc(CGPoint(x: c.x + 0.12, y: c.y - 0.1), 0.3, accent)
        ctx.restoreGState()
    }

    private func disc(_ c: CGPoint, _ r: CGFloat, _ color: CGColor) {
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }

    private func ring(_ c: CGPoint, _ r: CGFloat, _ color: CGColor, width: CGFloat, alpha: CGFloat = 1) {
        ctx.setStrokeColor(color.copy(alpha: color.alpha * alpha)!)
        ctx.setLineWidth(width)
        ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }

    private func stroke(_ points: [CGPoint], _ color: CGColor, width: CGFloat? = nil) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width ?? line)
        ctx.addLines(between: points)
        ctx.strokePath()
    }
}
