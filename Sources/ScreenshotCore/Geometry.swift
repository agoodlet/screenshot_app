import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension CGRect {
    /// Smallest rect containing all points (zero rect for an empty array).
    public init(points: [CGPoint]) {
        guard let first = points.first else { self = .zero; return }
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for p in points.dropFirst() {
            minX = Swift.min(minX, p.x); minY = Swift.min(minY, p.y)
            maxX = Swift.max(maxX, p.x); maxY = Swift.max(maxY, p.y)
        }
        self = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Corner `i` (0 TL, 1 TR, 2 BR, 3 BL in y-down image space).
    public func corner(_ i: Int) -> CGPoint {
        switch i % 4 {
        case 0: return CGPoint(x: minX, y: minY)
        case 1: return CGPoint(x: maxX, y: minY)
        case 2: return CGPoint(x: maxX, y: maxY)
        default: return CGPoint(x: minX, y: maxY)
        }
    }

    /// Normalised rect spanning two corner points.
    public init(corner a: CGPoint, _ b: CGPoint) {
        self = CGRect(x: Swift.min(a.x, b.x), y: Swift.min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

extension CGPoint {
    public func distance(to other: CGPoint) -> CGFloat {
        let dx = x - other.x, dy = y - other.y
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Shortest distance from self to the segment a-b.
    public func distance(toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return distance(to: a) }
        let t = max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / lengthSquared))
        return distance(to: CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }
}
