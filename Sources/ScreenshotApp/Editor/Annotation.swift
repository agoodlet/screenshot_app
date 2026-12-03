import AppKit
import CoreGraphics

/// One drawn object. A value type, so a whole `[Annotation]` array can be
/// snapshotted cheaply for undo.
///
/// All geometry is in IMAGE PIXELS with a TOP-LEFT origin (y grows downwards),
/// independent of how big the editor window currently shows the image.
struct Annotation: Identifiable {
    enum Shape {
        case arrow(start: CGPoint, end: CGPoint)
        case rectangle(CGRect)
        case pen([CGPoint])
        case text(String, origin: CGPoint, fontSize: CGFloat)
        case highlight(CGRect)
        case blur(CGRect)
    }

    let id: UUID
    var shape: Shape
    var color: CGColor
    /// Stroke width in image pixels.
    var lineWidth: CGFloat

    init(id: UUID = UUID(), shape: Shape, color: CGColor, lineWidth: CGFloat) {
        self.id = id
        self.shape = shape
        self.color = color
        self.lineWidth = lineWidth
    }
}

extension Annotation {
    /// Tight bounds of the visible shape (used for hit testing and the selection outline).
    var bounds: CGRect {
        switch shape {
        case let .arrow(start, end):
            return CGRect(points: [start, end]).insetBy(dx: -lineWidth * 3, dy: -lineWidth * 3)
        case let .rectangle(rect):
            return rect.insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2)
        case let .pen(points):
            return CGRect(points: points).insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2)
        case let .text(string, origin, fontSize):
            return CGRect(origin: origin, size: Annotation.textSize(string, fontSize: fontSize))
        case let .highlight(rect), let .blur(rect):
            return rect
        }
    }

    /// Size of a text annotation's string at `fontSize` (pixels), using the renderer's attributes.
    static func textSize(_ string: String, fontSize: CGFloat) -> CGSize {
        NSAttributedString(string: string, attributes: AnnotationRenderer.textAttributes(fontSize: fontSize, color: NSColor.black.cgColor)).size()
    }

    /// True if `point` (image pixels) is on/inside this annotation.
    /// - fillsAreSolid: when false, highlight and pixellate boxes only count near their
    ///   edge (like rectangles), so a drawing tool can still start a shape or place
    ///   text on top of them. The Select tool passes true.
    func hitTest(_ point: CGPoint, tolerance: CGFloat, fillsAreSolid: Bool = true) -> Bool {
        let slop = max(tolerance, lineWidth / 2 + 2)
        switch shape {
        case let .arrow(start, end):
            return point.distance(toSegment: start, end) <= slop
        case let .rectangle(rect):
            // Only the outline is "solid" so you can click things inside an empty box.
            let outer = rect.insetBy(dx: -slop, dy: -slop)
            let inner = rect.insetBy(dx: slop, dy: slop)
            return outer.contains(point) && (inner.isNull || !inner.contains(point))
        case let .pen(points):
            if points.count == 1 { return points[0].distance(to: point) <= slop }
            return zip(points, points.dropFirst()).contains { point.distance(toSegment: $0, $1) <= slop }
        case let .highlight(rect), let .blur(rect):
            if fillsAreSolid { return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point) }
            let outer = rect.insetBy(dx: -tolerance, dy: -tolerance)
            let inner = rect.insetBy(dx: tolerance, dy: tolerance)
            return outer.contains(point) && (inner.isNull || !inner.contains(point))
        case .text:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    // MARK: Resize handles

    /// A draggable handle on the selection. Corners are numbered clockwise from the
    /// top-left in image space (y down): 0 TL, 1 TR, 2 BR, 3 BL.
    enum Handle: Equatable {
        case start, end
        case corner(Int)
    }

    /// The box the corner handles sit on: the shape's own rect for boxes, the points'
    /// bounding box for pen strokes, the text's measured bounds for text.
    var editFrame: CGRect {
        switch shape {
        case let .rectangle(r), let .highlight(r), let .blur(r): return r
        case let .pen(points): return CGRect(points: points)
        case let .arrow(start, end): return CGRect(points: [start, end])
        case .text: return bounds
        }
    }

    /// Handles and where they are (image pixels). Arrows get their two endpoints,
    /// everything else gets the four corners of `editFrame`.
    var handles: [(handle: Handle, point: CGPoint)] {
        if case let .arrow(start, end) = shape { return [(.start, start), (.end, end)] }
        let f = editFrame
        return (0..<4).map { (.corner($0), f.corner($0)) }
    }

    /// The handle closest to `point`, if any is within `radius` pixels.
    func handle(at point: CGPoint, radius: CGFloat) -> Handle? {
        handles
            .map { ($0.handle, $0.point.distance(to: point)) }
            .filter { $0.1 <= radius }
            .min { $0.1 < $1.1 }?.0
    }

    /// A copy of `self` with `handle` dragged to `point`. Always called on the
    /// annotation as it was at mouse-down, so repeated calls don't accumulate error.
    func resized(_ handle: Handle, to point: CGPoint) -> Annotation {
        var copy = self
        switch (shape, handle) {
        case let (.arrow(_, end), .start): copy.shape = .arrow(start: point, end: end)
        case let (.arrow(start, _), .end): copy.shape = .arrow(start: start, end: point)
        case let (_, .corner(i)):
            let f = editFrame
            let anchor = f.corner((i + 2) % 4) // opposite corner stays put
            switch shape {
            case .rectangle: copy.shape = .rectangle(CGRect(corner: anchor, point))
            case .highlight: copy.shape = .highlight(CGRect(corner: anchor, point))
            case .blur: copy.shape = .blur(CGRect(corner: anchor, point))
            case let .pen(points):
                // Scale every point about the anchor (dragging past it mirrors the stroke).
                let grabbed = f.corner(i)
                let ox = grabbed.x - anchor.x, oy = grabbed.y - anchor.y
                let sx = abs(ox) < 0.5 ? 1 : (point.x - anchor.x) / ox
                let sy = abs(oy) < 0.5 ? 1 : (point.y - anchor.y) / oy
                copy.shape = .pen(points.map { CGPoint(x: anchor.x + ($0.x - anchor.x) * sx, y: anchor.y + ($0.y - anchor.y) * sy) })
            case let .text(string, _, fontSize):
                // Text doesn't wrap, so resizing scales the font; the opposite corner stays put.
                guard f.width > 0.5, f.height > 0.5 else { return self }
                let s = max(abs(point.x - anchor.x) / f.width, abs(point.y - anchor.y) / f.height)
                let newFont = max(fontSize * s, 6)
                let size = Annotation.textSize(string, fontSize: newFont)
                let handleOnLeft = (i == 0 || i == 3), handleOnTop = (i == 0 || i == 1)
                let origin = CGPoint(x: handleOnLeft ? anchor.x - size.width : anchor.x,
                                     y: handleOnTop ? anchor.y - size.height : anchor.y)
                copy.shape = .text(string, origin: origin, fontSize: newFont)
            case .arrow: break
            }
        default: break
        }
        return copy
    }

    /// A copy moved by (dx, dy) image pixels.
    func offsetBy(dx: CGFloat, dy: CGFloat) -> Annotation {
        var copy = self
        func o(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        switch shape {
        case let .arrow(start, end): copy.shape = .arrow(start: o(start), end: o(end))
        case let .rectangle(rect): copy.shape = .rectangle(rect.offsetBy(dx: dx, dy: dy))
        case let .pen(points): copy.shape = .pen(points.map(o))
        case let .text(string, origin, size): copy.shape = .text(string, origin: o(origin), fontSize: size)
        case let .highlight(rect): copy.shape = .highlight(rect.offsetBy(dx: dx, dy: dy))
        case let .blur(rect): copy.shape = .blur(rect.offsetBy(dx: dx, dy: dy))
        }
        return copy
    }
}

// MARK: - Geometry helpers

extension CGRect {
    /// Smallest rect containing all points (zero rect for an empty array).
    init(points: [CGPoint]) {
        guard let first = points.first else { self = .zero; return }
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for p in points.dropFirst() {
            minX = Swift.min(minX, p.x); minY = Swift.min(minY, p.y)
            maxX = Swift.max(maxX, p.x); maxY = Swift.max(maxY, p.y)
        }
        self = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Corner `i` (0 TL, 1 TR, 2 BR, 3 BL in y-down image space).
    func corner(_ i: Int) -> CGPoint {
        switch i % 4 {
        case 0: return CGPoint(x: minX, y: minY)
        case 1: return CGPoint(x: maxX, y: minY)
        case 2: return CGPoint(x: maxX, y: maxY)
        default: return CGPoint(x: minX, y: maxY)
        }
    }

    /// Normalised rect spanning two corner points.
    init(corner a: CGPoint, _ b: CGPoint) {
        self = CGRect(x: Swift.min(a.x, b.x), y: Swift.min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }

    /// Shortest distance from self to the segment a-b.
    func distance(toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return distance(to: a) }
        let t = max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / lengthSquared))
        return distance(to: CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }
}
