import Foundation
import ScreenshotCore
import WinSDK

/// What the user selected: a rectangle in virtual-screen PHYSICAL pixels, on one monitor.
struct CaptureRequest {
    let rect: CGRect
    let monitor: HMONITOR
    /// Physical pixels per DIP on that monitor (1.5 at 150 %).
    let scale: CGFloat
}

/// One dimmed, click-through-proof overlay per monitor. Dragging on a monitor
/// selects a region on that monitor; a click (or tiny drag) selects the whole
/// monitor; Esc or a right-click cancels. Mirrors the Mac's RegionSelectionController.
final class SelectionSession {
    private var overlays: [SelectionOverlay] = []
    private var completion: ((CaptureRequest?) -> Void)?
    private let hotKeyWindow: HWND?

    init(hotKeyWindow: HWND?) {
        self.hotKeyWindow = hotKeyWindow
    }

    var isActive: Bool { completion != nil }

    func begin(_ completion: @escaping (CaptureRequest?) -> Void) {
        self.completion = completion
        for monitor in Win32.allMonitors() {
            let overlay = SelectionOverlay(monitor: monitor, session: self)
            if overlay.show() { overlays.append(overlay) }
        }
        guard !overlays.isEmpty else { finish(nil); return }
        // The overlays may not get keyboard focus (Windows limits focus stealing), so
        // Esc is also a temporary global hotkey while selecting.
        RegisterHotKey(hotKeyWindow, HotKeyManager.cancelSelectionID, WindowsKeyCode.modNoRepeat, UINT(VK_ESCAPE))

        var cursor = POINT()
        GetCursorPos(&cursor)
        let active = MonitorFromPoint(cursor, DWORD(MONITOR_DEFAULTTONEAREST))
        (overlays.first { $0.monitor == active } ?? overlays[0]).activate()
    }

    func cancel() { finish(nil) }

    func finish(_ request: CaptureRequest?) {
        guard let completion else { return }
        self.completion = nil
        UnregisterHotKey(hotKeyWindow, HotKeyManager.cancelSelectionID)
        let closing = overlays
        overlays = []
        closing.forEach { $0.destroy() }
        completion(request)
    }

    var windows: [HWND] { overlays.compactMap(\.hwnd) }
}

private final class SelectionOverlay: Win32Window {
    let monitor: HMONITOR
    private weak var session: SelectionSession?
    /// Monitor rectangle in virtual-screen physical pixels.
    private let frame: CGRect
    private let scale: CGFloat
    private var surface: DIBSurface?
    private var start: CGPoint?
    private var current: CGPoint?
    /// Areas (overlay pixels) drawn over the plain dim last time.
    private var drawnRects: [CGRect] = []

    private static let windowClass = WindowClass(name: "ScreenshotApp.SelectionOverlay", style: 0, cursor: Win32.idcCross)
    /// Premultiplied black at the Mac's 35 % dim.
    private static let dimPixel = UInt32((RegionSelection.dimAlpha * 255).rounded()) << 24
    /// Alpha 1, not 0: fully transparent pixels of a layered window are click-through.
    private static let holePixel: UInt32 = 0x0100_0000

    init(monitor: HMONITOR, session: SelectionSession) {
        self.monitor = monitor
        self.session = session
        frame = Win32.monitorInfo(monitor).rcMonitor.cgRect
        scale = CGFloat(Win32.dpi(of: monitor)) / 96
    }

    /// Bounds in this overlay's DIPs (what RegionSelection's thresholds are in).
    private var boundsDIP: CGRect { CGRect(x: 0, y: 0, width: frame.width / scale, height: frame.height / scale) }

    func show() -> Bool {
        let ex = DWORD(WS_EX_LAYERED) | DWORD(WS_EX_TOPMOST) | DWORD(WS_EX_TOOLWINDOW)
        guard create(Self.windowClass, title: "Screenshot selection", style: DWORD(WS_POPUP), exStyle: ex, frame: frame),
              let hwnd, let surface = DIBSurface(width: Int(frame.width), height: Int(frame.height)) else {
            destroy()
            return false
        }
        self.surface = surface
        surface.fill(Self.dimPixel)
        // Never appear in screenshots (ours or anyone else's).
        SetWindowDisplayAffinity(hwnd, DWORD(WDA_EXCLUDEFROMCAPTURE))
        present(dirty: nil)
        ShowWindow(hwnd, SW_SHOWNOACTIVATE)
        return true
    }

    func activate() {
        guard let hwnd else { return }
        SetForegroundWindow(hwnd)
        SetFocus(hwnd)
    }

    override func handle(_ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        switch message {
        case UINT(WM_MOUSEACTIVATE):
            return LRESULT(MA_ACTIVATE)
        case UINT(WM_SETCURSOR):
            SetCursor(Win32.cursor(Win32.idcCross))
            return 1
        case UINT(WM_LBUTTONDOWN):
            let p = clamp(point(fromLParam: lParam))
            start = p
            current = p
            SetCapture(hwnd)
            redraw()
            return 0
        case UINT(WM_MOUSEMOVE):
            guard start != nil else { return 0 }
            current = clamp(point(fromLParam: lParam))
            redraw()
            return 0
        case UINT(WM_LBUTTONUP):
            guard let s = start else { return 0 }
            let c = clamp(point(fromLParam: lParam))
            start = nil
            current = nil
            ReleaseCapture()
            finish(from: s, to: c)
            return 0
        case UINT(WM_RBUTTONDOWN):
            session?.cancel()
            return 0
        case UINT(WM_KEYDOWN):
            if wParam == WPARAM(VK_ESCAPE) { session?.cancel() }
            return 0
        case UINT(WM_ERASEBKGND):
            return 1
        default:
            return nil
        }
    }

    // MARK: Geometry (DIPs relative to this monitor, like the Mac's points)

    private func clamp(_ pixel: CGPoint) -> CGPoint {
        RegionSelection.clamp(CGPoint(x: pixel.x / scale, y: pixel.y / scale), to: boundsDIP)
    }

    private func finish(from s: CGPoint, to c: CGPoint) {
        // A click (or tiny drag) captures the whole monitor.
        let rect = RegionSelection.resolve(RegionSelection.rect(from: s, to: c), screenBounds: boundsDIP)
        let px = pixelRect(rect)
        guard px.width >= 1, px.height >= 1 else { session?.cancel(); return }
        session?.finish(CaptureRequest(rect: px.offsetBy(dx: frame.minX, dy: frame.minY), monitor: monitor, scale: scale))
    }

    /// DIP rect -> whole physical pixels on this monitor.
    private func pixelRect(_ r: CGRect) -> CGRect {
        let x0 = (r.minX * scale).rounded(), y0 = (r.minY * scale).rounded()
        let x1 = min((r.maxX * scale).rounded(), frame.width), y1 = min((r.maxY * scale).rounded(), frame.height)
        return CGRect(x: x0, y: y0, width: max(x1 - x0, 0), height: max(y1 - y0, 0))
    }

    // MARK: Drawing

    private func redraw() {
        guard let surface else { return }
        var dirty = drawnRects
        for r in drawnRects { fill(r, Self.dimPixel) }
        drawnRects = []

        if let s = start, let c = current {
            let selection = RegionSelection.rect(from: s, to: c)
            if selection.width > 0, selection.height > 0 {
                let px = pixelRect(selection)
                fill(px, Self.holePixel)
                drawnRects.append(px)
                // 1-point white border just inside the selection.
                let t = max((scale).rounded(), 1)
                fill(CGRect(x: px.minX, y: px.minY, width: px.width, height: t), 0xFFFF_FFFF)
                fill(CGRect(x: px.minX, y: px.maxY - t, width: px.width, height: t), 0xFFFF_FFFF)
                fill(CGRect(x: px.minX, y: px.minY, width: t, height: px.height), 0xFFFF_FFFF)
                fill(CGRect(x: px.maxX - t, y: px.minY, width: t, height: px.height), 0xFFFF_FFFF)
                if let label = drawLabel(for: selection, selectionPixels: px, on: surface) { drawnRects.append(label) }
            }
        }
        dirty.append(contentsOf: drawnRects)
        present(dirty: dirty.reduce(CGRect.null) { $0.union($1) })
    }

    private func fill(_ r: CGRect, _ value: UInt32) {
        guard let surface else { return }
        let c = r.intersection(CGRect(x: 0, y: 0, width: surface.width, height: surface.height))
        guard !c.isNull, c.width > 0, c.height > 0 else { return }
        let x0 = Int(c.minX), x1 = Int(c.maxX.rounded(.up)), y0 = Int(c.minY), y1 = Int(c.maxY.rounded(.up))
        for y in y0..<y1 {
            (surface.bits + y * surface.width + x0).update(repeating: value, count: x1 - x0)
        }
    }

    /// "W × H" in pixels under the selection (above it if there's no room), like the Mac.
    private func drawLabel(for selection: CGRect, selectionPixels px: CGRect, on surface: DIBSurface) -> CGRect? {
        guard let bitmap = surface.makeBitmap(), let g = GpGraphics(bitmap: bitmap),
              let font = GpFont.ui(size: 12 * scale, semibold: true) else { return nil }
        let text = RegionSelection.sizeLabel(for: selection, scale: scale)
        let size = g.measure(text, font: font)
        var origin = CGPoint(x: px.minX, y: px.maxY + 6 * scale)
        if origin.y + size.height + 2 * scale > frame.height { origin.y = px.minY - 6 * scale - size.height }
        let bg = CGRect(x: origin.x - 4 * scale, y: origin.y - 2 * scale, width: size.width + 8 * scale, height: size.height + 4 * scale)
        g.fillRoundedRect(bg, radius: 4 * scale, 0xB300_0000)
        g.drawString(text, font: font, at: origin, 0xFFFF_FFFF)
        g.flush()
        return bg.insetBy(dx: -2, dy: -2).integral
    }

    /// Pushes the surface to the layered window (only `dirty` changed, if given).
    private func present(dirty: CGRect?) {
        guard let hwnd, let surface else { return }
        var blend = BLENDFUNCTION(BlendOp: BYTE(AC_SRC_OVER), BlendFlags: 0, SourceConstantAlpha: 255, AlphaFormat: BYTE(AC_SRC_ALPHA))
        var size = SIZE(cx: LONG(surface.width), cy: LONG(surface.height))
        var source = POINT(x: 0, y: 0)
        var destination = POINT(x: LONG(frame.minX), y: LONG(frame.minY))
        let screen = GetDC(nil)
        defer { ReleaseDC(nil, screen) }
        if let dirty, !dirty.isNull {
            var rect = RECT(dirty.intersection(CGRect(origin: .zero, size: surface.size)).integral)
            var info = UPDATELAYEREDWINDOWINFO()
            info.cbSize = DWORD(MemoryLayout<UPDATELAYEREDWINDOWINFO>.size)
            info.hdcDst = screen
            let ok: Bool = withUnsafeMutablePointer(to: &destination) { dst in
                withUnsafeMutablePointer(to: &size) { sz in
                    withUnsafeMutablePointer(to: &source) { src in
                        withUnsafeMutablePointer(to: &blend) { bl in
                            withUnsafeMutablePointer(to: &rect) { rc in
                                info.pptDst = UnsafePointer(dst)
                                info.psize = UnsafePointer(sz)
                                info.hdcSrc = surface.dc
                                info.pptSrc = UnsafePointer(src)
                                info.pblend = UnsafePointer(bl)
                                info.dwFlags = DWORD(ULW_ALPHA)
                                info.prcDirty = UnsafePointer(rc)
                                return UpdateLayeredWindowIndirect(hwnd, &info)
                            }
                        }
                    }
                }
            }
            if ok { return }
        }
        UpdateLayeredWindow(hwnd, screen, &destination, &size, surface.dc, &source, 0, &blend, DWORD(ULW_ALPHA))
    }
}

/// Grabs screen pixels with GDI. The process is per-monitor DPI aware, so
/// coordinates are physical pixels and nothing is scaled.
enum ScreenCapture {
    /// - Parameter exclude: our own windows (editors, colour picker) to keep out of
    ///   the shot, like the Mac app excludes itself via ScreenCaptureKit.
    static func capture(_ rect: CGRect, excluding exclude: [HWND]) -> PixelBuffer? {
        let w = Int(rect.width), h = Int(rect.height)
        guard w > 0, h > 0, let surface = DIBSurface(width: w, height: h) else { return nil }

        let hidden = exclude.filter { SetWindowDisplayAffinity($0, DWORD(WDA_EXCLUDEFROMCAPTURE)) }
        defer { hidden.forEach { SetWindowDisplayAffinity($0, DWORD(WDA_NONE)) } }
        // Let DWM compose a frame without the overlay (and with the exclusions applied).
        DwmFlush()
        DwmFlush()

        guard let screen = GetDC(nil) else { return nil }
        defer { ReleaseDC(nil, screen) }
        guard BitBlt(surface.dc, 0, 0, Int32(w), Int32(h), screen, Int32(rect.minX), Int32(rect.minY), SRCCOPY | CAPTUREBLT) else {
            Win32.log("BitBlt failed: \(Win32.describe(Win32.lastError))")
            return nil
        }
        GdiFlush()
        let buffer = PixelBuffer(width: w, height: h)
        withExtendedLifetime(surface) { buffer.pixels.update(from: surface.bits, count: w * h) }
        buffer.makeOpaque()
        return buffer
    }
}
