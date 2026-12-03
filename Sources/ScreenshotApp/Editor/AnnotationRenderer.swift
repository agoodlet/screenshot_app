import AppKit
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins

/// Draws the screenshot plus annotations into ANY CGContext whose coordinate
/// system is image pixels with a top-left origin. The same code paints the
/// on-screen canvas and the exported PNG, so what you see is what you get.
struct AnnotationRenderer {
    let baseImage: CGImage
    /// Whole screenshot pixellated once; blur annotations reveal a clipped part of it.
    let pixellatedImage: CGImage?

    /// Pixellation block size in POINTS (multiplied by the capture scale, so a
    /// Retina capture gets the same visual block size as a 1x one).
    static let pixelBlockSizePoints: CGFloat = 10

    init(baseImage: CGImage, scale: CGFloat) {
        self.baseImage = baseImage
        self.pixellatedImage = Self.makePixellated(baseImage, blockSize: Self.pixelBlockSizePoints * max(scale, 1))
    }

    var imageRect: CGRect { CGRect(x: 0, y: 0, width: baseImage.width, height: baseImage.height) }

    /// - Parameters:
    ///   - selectedID: annotation to outline (nil when exporting).
    ///   - viewScale: on-screen points per image pixel, so the selection outline stays ~1.5pt.
    func draw(in ctx: CGContext, annotations: [Annotation], selectedID: UUID?, viewScale: CGFloat) {
        ctx.interpolationQuality = .high
        Self.drawImage(baseImage, in: imageRect, ctx: ctx)

        for annotation in annotations {
            ctx.saveGState()
            draw(annotation, in: ctx)
            ctx.restoreGState()
        }

        if let selectedID, let selected = annotations.first(where: { $0.id == selectedID }) {
            drawSelection(for: selected, in: ctx, viewScale: viewScale)
        }
    }

    // MARK: Per-shape drawing

    private func draw(_ annotation: Annotation, in ctx: CGContext) {
        ctx.setStrokeColor(annotation.color)
        ctx.setFillColor(annotation.color)
        ctx.setLineWidth(annotation.lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch annotation.shape {
        case let .arrow(start, end):
            drawArrow(from: start, to: end, lineWidth: annotation.lineWidth, in: ctx)

        case let .rectangle(rect):
            ctx.stroke(rect)

        case let .pen(points):
            guard let first = points.first else { return }
            if points.count == 1 {
                let r = annotation.lineWidth / 2
                ctx.fillEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
            } else {
                ctx.beginPath()
                ctx.addLines(between: points)
                ctx.strokePath()
            }

        case let .text(string, origin, fontSize):
            // Bridge into AppKit text drawing. `flipped: true` tells AppKit this CGContext
            // is y-down, so glyphs come out upright.
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSAttributedString(string: string, attributes: Self.textAttributes(fontSize: fontSize, color: annotation.color))
                .draw(at: origin)
            NSGraphicsContext.restoreGraphicsState()

        case let .highlight(rect):
            // Multiply darkens underlying pixels by the colour, like a real highlighter:
            // black text stays black, white paper turns yellow.
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(annotation.color.copy(alpha: 0.45) ?? annotation.color)
            ctx.fill(rect)

        case let .blur(rect):
            guard let pixellatedImage else { return }
            ctx.clip(to: rect)
            Self.drawImage(pixellatedImage, in: imageRect, ctx: ctx)
        }
    }

    private func drawArrow(from start: CGPoint, to end: CGPoint, lineWidth: CGFloat, in ctx: CGContext) {
        let length = start.distance(to: end)
        guard length > 0.5 else { return }
        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength = min(max(lineWidth * 4, 14), length)
        let headAngle = CGFloat.pi / 7

        // Shaft stops inside the head so the round cap doesn't poke through the tip.
        let shaftEnd = CGPoint(x: end.x - cos(angle) * headLength * 0.8, y: end.y - sin(angle) * headLength * 0.8)
        ctx.beginPath()
        ctx.move(to: start)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()

        let left = CGPoint(x: end.x - headLength * cos(angle - headAngle), y: end.y - headLength * sin(angle - headAngle))
        let right = CGPoint(x: end.x - headLength * cos(angle + headAngle), y: end.y - headLength * sin(angle + headAngle))
        ctx.beginPath()
        ctx.move(to: end)
        ctx.addLine(to: left)
        ctx.addLine(to: right)
        ctx.closePath()
        ctx.fillPath()
    }

    /// Dashed outline around the selection plus square resize handles. Only ever
    /// drawn on screen: export passes `selectedID: nil`, so none of this reaches the PNG.
    private func drawSelection(for annotation: Annotation, in ctx: CGContext, viewScale: CGFloat) {
        let onePoint = 1 / max(viewScale, 0.01)
        drawSelectionOutline(around: annotation.bounds, in: ctx, onePoint: onePoint)

        // Handles stay 8pt on screen whatever the zoom.
        let side = 8 * onePoint
        ctx.saveGState()
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setLineWidth(1 * onePoint)
        for (_, point) in annotation.handles {
            let r = CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.stroke(r)
        }
        ctx.restoreGState()
    }

    private func drawSelectionOutline(around rect: CGRect, in ctx: CGContext, onePoint: CGFloat) {
        let r = rect.insetBy(dx: -4 * onePoint, dy: -4 * onePoint)
        ctx.saveGState()
        ctx.setLineWidth(1.5 * onePoint)
        ctx.setLineDash(phase: 0, lengths: [4 * onePoint, 3 * onePoint])
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.stroke(r)
        ctx.setLineDash(phase: 3.5 * onePoint, lengths: [4 * onePoint, 3 * onePoint])
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.stroke(r)
        ctx.restoreGState()
    }

    // MARK: Helpers

    static func textAttributes(fontSize: CGFloat, color: CGColor) -> [NSAttributedString.Key: Any] {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = fontSize / 12
        return [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor(cgColor: color) ?? .red,
            .shadow: shadow,
        ]
    }

    /// CGContext.draw(_:in:) assumes a y-UP space; in our y-down space the image would
    /// come out upside down. Flip locally around the target rect.
    static func drawImage(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    /// CIPixellate replaces each block x block square with its average colour.
    static func makePixellated(_ image: CGImage, blockSize: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        let filter = CIFilter.pixellate()
        // clampedToExtent repeats edge pixels outward so edge blocks aren't averaged with transparency.
        filter.inputImage = input.clampedToExtent()
        filter.scale = Float(max(blockSize, 2))
        filter.center = .zero // align the block grid to the image's corner
        guard let output = filter.outputImage?.cropped(to: input.extent) else { return nil }
        // CIImage is just a recipe; CIContext actually runs it (on the GPU) and gives back pixels.
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(output, from: input.extent)
    }
}
