import CGdiPlus
import Foundation
import ScreenshotCore

/// Text measurement and fonts for annotations. One shared instance: measuring needs
/// a GDI+ surface, and the model asks for sizes often (hit-testing, handles).
final class TextMetrics {
    static let shared = TextMetrics()

    private let surface = PixelBuffer(width: 1, height: 1)
    private let bitmap: GpBitmap?
    private let graphics: GpGraphics?
    private var fonts: [Int: GpFont] = [:]
    private var sizes: [String: CGSize] = [:]

    private init() {
        bitmap = GpBitmap(wrapping: surface)
        graphics = bitmap.flatMap { GpGraphics(bitmap: $0) }
    }

    /// Annotation font at `size` pixels (cached per hundredth of a pixel).
    func font(size: CGFloat) -> GpFont? {
        let key = Int((size * 100).rounded())
        if let font = fonts[key] { return font }
        guard let font = GpFont.annotation(size: size) else { return nil }
        if fonts.count > 64 { fonts.removeAll() }
        fonts[key] = font
        return font
    }

    /// The `TextMeasurer` for EditorModel: size of `string` drawn at `fontSize` pixels.
    func measure(_ string: String, fontSize: CGFloat) -> CGSize {
        let key = "\(Int((fontSize * 100).rounded()))|\(string)"
        if let size = sizes[key] { return size }
        guard let graphics, let font = font(size: fontSize) else {
            // No GDI+: a rough estimate keeps hit-testing usable.
            return CGSize(width: CGFloat(string.count) * fontSize * 0.6, height: fontSize * 1.2)
        }
        let size = graphics.measure(string, font: font)
        if sizes.count > 512 { sizes.removeAll() }
        sizes[key] = size
        return size
    }
}

/// Draws annotations into a PixelBuffer in image pixels (top-left origin): the
/// Windows counterpart of the Mac's Core Graphics AnnotationRenderer. The same code
/// paints the editor canvas and the exported PNG, so they match.
final class AnnotationPainter {
    let base: PixelBuffer
    let scale: CGFloat
    /// Whole screenshot pixellated once; pixellate annotations reveal a part of it.
    private(set) lazy var pixellated: PixelBuffer = {
        let block = Int((RenderMetrics.pixelBlockSizePoints * max(scale, 1)).rounded())
        return base.pixellated(blockSize: block)
    }()

    init(base: PixelBuffer, scale: CGFloat) {
        self.base = base
        self.scale = scale
    }

    /// Screenshot + annotations, exactly what Copy and Save produce.
    func renderFinal(_ annotations: [Annotation]) -> PixelBuffer {
        let target = base.copy()
        draw(annotations, into: target)
        return target
    }

    /// Draws `annotations`, bottom to top, over whatever `target` holds.
    func draw(_ annotations: [Annotation], into target: PixelBuffer) {
        guard !annotations.isEmpty, let bitmap = GpBitmap(wrapping: target), let g = GpGraphics(bitmap: bitmap) else { return }
        for annotation in annotations {
            draw(annotation, g: g, target: target)
        }
        g.flush()
    }

    private func draw(_ annotation: Annotation, g: GpGraphics, target: PixelBuffer) {
        let color = annotation.color.argb32
        let width = annotation.lineWidth
        switch annotation.shape {
        case let .arrow(start, end):
            // Shaft stops inside the head so the round cap doesn't poke through the tip.
            guard let arrow = RenderMetrics.arrow(from: start, to: end, lineWidth: width) else { return }
            g.line(start, arrow.shaftEnd, color, width: width, roundCaps: true)
            g.fillPolygon([arrow.tip, arrow.left, arrow.right], color)

        case let .rectangle(rect):
            g.stroke(rect, color, width: width, roundJoin: true)

        case let .pen(points):
            guard let first = points.first else { return }
            if points.count == 1 {
                let r = width / 2
                g.fillEllipse(CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2), color)
            } else {
                g.polyline(points, color, width: width)
            }

        case let .text(string, origin, fontSize):
            drawText(string, origin: origin, fontSize: fontSize, color: color, g: g, target: target)

        case let .highlight(rect):
            // Multiply darkens underlying pixels by the colour, like a real highlighter.
            g.flush()
            target.multiply(rect, color: annotation.color, alpha: RenderMetrics.highlightAlpha)

        case let .blur(rect):
            g.flush()
            target.reveal(pixellated, in: rect)
        }
    }

    /// Text with the same soft drop shadow as the Mac (35% black, 1 px down, blur
    /// fontSize / 12), done in software: GDI+ has no shadows.
    private func drawText(_ string: String, origin: CGPoint, fontSize: CGFloat, color: UInt32, g: GpGraphics, target: PixelBuffer) {
        guard let font = TextMetrics.shared.font(size: fontSize) else { return }
        let size = TextMetrics.shared.measure(string, fontSize: fontSize)
        let blur = fontSize / RenderMetrics.textShadowBlurDivisor
        let pad = Int((blur * 2).rounded(.up)) + 2
        let w = Int(size.width.rounded(.up)) + 2 * pad, h = Int(size.height.rounded(.up)) + 2 * pad
        if w > 0, h > 0, w * h < 64_000_000 {
            let shadow = PixelBuffer(width: w, height: h)
            let ox = origin.x.rounded(.down), oy = origin.y.rounded(.down)
            if let bitmap = GpBitmap(wrapping: shadow), let sg = GpGraphics(bitmap: bitmap) {
                sg.drawString(string, font: font, at: CGPoint(x: CGFloat(pad) + origin.x - ox, y: CGFloat(pad) + origin.y - oy), 0xFF00_0000)
                sg.flush()
            }
            // Three box passes of width ~blur approximate Core Graphics' Gaussian shadow.
            shadow.blur(radius: max(Int(((blur - 1) / 2).rounded()), 1))
            shadow.scaleAlpha(by: RenderMetrics.textShadowAlpha)
            g.flush()
            target.composite(shadow, atX: Int(ox) - pad, y: Int(oy) - pad + 1)
        }
        g.drawString(string, font: font, at: origin, color)
    }
}
