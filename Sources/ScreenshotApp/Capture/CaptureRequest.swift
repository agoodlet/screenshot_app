import AppKit
import CoreGraphics

/// Everything ScreenCapturer needs, in ScreenCaptureKit's coordinate space.
struct CaptureRequest {
    /// Which physical display (CGDirectDisplayID == SCDisplay.displayID).
    let displayID: CGDirectDisplayID
    /// Region in *points*, origin at the display's TOP-LEFT (SCStreamConfiguration.sourceRect space).
    let rect: CGRect
    /// Pixels per point for that display (2.0 on Retina, 1.0 on most external monitors).
    let scale: CGFloat
}

extension NSScreen {
    /// The CGDirectDisplayID behind this NSScreen. AppKit only exposes it via deviceDescription.
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}
