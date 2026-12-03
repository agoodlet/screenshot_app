import AppKit
import Carbon.HIToolbox

/// Puts a dimmed overlay window on every screen, lets the user drag a rectangle
/// on one of them, and reports the result as a CaptureRequest (or nil if cancelled).
@MainActor
final class RegionSelectionController {
    private var windows: [SelectionOverlayWindow] = []
    private var keyMonitor: Any?
    private var completion: ((CaptureRequest?) -> Void)?
    private var cursorPushed = false

    func begin(completion: @escaping (CaptureRequest?) -> Void) {
        self.completion = completion

        for screen in NSScreen.screens {
            let window = SelectionOverlayWindow(screen: screen)
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.onFinish = { [weak self] rect in self?.finish(viewRect: rect, screen: screen) }
            view.onCancel = { [weak self] in self?.end(with: nil) }
            window.contentView = view
            window.orderFrontRegardless() // show even though we're not the active app yet
            windows.append(window)
        }

        // An accessory app isn't active by default; we must be active to receive key events (Esc).
        NSApp.activate(ignoringOtherApps: true)
        let mouse = NSEvent.mouseLocation // global, bottom-left origin, points
        let target = windows.first { $0.frame.contains(mouse) } ?? windows.first
        target?.makeKey()
        target?.makeFirstResponder(target?.contentView)

        // Local monitor: sees every keyDown delivered to *our* app before any window does.
        // Returning nil swallows the event.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == UInt16(kVK_Escape) {
                self?.end(with: nil)
                return nil
            }
            return event
        }

        NSCursor.crosshair.push()
        cursorPushed = true
    }

    /// Cancels the selection (same as pressing Esc in the overlay).
    func cancel() {
        end(with: nil)
    }

    /// `viewRect` is in the overlay view's coordinates: points, BOTTOM-left origin,
    /// and the view exactly covers `screen.frame`.
    private func finish(viewRect: CGRect, screen: NSScreen) {
        guard let displayID = screen.displayID else { end(with: nil); return }
        let scale = screen.backingScaleFactor

        // Flip Y: AppKit (bottom-left) -> ScreenCaptureKit sourceRect (top-left).
        var rect = CGRect(x: viewRect.minX,
                          y: screen.frame.height - viewRect.maxY,
                          width: viewRect.width,
                          height: viewRect.height)
        // Snap to whole device pixels so the captured image isn't resampled.
        rect = CGRect(x: (rect.minX * scale).rounded(.down) / scale,
                      y: (rect.minY * scale).rounded(.down) / scale,
                      width: (rect.width * scale).rounded() / scale,
                      height: (rect.height * scale).rounded() / scale)

        end(with: CaptureRequest(displayID: displayID, rect: rect, scale: scale))
    }

    private func end(with request: CaptureRequest?) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if cursorPushed { NSCursor.pop(); cursorPushed = false }
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()

        let completion = self.completion
        self.completion = nil
        completion?(request)
    }
}
