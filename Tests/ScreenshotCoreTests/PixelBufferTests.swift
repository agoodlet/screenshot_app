#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
import ScreenshotCore

final class PixelBufferTests: XCTestCase {
    private func channel(_ p: UInt32, _ shift: UInt32) -> UInt32 { (p >> shift) & 0xFF }

    func testMultiplyHighlightsWhiteAndKeepsBlack() {
        let buffer = PixelBuffer(width: 4, height: 1, fill: 0xFFFF_FFFF)
        buffer[3, 0] = 0xFF00_0000
        buffer.multiply(CGRect(x: 0, y: 0, width: 4, height: 1), color: RGBAColor(red: 1, green: 1, blue: 0), alpha: 0.45)
        let white = buffer[0, 0]
        XCTAssertEqual(channel(white, 16), 255)
        XCTAssertEqual(channel(white, 8), 255)
        XCTAssertEqual(channel(white, 0), UInt32((255 * 0.55).rounded()))
        XCTAssertEqual(buffer[3, 0], 0xFF00_0000)
    }

    func testFractionalRectsHaveSoftEdges() {
        let buffer = PixelBuffer(width: 3, height: 1, fill: 0xFFFF_FFFF)
        buffer.multiply(CGRect(x: 0.5, y: 0, width: 1, height: 1), color: .black, alpha: 1)
        XCTAssertEqual(channel(buffer[0, 0], 16), 128)
        XCTAssertEqual(channel(buffer[1, 0], 16), 128)
        XCTAssertEqual(buffer[2, 0], 0xFFFF_FFFF)
    }

    func testPixellateAveragesBlocksAnchoredBottomLeft() {
        // 3x3 image, block 2: rows group as [0] and [1,2] (grid starts at the bottom).
        let buffer = PixelBuffer(width: 3, height: 3, fill: 0xFF00_0000)
        buffer[0, 2] = 0xFFFF_FFFF
        buffer[1, 1] = 0xFFFF_FFFF
        let p = buffer.pixellated(blockSize: 2)
        // Block x 0..<2, y 1..<3 holds two white pixels of four -> 50% grey.
        XCTAssertEqual(channel(p[0, 1], 16), 128)
        XCTAssertEqual(p[0, 1], p[1, 2])
        // Top row is its own (partial) block of black pixels.
        XCTAssertEqual(p[0, 0], 0xFF00_0000)
        // Right column is a partial block, all black.
        XCTAssertEqual(p[2, 2], 0xFF00_0000)
    }

    func testRevealCopiesInsideRect() {
        let base = PixelBuffer(width: 4, height: 4, fill: 0xFF00_0000)
        let other = PixelBuffer(width: 4, height: 4, fill: 0xFFFF_FFFF)
        base.reveal(other, in: CGRect(x: 1, y: 1, width: 2, height: 2))
        XCTAssertEqual(base[0, 0], 0xFF00_0000)
        XCTAssertEqual(base[1, 1], 0xFFFF_FFFF)
        XCTAssertEqual(base[2, 2], 0xFFFF_FFFF)
        XCTAssertEqual(base[3, 3], 0xFF00_0000)
    }

    func testBlurSpreadsAndConservesRoughly() {
        let buffer = PixelBuffer(width: 21, height: 21)
        buffer[10, 10] = 0xFF00_0000
        buffer.blur(radius: 2)
        XCTAssertGreaterThan(channel(buffer[10, 10], 24), 0)
        XCTAssertLessThan(channel(buffer[10, 10], 24), 255)
        XCTAssertGreaterThan(channel(buffer[12, 10], 24), 0)
        XCTAssertEqual(buffer[0, 0], 0)
    }

    func testCompositeSourceOver() {
        let dst = PixelBuffer(width: 2, height: 1, fill: 0xFFFF_FFFF)
        let src = PixelBuffer(width: 1, height: 1, fill: PixelBuffer.premultiplied(RGBAColor.black.withAlpha(0.5)))
        dst.composite(src, atX: 1, y: 0)
        XCTAssertEqual(dst[0, 0], 0xFFFF_FFFF)
        XCTAssertEqual(channel(dst[1, 0], 24), 255)
        XCTAssertEqual(channel(dst[1, 0], 16), 127, accuracy: 1)
        dst.composite(src, atX: 5, y: 5) // fully outside: no-op, no crash
    }

    func testScaleAlphaAndOpaque() {
        let b = PixelBuffer(width: 1, height: 1, fill: 0xFF80_4020)
        b.scaleAlpha(by: 0.5)
        XCTAssertEqual(channel(b[0, 0], 24), 128)
        XCTAssertEqual(channel(b[0, 0], 16), 64)
        b.fill(0x0012_3456)
        b.makeOpaque()
        XCTAssertEqual(b[0, 0], 0xFF12_3456)
    }

    func testColorPacking() {
        XCTAssertEqual(RGBAColor(r8: 255, g8: 59, b8: 48).argb32, 0xFFFF_3B30)
        XCTAssertEqual(RGBAColor(r8: 255, g8: 59, b8: 48).hexString, "#FF3B30")
        XCTAssertEqual(PixelBuffer.premultiplied(RGBAColor.white.withAlpha(0.5)), 0x8080_8080)
        let c = RGBAColor(r8: 52, g8: 199, b8: 89)
        let hsv = c.hsv
        let back = RGBAColor(hue: hsv.hue, saturation: hsv.saturation, value: hsv.value)
        XCTAssertEqual(back.red, c.red, accuracy: 0.0001)
        XCTAssertEqual(back.green, c.green, accuracy: 0.0001)
        XCTAssertEqual(back.blue, c.blue, accuracy: 0.0001)
    }
}
