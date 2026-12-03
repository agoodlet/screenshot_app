import Foundation
import ScreenshotCore
import WinSDK

/// Icons drawn at runtime with GDI+ (the exe has no resources): a viewfinder with
/// a lens, like the Mac's "camera.viewfinder" menu-bar symbol.
enum AppIconFactory {
    /// Notification-area icon: monochrome, white on a dark taskbar, black on a light one.
    static func trayIcon(dpi: UINT) -> HICON? {
        let size = Int(GetSystemMetricsForDpi(SM_CXSMICON, dpi))
        let color: UInt32 = Win32.systemUsesLightTheme ? 0xFF1C_1C1C : 0xFFFF_FFFF
        return makeIcon(size: max(size, 16), background: nil, foreground: color)
    }

    /// Window / taskbar icon: white viewfinder on a blue tile.
    static func appIcon(size: Int) -> HICON? {
        makeIcon(size: max(size, 16), background: 0xFF0A_84FF, foreground: 0xFFFF_FFFF)
    }

    static func makeIcon(size: Int, background: UInt32?, foreground: UInt32) -> HICON? {
        let buffer = PixelBuffer(width: size, height: size)
        guard let bitmap = GpBitmap(wrapping: buffer) else { return nil }
        do {
            guard let g = GpGraphics(bitmap: bitmap) else { return nil }
            let s = CGFloat(size) / 16
            g.scale(s, s)
            var box = CGRect(x: 1, y: 1, width: 14, height: 14)
            if let background {
                g.fillRoundedRect(CGRect(x: 0.5, y: 0.5, width: 15, height: 15), radius: 3.5, background)
                box = box.insetBy(dx: 2.5, dy: 2.5)
            }
            let w: CGFloat = background == nil ? 1.6 : 1.3
            let l = box.width * 0.3
            let i = w / 2
            let x0 = box.minX + i, x1 = box.maxX - i, y0 = box.minY + i, y1 = box.maxY - i
            g.polyline([CGPoint(x: x0, y: y0 + l), CGPoint(x: x0, y: y0), CGPoint(x: x0 + l, y: y0)], foreground, width: w)
            g.polyline([CGPoint(x: x1 - l, y: y0), CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y0 + l)], foreground, width: w)
            g.polyline([CGPoint(x: x0, y: y1 - l), CGPoint(x: x0, y: y1), CGPoint(x: x0 + l, y: y1)], foreground, width: w)
            g.polyline([CGPoint(x: x1 - l, y: y1), CGPoint(x: x1, y: y1), CGPoint(x: x1, y: y1 - l)], foreground, width: w)
            let r = box.width * 0.17
            g.fillEllipse(CGRect(x: box.midX - r, y: box.midY - r, width: 2 * r, height: 2 * r), foreground)
            g.flush()
        }
        return bitmap.makeIcon()
    }
}
