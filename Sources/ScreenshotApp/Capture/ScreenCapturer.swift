import AppKit
import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case displayNotFound
    case emptyRegion

    var errorDescription: String? {
        switch self {
        case .displayNotFound: return "The selected display is no longer available."
        case .emptyRegion: return "The selected region is empty."
        }
    }
}

/// One-shot capture of a rectangle on one display with ScreenCaptureKit.
enum ScreenCapturer {
    static func capture(_ request: CaptureRequest) async throws -> CGImage {
        guard request.rect.width >= 1, request.rect.height >= 1 else { throw CaptureError.emptyRegion }

        // Snapshot of everything capturable right now. This call is also what makes
        // TCC check (and, if undetermined, prompt for) Screen Recording access.
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)

        guard let display = content.displays.first(where: { $0.displayID == request.displayID }) else {
            throw CaptureError.displayNotFound
        }

        // Exclude our own app so the dimming overlay can never end up in the image,
        // even if the window server hasn't removed it yet.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownApps = content.applications.filter { $0.processID == ownPID }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])

        // The filter knows the display's real point->pixel scale; prefer it over NSScreen's.
        let scale = CGFloat(filter.pointPixelScale) > 0 ? CGFloat(filter.pointPixelScale) : request.scale

        let config = SCStreamConfiguration()
        config.sourceRect = request.rect                       // points, display-local, top-left origin
        config.width = Int((request.rect.width * scale).rounded())   // output size in PIXELS
        config.height = Int((request.rect.height * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best                       // native pixels, not downscaled
        config.colorSpaceName = CGColorSpace.sRGB

        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
