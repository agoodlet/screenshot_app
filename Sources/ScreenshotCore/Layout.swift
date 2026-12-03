import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Sizing rules shared by the macOS and Windows editors. Units are points on
/// macOS and device-independent pixels (1/96 inch) on Windows.
public enum EditorLayout {
    /// Gap kept around the image inside the canvas.
    public static let canvasMargin: CGFloat = 32
    public static let minimumContentSize = CGSize(width: 640, height: 320)

    /// View points per image pixel. Never larger than the image's natural size
    /// (1 / scale, i.e. 1:1 with the screen it came from); smaller if the window is smaller.
    public static func fitScale(container: CGSize, pixelSize: CGSize, scale: CGFloat) -> CGFloat {
        let natural = 1 / max(scale, 1)
        let w = max(container.width - canvasMargin, 50) / pixelSize.width
        let h = max(container.height - canvasMargin, 50) / pixelSize.height
        return max(min(natural, w, h), 0.01)
    }

    /// Initial editor content size for an image of `pointSize`, on a screen whose
    /// usable area is `visible`.
    public static func initialContentSize(pointSize: CGSize, visible: CGSize) -> CGSize {
        CGSize(width: min(max(pointSize.width + 48, 760), visible.width * 0.9),
               height: min(max(pointSize.height + 110, 420), visible.height * 0.9))
    }
}

/// Region-selection rules shared by both overlays. Coordinates are whatever the
/// overlay uses (points on macOS, physical pixels on Windows) as long as they are
/// consistent.
public enum RegionSelection {
    /// Selections smaller than this in either direction count as a click.
    public static let clickThreshold: CGFloat = 4
    /// Dimming over the unselected area.
    public static let dimAlpha: Double = 0.35

    public static func rect(from start: CGPoint, to current: CGPoint) -> CGRect {
        CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
               width: abs(start.x - current.x), height: abs(start.y - current.y))
    }

    /// Keep the selection on the screen it started on.
    public static func clamp(_ p: CGPoint, to bounds: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
    }

    /// A click (or tiny drag) captures the whole screen the overlay covers.
    public static func resolve(_ rect: CGRect, screenBounds: CGRect) -> CGRect {
        rect.width < clickThreshold || rect.height < clickThreshold ? screenBounds : rect
    }

    /// Size label in *pixels* (what the user will actually get), e.g. "640 × 480".
    public static func sizeLabel(for rect: CGRect, scale: CGFloat) -> String {
        "\(Int((rect.width * scale).rounded())) × \(Int((rect.height * scale).rounded()))"
    }

    /// Snap to whole device pixels so the captured image isn't resampled.
    public static func snapToPixels(_ rect: CGRect, scale: CGFloat) -> CGRect {
        CGRect(x: (rect.minX * scale).rounded(.down) / scale,
               y: (rect.minY * scale).rounded(.down) / scale,
               width: (rect.width * scale).rounded() / scale,
               height: (rect.height * scale).rounded() / scale)
    }
}

public enum ExportNaming {
    /// "Screenshot 2026-12-01 at 08.42.10.png", like macOS's own naming. No colons,
    /// so it is also a valid Windows file name.
    public static func defaultFileName(date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Screenshot \(formatter.string(from: date)).png"
    }
}
