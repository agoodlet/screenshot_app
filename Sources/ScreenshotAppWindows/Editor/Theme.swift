import Foundation
import ScreenshotCore

/// Editor colours (straight 0xAARRGGBB) for Windows light / dark app mode.
struct Theme {
    let dark: Bool
    let accent: UInt32

    static var current: Theme { Theme(dark: !Win32.appsUseLightTheme, accent: Win32.accentColor) }

    var toolbarBackground: UInt32 { dark ? 0xFF2B_2B2B : 0xFFF9_F9F9 }
    var canvasBackground: UInt32 { dark ? 0xFF1C_1C1C : 0xFFE4_E4E4 }
    var divider: UInt32 { dark ? 0xFF40_4040 : 0xFFD9_D9D9 }
    var text: UInt32 { dark ? 0xFFF2_F2F2 : 0xFF1B_1B1B }
    var secondaryText: UInt32 { dark ? 0xFFB0_B0B0 : 0xFF5F_5F5F }
    var disabledText: UInt32 { dark ? 0x66FF_FFFF : 0x5C00_0000 }
    var controlBackground: UInt32 { dark ? 0xFF3A_3A3A : 0xFFFF_FFFF }
    var controlBorder: UInt32 { dark ? 0xFF55_5555 : 0xFFC8_C8C8 }
    var hover: UInt32 { dark ? 0x1FFF_FFFF : 0x0F00_0000 }
    var pressed: UInt32 { dark ? 0x33FF_FFFF : 0x1F00_0000 }
    var swatchOutline: UInt32 { dark ? 0x4DFF_FFFF : 0x4D00_0000 }
}

/// Monochrome toolbar icons drawn with GDI+ in a 16 × 16 box (DIPs), standing in
/// for the Mac's SF Symbols.
enum Icon {
    case tool(Tool)
    case lineWeight, undo, redo, trash, copy, save, minus, plus

    /// Draws the icon centred in `rect` (DIP space; the graphics may be scaled).
    func draw(in rect: CGRect, color: UInt32, background: UInt32, g: GpGraphics) {
        let o = CGPoint(x: (rect.midX - 8).rounded(), y: (rect.midY - 8).rounded())
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x, y: o.y + y) }
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: o.x + x, y: o.y + y, width: w, height: h) }
        let w: CGFloat = 1.5

        switch self {
        case .tool(.select):
            let arrow = [p(4, 1.5), p(4, 13), p(6.8, 10.4), p(8.8, 14.6), p(10.6, 13.8), p(8.6, 9.6), p(12.4, 9.6)]
            g.strokePolygon(arrow, color, width: 1.3)
        case .tool(.arrow):
            g.line(p(3, 13), p(12.5, 3.5), color, width: w)
            g.polyline([p(6, 3), p(13, 3), p(13, 10)], color, width: w)
        case .tool(.rectangle):
            g.strokeRoundedRect(r(1.75, 3.25, 12.5, 9.5), radius: 1.5, color, width: w)
        case .tool(.pen):
            g.polyline([p(1.5, 10.5), p(3.5, 6), p(5.5, 4.5), p(6.5, 6.5), p(5.5, 11), p(6.5, 12.5), p(8.5, 10),
                        p(10, 6), p(11.5, 5), p(12.2, 7), p(11.5, 10.5), p(12.5, 11.8), p(14.5, 10)], color, width: w)
        case .tool(.text):
            if let font = GpFont.ui(size: 12.5, semibold: true) {
                g.drawString("Aa", font: font, centredIn: r(-2, -1, 20, 18), color)
            }
        case .tool(.highlight):
            g.strokePolygon([p(9, 2), p(13.5, 6.5), p(7.5, 12.5), p(3, 8)], color, width: 1.3)
            g.fillPolygon([p(3, 8), p(7.5, 12.5), p(5.5, 14), p(1.5, 14)], color)
        case .tool(.blur):
            for row in 0..<3 {
                for col in 0..<3 {
                    g.fillRoundedRect(r(1.5 + CGFloat(col) * 4.7, 1.5 + CGFloat(row) * 4.7, 3.9, 3.9), radius: 0.6, color)
                }
            }
        case .lineWeight:
            g.line(p(1.5, 3.5), p(14.5, 3.5), color, width: 1, roundCaps: false)
            g.line(p(1.5, 7.5), p(14.5, 7.5), color, width: 2, roundCaps: false)
            g.line(p(1.5, 12.5), p(14.5, 12.5), color, width: 3.5, roundCaps: false)
        case .undo, .redo:
            let flip = self == .redo
            func q(_ x: CGFloat, _ y: CGFloat) -> CGPoint { p(flip ? 16 - x : x, y) }
            g.polyline([q(6, 2.8), q(2.8, 6), q(6, 9.2)], color, width: w)
            g.line(q(3, 6), q(10, 6), color, width: w)
            g.arc(in: r(flip ? 2.5 : 6.5, 6, 7, 7), start: flip ? 90 : 270, sweep: 180, color, width: w)
            g.line(q(10, 13), q(5.5, 13), color, width: w)
        case .trash:
            g.line(p(2.5, 4), p(13.5, 4), color, width: w)
            g.polyline([p(6, 4), p(6.4, 2), p(9.6, 2), p(10, 4)], color, width: 1.2)
            g.strokePolygon([p(4, 4.5), p(5, 14.2), p(11, 14.2), p(12, 4.5)], color, width: w)
            g.line(p(6.9, 7), p(7.1, 11.5), color, width: 1.1)
            g.line(p(9.1, 7), p(8.9, 11.5), color, width: 1.1)
        case .copy:
            g.strokeRoundedRect(r(5.5, 1.75, 8.5, 10), radius: 1.5, color, width: w)
            g.fillRoundedRect(r(2, 4.5, 8.5, 10), radius: 1.5, background)
            g.strokeRoundedRect(r(2, 4.5, 8.5, 10), radius: 1.5, color, width: w)
        case .save:
            g.polyline([p(2.5, 8.5), p(2.5, 14), p(13.5, 14), p(13.5, 8.5)], color, width: w)
            g.line(p(8, 1.5), p(8, 10), color, width: w)
            g.polyline([p(5, 7), p(8, 10), p(11, 7)], color, width: w)
        case .minus:
            g.line(p(4, 8), p(12, 8), color, width: w)
        case .plus:
            g.line(p(4, 8), p(12, 8), color, width: w)
            g.line(p(8, 4), p(8, 12), color, width: w)
        }
    }
}

extension Icon: Equatable {}
