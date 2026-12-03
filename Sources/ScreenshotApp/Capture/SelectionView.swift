import AppKit

/// Draws the dim + selection rectangle and turns mouse drags into a rect.
/// Coordinates are the view's own: points, bottom-left origin (not flipped).
final class SelectionView: NSView {
    var onFinish: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?

    private var selection: CGRect? {
        guard let s = startPoint, let c = currentPoint else { return nil }
        return CGRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(s.x - c.x), height: abs(s.y - c.y))
    }

    override var acceptsFirstResponder: Bool { true }
    // First click on an inactive window should start the drag, not just activate it.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.setFillColor(NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.fill(bounds)

        guard let rect = selection, rect.width > 0, rect.height > 0 else { return }

        // Punch a fully transparent hole so the selected area shows undimmed.
        ctx.clear(rect)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))

        // Size label in *pixels* (what the user will actually get).
        let scale = window?.backingScaleFactor ?? 1
        let label = "\(Int((rect.width * scale).rounded())) × \(Int((rect.height * scale).rounded()))" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = label.size(withAttributes: attrs)
        var origin = CGPoint(x: rect.minX, y: rect.minY - size.height - 6)
        if origin.y < 0 { origin.y = rect.maxY + 6 }
        let bg = CGRect(x: origin.x - 4, y: origin.y - 2, width: size.width + 8, height: size.height + 4)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: bg, xRadius: 4, yRadius: 4).fill()
        label.draw(at: origin, withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = clamp(convert(event.locationInWindow, from: nil))
        currentPoint = startPoint
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = clamp(convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        currentPoint = clamp(convert(event.locationInWindow, from: nil))
        let rect = selection
        startPoint = nil
        currentPoint = nil
        needsDisplay = true
        guard let rect else { return }
        // A click (or tiny drag) captures the whole screen this overlay covers.
        onFinish?(rect.width < 4 || rect.height < 4 ? bounds : rect)
    }

    override func rightMouseDown(with event: NSEvent) { onCancel?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() } else { super.keyDown(with: event) } // 53 = Esc
    }

    /// Keep the selection on this screen (multi-screen drags are a TODO).
    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
    }
}
