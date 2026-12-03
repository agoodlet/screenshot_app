import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(ucrt)
import ucrt
#endif

/// Geometry and constants both renderers use, so a screenshot annotated on either
/// platform looks the same.
public enum RenderMetrics {
    /// Pixellation block size in POINTS (multiplied by the capture scale, so a
    /// HiDPI capture gets the same visual block size as a 1x one).
    public static let pixelBlockSizePoints: CGFloat = 10
    /// Highlighter opacity; the highlight is drawn with a multiply blend.
    public static let highlightAlpha: Double = 0.45

    /// Text drop shadow: black at this opacity, `fontSize / textShadowBlurDivisor` blur.
    public static let textShadowAlpha: Double = 0.35
    public static let textShadowBlurDivisor: CGFloat = 12

    // Selection chrome, in on-screen points (macOS) / DIPs (Windows).
    public static let selectionOutlineInset: CGFloat = 4
    public static let selectionOutlineWidth: CGFloat = 1.5
    public static let selectionDash: [CGFloat] = [4, 3]
    public static let selectionDashPhase: CGFloat = 3.5
    public static let handleSide: CGFloat = 8

    public struct ArrowGeometry: Equatable {
        /// Where the shaft stops (inside the head, so a round cap doesn't poke through the tip).
        public let shaftEnd: CGPoint
        public let tip: CGPoint
        public let left: CGPoint
        public let right: CGPoint
    }

    /// Arrow shaft and filled head for an arrow from `start` to `end`. Nil when the
    /// arrow is too short to draw.
    public static func arrow(from start: CGPoint, to end: CGPoint, lineWidth: CGFloat) -> ArrowGeometry? {
        let length = start.distance(to: end)
        guard length > 0.5 else { return nil }
        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength = min(max(lineWidth * 4, 14), length)
        let headAngle = CGFloat.pi / 7

        let shaftEnd = CGPoint(x: end.x - cos(angle) * headLength * 0.8, y: end.y - sin(angle) * headLength * 0.8)
        let left = CGPoint(x: end.x - headLength * cos(angle - headAngle), y: end.y - headLength * sin(angle - headAngle))
        let right = CGPoint(x: end.x - headLength * cos(angle + headAngle), y: end.y - headLength * sin(angle + headAngle))
        return ArrowGeometry(shaftEnd: shaftEnd, tip: end, left: left, right: right)
    }
}
