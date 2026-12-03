#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
import ScreenshotCore

final class AnnotationTests: XCTestCase {
    private let red = RGBAColor.defaultAnnotation

    func testArrowBoundsAndHitTest() {
        let a = Annotation(shape: .arrow(start: CGPoint(x: 10, y: 10), end: CGPoint(x: 110, y: 10)), color: red, lineWidth: 4)
        XCTAssertEqual(a.bounds(measure: fakeMeasure), CGRect(x: -2, y: -2, width: 124, height: 24))
        XCTAssertTrue(a.hitTest(CGPoint(x: 60, y: 14), tolerance: 6, measure: fakeMeasure))
        XCTAssertFalse(a.hitTest(CGPoint(x: 60, y: 30), tolerance: 6, measure: fakeMeasure))
    }

    func testRectangleOnlyOutlineIsSolid() {
        let a = Annotation(shape: .rectangle(CGRect(x: 0, y: 0, width: 100, height: 100)), color: red, lineWidth: 2)
        XCTAssertTrue(a.hitTest(CGPoint(x: 0, y: 50), tolerance: 6, measure: fakeMeasure))
        XCTAssertFalse(a.hitTest(CGPoint(x: 50, y: 50), tolerance: 6, measure: fakeMeasure))
    }

    func testHighlightFillsDependOnTool() {
        let a = Annotation(shape: .highlight(CGRect(x: 0, y: 0, width: 100, height: 100)), color: red, lineWidth: 2)
        XCTAssertTrue(a.hitTest(CGPoint(x: 50, y: 50), tolerance: 6, fillsAreSolid: true, measure: fakeMeasure))
        XCTAssertFalse(a.hitTest(CGPoint(x: 50, y: 50), tolerance: 6, fillsAreSolid: false, measure: fakeMeasure))
        XCTAssertTrue(a.hitTest(CGPoint(x: 2, y: 50), tolerance: 6, fillsAreSolid: false, measure: fakeMeasure))
    }

    func testTextBoundsUseMeasurer() {
        let a = Annotation(shape: .text("abcd", origin: CGPoint(x: 5, y: 7), fontSize: 10), color: red, lineWidth: 1)
        XCTAssertEqual(a.bounds(measure: fakeMeasure), CGRect(x: 5, y: 7, width: 24, height: 12))
    }

    func testHandles() {
        let arrow = Annotation(shape: .arrow(start: .zero, end: CGPoint(x: 50, y: 50)), color: red, lineWidth: 2)
        XCTAssertEqual(arrow.handles(measure: fakeMeasure).map(\.handle), [.start, .end])
        let rect = Annotation(shape: .rectangle(CGRect(x: 10, y: 20, width: 30, height: 40)), color: red, lineWidth: 2)
        XCTAssertEqual(rect.handles(measure: fakeMeasure).map(\.point),
                       [CGPoint(x: 10, y: 20), CGPoint(x: 40, y: 20), CGPoint(x: 40, y: 60), CGPoint(x: 10, y: 60)])
        XCTAssertEqual(rect.handle(at: CGPoint(x: 41, y: 59), radius: 7, measure: fakeMeasure), .corner(2))
        XCTAssertNil(rect.handle(at: CGPoint(x: 25, y: 40), radius: 7, measure: fakeMeasure))
    }

    func testResizeRectangleKeepsOppositeCorner() {
        let rect = Annotation(shape: .rectangle(CGRect(x: 10, y: 20, width: 30, height: 40)), color: red, lineWidth: 2)
        let resized = rect.resized(.corner(2), to: CGPoint(x: 100, y: 100), measure: fakeMeasure)
        XCTAssertEqual(resized.shape, .rectangle(CGRect(x: 10, y: 20, width: 90, height: 80)))
        // Dragging past the anchor flips the rect instead of making it negative.
        let flipped = rect.resized(.corner(2), to: CGPoint(x: 0, y: 0), measure: fakeMeasure)
        XCTAssertEqual(flipped.shape, .rectangle(CGRect(x: 0, y: 0, width: 10, height: 20)))
    }

    func testResizeArrowEndpoints() {
        let arrow = Annotation(shape: .arrow(start: .zero, end: CGPoint(x: 50, y: 50)), color: red, lineWidth: 2)
        XCTAssertEqual(arrow.resized(.start, to: CGPoint(x: 5, y: 6), measure: fakeMeasure).shape,
                       .arrow(start: CGPoint(x: 5, y: 6), end: CGPoint(x: 50, y: 50)))
        XCTAssertEqual(arrow.resized(.end, to: CGPoint(x: 7, y: 8), measure: fakeMeasure).shape,
                       .arrow(start: .zero, end: CGPoint(x: 7, y: 8)))
    }

    func testResizePenScalesAboutAnchor() {
        let pen = Annotation(shape: .pen([CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10)]), color: red, lineWidth: 2)
        let resized = pen.resized(.corner(2), to: CGPoint(x: 20, y: 30), measure: fakeMeasure)
        XCTAssertEqual(resized.shape, .pen([CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 30)]))
    }

    func testResizeTextScalesFontAndKeepsAnchor() {
        let text = Annotation(shape: .text("ab", origin: CGPoint(x: 100, y: 100), fontSize: 10), color: red, lineWidth: 1)
        // bounds: 100,100 12x12 ; drag BR corner to double the size
        let resized = text.resized(.corner(2), to: CGPoint(x: 124, y: 124), measure: fakeMeasure)
        guard case let .text(_, origin, size) = resized.shape else { return XCTFail("not text") }
        XCTAssertEqual(size, 20, accuracy: 0.001)
        XCTAssertEqual(origin, CGPoint(x: 100, y: 100))
        // TL corner: the bottom-right corner (112,112) stays put.
        let fromTopLeft = text.resized(.corner(0), to: CGPoint(x: 88, y: 88), measure: fakeMeasure)
        guard case let .text(_, origin2, size2) = fromTopLeft.shape else { return XCTFail("not text") }
        XCTAssertEqual(size2, 20, accuracy: 0.001)
        XCTAssertEqual(origin2.x + 24, 112, accuracy: 0.001)
        XCTAssertEqual(origin2.y + 24, 112, accuracy: 0.001)
    }

    func testOffset() {
        let a = Annotation(shape: .pen([CGPoint(x: 1, y: 2)]), color: red, lineWidth: 2)
        XCTAssertEqual(a.offsetBy(dx: 10, dy: 20).shape, .pen([CGPoint(x: 11, y: 22)]))
    }

    func testGeometryHelpers() {
        XCTAssertEqual(CGRect(points: []), .zero)
        XCTAssertEqual(CGRect(points: [CGPoint(x: 3, y: 9), CGPoint(x: 1, y: 4)]), CGRect(x: 1, y: 4, width: 2, height: 5))
        XCTAssertEqual(CGRect(corner: CGPoint(x: 5, y: 5), CGPoint(x: 1, y: 2)), CGRect(x: 1, y: 2, width: 4, height: 3))
        XCTAssertEqual(CGPoint(x: 0, y: 0).distance(to: CGPoint(x: 3, y: 4)), 5)
        XCTAssertEqual(CGPoint(x: 5, y: 5).distance(toSegment: CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0)), 5)
        XCTAssertEqual(CGPoint(x: -3, y: 4).distance(toSegment: CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0)), 5)
    }

    func testArrowGeometry() {
        XCTAssertNil(RenderMetrics.arrow(from: .zero, to: CGPoint(x: 0.2, y: 0), lineWidth: 4))
        let g = RenderMetrics.arrow(from: .zero, to: CGPoint(x: 100, y: 0), lineWidth: 4)!
        XCTAssertEqual(g.tip, CGPoint(x: 100, y: 0))
        XCTAssertEqual(g.shaftEnd.x, 100 - 16 * 0.8, accuracy: 0.0001) // head = max(4*4, 14) = 16
        XCTAssertEqual(g.left.y, -g.right.y, accuracy: 0.0001)
    }
}
