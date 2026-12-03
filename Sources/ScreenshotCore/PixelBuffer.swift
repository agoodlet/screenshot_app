import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A top-down 32-bit image: one `UInt32` per pixel, 0xAARRGGBB with PREMULTIPLIED
/// alpha. In memory (little-endian) that is B, G, R, A, i.e. the layout of a 32-bit
/// Windows DIB and of GDI+'s `PixelFormat32bppPARGB`, so the Windows app can hand
/// `pixels` straight to GDI / GDI+ without copying.
///
/// A class with manually allocated storage (not an Array) so the address stays
/// stable while native code draws into it.
public final class PixelBuffer {
    public let width: Int
    public let height: Int
    public let pixels: UnsafeMutablePointer<UInt32>

    public var count: Int { width * height }
    public var bytesPerRow: Int { width * 4 }
    public var bounds: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

    public init(width: Int, height: Int, fill: UInt32 = 0) {
        precondition(width > 0 && height > 0, "PixelBuffer needs a non-empty size")
        self.width = width
        self.height = height
        pixels = .allocate(capacity: width * height)
        pixels.initialize(repeating: fill, count: width * height)
    }

    deinit {
        pixels.deallocate()
    }

    public func copy() -> PixelBuffer {
        let c = PixelBuffer(width: width, height: height)
        c.pixels.update(from: pixels, count: count)
        return c
    }

    /// Overwrites every pixel with `other`'s (sizes must match).
    public func copyPixels(from other: PixelBuffer) {
        precondition(other.width == width && other.height == height)
        pixels.update(from: other.pixels, count: count)
    }

    public subscript(x: Int, y: Int) -> UInt32 {
        get { pixels[y * width + x] }
        set { pixels[y * width + x] = newValue }
    }

    public func fill(_ value: UInt32) {
        pixels.update(repeating: value, count: count)
    }

    /// Fills the integer pixel rectangle (clipped to the buffer) with `value`.
    public func fill(_ value: UInt32, x: Int, y: Int, width w: Int, height h: Int) {
        let x0 = max(x, 0), y0 = max(y, 0), x1 = min(x + w, width), y1 = min(y + h, height)
        guard x1 > x0, y1 > y0 else { return }
        for row in y0..<y1 {
            (pixels + row * width + x0).update(repeating: value, count: x1 - x0)
        }
    }

    /// Sets alpha to 255 everywhere (GDI screen captures leave it undefined).
    public func makeOpaque() {
        for i in 0..<count { pixels[i] |= 0xFF00_0000 }
    }

    // MARK: Pixel packing

    public static func pack(a: UInt32, r: UInt32, g: UInt32, b: UInt32) -> UInt32 {
        a << 24 | r << 16 | g << 8 | b
    }

    /// Premultiplied pixel for a straight-alpha colour.
    public static func premultiplied(_ color: RGBAColor) -> UInt32 {
        let a = min(max(color.alpha, 0), 1)
        func c(_ v: Double) -> UInt32 { UInt32((min(max(v, 0), 1) * a * 255).rounded()) }
        return pack(a: UInt32((a * 255).rounded()), r: c(color.red), g: c(color.green), b: c(color.blue))
    }

    // MARK: Coverage

    /// Calls `body(index, weight)` for every pixel the (fractional) `rect` touches,
    /// with `weight` = the fraction of that pixel inside the rect. Gives the soft
    /// edges Core Graphics produces for anti-aliased fills and clips.
    public func forEachPixel(in rect: CGRect, _ body: (Int, Double) -> Void) {
        let r = rect.standardized.intersection(bounds)
        guard !r.isNull, r.width > 0, r.height > 0 else { return }
        let x0 = Int(r.minX.rounded(.down)), x1 = Int(r.maxX.rounded(.up))
        let y0 = Int(r.minY.rounded(.down)), y1 = Int(r.maxY.rounded(.up))
        for y in y0..<y1 {
            let cy = Double(min(r.maxY, CGFloat(y + 1)) - max(r.minY, CGFloat(y)))
            guard cy > 0 else { continue }
            for x in x0..<x1 {
                let cx = Double(min(r.maxX, CGFloat(x + 1)) - max(r.minX, CGFloat(x)))
                guard cx > 0 else { continue }
                body(y * width + x, cx * cy)
            }
        }
    }

    // MARK: Effects

    /// Highlighter: multiply blend of `color` at `alpha` over the pixels in `rect`.
    /// For an opaque destination D that is D·(1 − a + a·S) per channel, so black
    /// text stays black and white paper takes on the colour.
    public func multiply(_ rect: CGRect, color: RGBAColor, alpha: Double) {
        let sr = min(max(color.red, 0), 1), sg = min(max(color.green, 0), 1), sb = min(max(color.blue, 0), 1)
        forEachPixel(in: rect) { i, weight in
            let a = alpha * weight
            let p = pixels[i]
            func ch(_ shift: UInt32, _ s: Double) -> UInt32 {
                let d = Double((p >> shift) & 0xFF)
                return UInt32((d * (1 - a + a * s)).rounded()) << shift
            }
            pixels[i] = (p & 0xFF00_0000) | ch(16, sr) | ch(8, sg) | ch(0, sb)
        }
    }

    /// Replaces the pixels in `rect` with `source`'s (same size), with soft edges.
    /// Used to reveal the pre-pixellated image inside a pixellate annotation.
    public func reveal(_ source: PixelBuffer, in rect: CGRect) {
        precondition(source.width == width && source.height == height)
        forEachPixel(in: rect) { i, weight in
            pixels[i] = weight >= 0.999 ? source.pixels[i] : PixelBuffer.lerp(pixels[i], source.pixels[i], weight)
        }
    }

    /// Block-averaged copy (what the pixellate tool reveals). The block grid starts
    /// at the image's BOTTOM-left corner, like Core Image's CIPixellate with
    /// `center = .zero` on macOS, so partial blocks end up along the top and right.
    public func pixellated(blockSize: Int) -> PixelBuffer {
        let block = max(blockSize, 2)
        let out = PixelBuffer(width: width, height: height)
        var yEnd = height
        while yEnd > 0 {
            let yStart = max(yEnd - block, 0)
            var xStart = 0
            while xStart < width {
                let xEnd = min(xStart + block, width)
                var a = 0, r = 0, g = 0, b = 0
                for y in yStart..<yEnd {
                    for x in xStart..<xEnd {
                        let p = pixels[y * width + x]
                        a += Int(p >> 24); r += Int((p >> 16) & 0xFF); g += Int((p >> 8) & 0xFF); b += Int(p & 0xFF)
                    }
                }
                let n = (yEnd - yStart) * (xEnd - xStart)
                let avg = PixelBuffer.pack(a: UInt32((a + n / 2) / n), r: UInt32((r + n / 2) / n),
                                           g: UInt32((g + n / 2) / n), b: UInt32((b + n / 2) / n))
                out.fill(avg, x: xStart, y: yStart, width: xEnd - xStart, height: yEnd - yStart)
                xStart = xEnd
            }
            yEnd = yStart
        }
        return out
    }

    /// Approximate Gaussian blur: three box-blur passes in each direction.
    public func blur(radius: Int) {
        guard radius > 0 else { return }
        let scratch = UnsafeMutablePointer<UInt32>.allocate(capacity: max(width, height))
        defer { scratch.deallocate() }
        for _ in 0..<3 {
            for y in 0..<height { boxBlurLine(start: pixels + y * width, stride: 1, count: width, radius: radius, scratch: scratch) }
            for x in 0..<width { boxBlurLine(start: pixels + x, stride: width, count: height, radius: radius, scratch: scratch) }
        }
    }

    private func boxBlurLine(start: UnsafeMutablePointer<UInt32>, stride: Int, count: Int, radius: Int, scratch: UnsafeMutablePointer<UInt32>) {
        for i in 0..<count { scratch[i] = start[i * stride] }
        var sums = (0, 0, 0, 0)
        func add(_ p: UInt32, _ sign: Int) {
            sums.0 += sign * Int(p >> 24); sums.1 += sign * Int((p >> 16) & 0xFF)
            sums.2 += sign * Int((p >> 8) & 0xFF); sums.3 += sign * Int(p & 0xFF)
        }
        // Pixels outside the line count as transparent black.
        for i in 0...min(radius, count - 1) { add(scratch[i], 1) }
        let n = 2 * radius + 1
        for i in 0..<count {
            start[i * stride] = PixelBuffer.pack(a: UInt32(sums.0 / n), r: UInt32(sums.1 / n), g: UInt32(sums.2 / n), b: UInt32(sums.3 / n))
            let incoming = i + radius + 1, outgoing = i - radius
            if incoming < count { add(scratch[incoming], 1) }
            if outgoing >= 0 { add(scratch[outgoing], -1) }
        }
    }

    /// Multiplies every pixel (all channels, since they are premultiplied) by `factor`.
    public func scaleAlpha(by factor: Double) {
        let f = min(max(factor, 0), 1)
        for i in 0..<count {
            let p = pixels[i]
            func ch(_ shift: UInt32) -> UInt32 { UInt32((Double((p >> shift) & 0xFF) * f).rounded()) << shift }
            pixels[i] = ch(24) | ch(16) | ch(8) | ch(0)
        }
    }

    /// Source-over composite of `source` with its top-left at (x, y).
    public func composite(_ source: PixelBuffer, atX x: Int, y: Int) {
        let x0 = max(x, 0), y0 = max(y, 0)
        let x1 = min(x + source.width, width), y1 = min(y + source.height, height)
        guard x1 > x0, y1 > y0 else { return }
        for row in y0..<y1 {
            for col in x0..<x1 {
                let s = source.pixels[(row - y) * source.width + (col - x)]
                let sa = s >> 24
                if sa == 0 { continue }
                let i = row * width + col
                if sa == 255 { pixels[i] = s; continue }
                let d = pixels[i], inv = 255 - sa
                func ch(_ shift: UInt32) -> UInt32 {
                    let v = ((s >> shift) & 0xFF) + (((d >> shift) & 0xFF) * inv + 127) / 255
                    return min(v, 255) << shift
                }
                pixels[i] = ch(24) | ch(16) | ch(8) | ch(0)
            }
        }
    }

    static func lerp(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        func ch(_ shift: UInt32) -> UInt32 {
            let va = Double((a >> shift) & 0xFF), vb = Double((b >> shift) & 0xFF)
            return UInt32((va + (vb - va) * t).rounded()) << shift
        }
        return ch(24) | ch(16) | ch(8) | ch(0)
    }
}
