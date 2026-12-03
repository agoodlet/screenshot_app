import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Platform-neutral colour: sRGB components in 0...1, not premultiplied.
/// macOS converts to and from CGColor / SwiftUI Color; Windows packs it into
/// GDI+ ARGB values.
public struct RGBAColor: Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// 8-bit sRGB components, e.g. `RGBAColor(r8: 255, g8: 59, b8: 48)`.
    public init(r8: Int, g8: Int, b8: Int, a8: Int = 255) {
        self.init(red: Double(r8) / 255, green: Double(g8) / 255, blue: Double(b8) / 255, alpha: Double(a8) / 255)
    }

    public func withAlpha(_ alpha: Double) -> RGBAColor {
        RGBAColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    /// Straight (non-premultiplied) 0xAARRGGBB, the layout GDI+ calls ARGB.
    public var argb32: UInt32 {
        func byte(_ v: Double) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return byte(alpha) << 24 | byte(red) << 16 | byte(green) << 8 | byte(blue)
    }

    /// "#RRGGBB" (alpha ignored).
    public var hexString: String {
        func hex(_ v: Double) -> String {
            let s = String(Int((min(max(v, 0), 1) * 255).rounded()), radix: 16, uppercase: true)
            return s.count == 1 ? "0" + s : s
        }
        return "#" + hex(red) + hex(green) + hex(blue)
    }

    // MARK: HSV (used by the Windows colour picker)

    /// Hue in 0..<1, saturation and value in 0...1.
    public var hsv: (hue: Double, saturation: Double, value: Double) {
        let maxC = max(red, green, blue), minC = min(red, green, blue)
        let delta = maxC - minC
        var hue = 0.0
        if delta > 0 {
            if maxC == red {
                hue = (green - blue) / delta
            } else if maxC == green {
                hue = 2 + (blue - red) / delta
            } else {
                hue = 4 + (red - green) / delta
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        let saturation = maxC > 0 ? delta / maxC : 0
        return (hue, saturation, maxC)
    }

    public init(hue: Double, saturation: Double, value: Double, alpha: Double = 1) {
        let h = (hue - hue.rounded(.down)) * 6
        let s = min(max(saturation, 0), 1), v = min(max(value, 0), 1)
        let sector = Int(h.rounded(.down)) % 6
        let f = h - h.rounded(.down)
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        switch sector {
        case 0: self.init(red: v, green: t, blue: p, alpha: alpha)
        case 1: self.init(red: q, green: v, blue: p, alpha: alpha)
        case 2: self.init(red: p, green: v, blue: t, alpha: alpha)
        case 3: self.init(red: p, green: q, blue: v, alpha: alpha)
        case 4: self.init(red: t, green: p, blue: v, alpha: alpha)
        default: self.init(red: v, green: p, blue: q, alpha: alpha)
        }
    }
}

extension RGBAColor {
    public static let black = RGBAColor(red: 0, green: 0, blue: 0)
    public static let white = RGBAColor(red: 1, green: 1, blue: 1)

    /// The editor's swatch row, in toolbar order. These are the macOS light-mode
    /// system colours behind SwiftUI's `.red`, `.orange`, … so both platforms offer
    /// the same palette. (The Mac toolbar keeps using SwiftUI's dynamic colours.)
    public static let swatches: [RGBAColor] = [
        RGBAColor(r8: 255, g8: 59, b8: 48),   // red
        RGBAColor(r8: 255, g8: 149, b8: 0),   // orange
        RGBAColor(r8: 255, g8: 204, b8: 0),   // yellow
        RGBAColor(r8: 52, g8: 199, b8: 89),   // green
        RGBAColor(r8: 0, g8: 122, b8: 255),   // blue
        RGBAColor(r8: 175, g8: 82, b8: 222),  // purple
        .black,
        .white,
    ]

    /// Default annotation colour (the red swatch).
    public static let defaultAnnotation = swatches[0]
}
