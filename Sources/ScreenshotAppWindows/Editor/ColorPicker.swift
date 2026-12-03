import CGdiPlus
import Foundation
import ScreenshotCore
import WinSDK

/// Small floating colour picker (saturation/brightness square, hue bar, preview and
/// hex value), the stand-in for macOS's shared colour panel. It edits the colour of
/// the editor it was opened from, live. Esc closes only the picker; the editor's
/// close-and-copy shortcut also closes it.
final class ColorPickerWindow: Win32Window {
    private(set) weak var editor: EditorWindow?
    private var hue: Double = 0
    private var saturation: Double = 1
    private var value: Double = 1
    private var dragging: Part?
    private var surface: DIBSurface?
    /// Cached saturation/value square for `squareHue`.
    private var square: PixelBuffer?
    private var squareHue: Double = -1
    private var hueBar: PixelBuffer?
    private var theme = Theme.current

    private enum Part { case square, hue }

    private static let windowClass = WindowClass(name: "ScreenshotApp.ColorPicker")
    // Layout in DIPs.
    private static let padding: CGFloat = 12
    private static let squareSize = CGSize(width: 220, height: 160)
    private static let hueHeight: CGFloat = 14
    private static let previewHeight: CGFloat = 24
    private static var contentSize: CGSize {
        CGSize(width: squareSize.width + 2 * padding,
               height: padding + squareSize.height + 10 + hueHeight + 12 + previewHeight + padding)
    }

    init(editor: EditorWindow) {
        self.editor = editor
        super.init()
        syncFromEditor()
    }

    func show(near anchor: CGRect?) {
        guard let owner = editor?.hwnd else { return }
        let dpi = GetDpiForWindow(owner)
        let s = CGFloat(dpi) / 96
        let style = DWORD(WS_POPUP) | DWORD(WS_CAPTION) | DWORD(WS_SYSMENU)
        let ex = DWORD(WS_EX_TOOLWINDOW)
        var r = RECT(left: 0, top: 0, right: LONG(Self.contentSize.width * s), bottom: LONG(Self.contentSize.height * s))
        AdjustWindowRectExForDpi(&r, style, false, ex, dpi)
        let size = r.cgRect.size
        var origin = CGPoint(x: (anchor?.minX ?? 100) - 20 * s, y: (anchor?.maxY ?? 100) + 8 * s)
        let work = Win32.monitorInfo(MonitorFromWindow(owner, DWORD(MONITOR_DEFAULTTONEAREST))).rcWork.cgRect
        origin.x = min(max(origin.x, work.minX), work.maxX - size.width)
        origin.y = min(max(origin.y, work.minY), work.maxY - size.height)
        // Owned by the editor: stays above it and goes away with it.
        guard create(Self.windowClass, title: "Colours", style: style, exStyle: ex,
                     frame: CGRect(origin: origin, size: size), owner: owner), let hwnd else { return }
        var dark: Int32 = theme.dark ? 1 : 0
        DwmSetWindowAttribute(hwnd, DWORD(DWMWA_USE_IMMERSIVE_DARK_MODE.rawValue), &dark, DWORD(MemoryLayout<Int32>.size))
        ShowWindow(hwnd, SW_SHOW)
        SetForegroundWindow(hwnd)
    }

    /// Picks up the editor's current colour (e.g. after a swatch click), keeping the
    /// hue when the colour is grey.
    func syncFromEditor() {
        guard let color = editor?.model.color, dragging == nil else { return }
        let current = RGBAColor(hue: hue, saturation: saturation, value: value)
        guard current.argb32 != color.withAlpha(1).argb32 else { return }
        let hsv = color.hsv
        if hsv.saturation > 0.0001, hsv.value > 0.0001 { hue = hsv.hue }
        if hsv.value > 0.0001 { saturation = hsv.saturation }
        value = hsv.value
        invalidate()
    }

    // MARK: Layout (DIPs)

    private var squareRect: CGRect { CGRect(origin: CGPoint(x: Self.padding, y: Self.padding), size: Self.squareSize) }
    private var hueRect: CGRect {
        CGRect(x: Self.padding, y: squareRect.maxY + 10, width: Self.squareSize.width, height: Self.hueHeight)
    }
    private var previewRect: CGRect {
        CGRect(x: Self.padding, y: hueRect.maxY + 12, width: 56, height: Self.previewHeight)
    }

    // MARK: Messages

    override func handle(_ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        switch message {
        case UINT(WM_PAINT):
            paint()
            return 0
        case UINT(WM_ERASEBKGND):
            return 1
        case UINT(WM_KEYDOWN):
            if wParam == WPARAM(VK_ESCAPE), KeyEvent.currentModifiers.isEmpty { destroy() }
            return 0
        case UINT(WM_LBUTTONDOWN):
            let p = dip(point(fromLParam: lParam))
            if squareRect.insetBy(dx: -4, dy: -4).contains(p) {
                dragging = .square
            } else if hueRect.insetBy(dx: -4, dy: -4).contains(p) {
                dragging = .hue
            } else {
                return 0
            }
            SetCapture(hwnd)
            update(at: p)
            return 0
        case UINT(WM_MOUSEMOVE):
            if dragging != nil { update(at: dip(point(fromLParam: lParam))) }
            return 0
        case UINT(WM_LBUTTONUP), UINT(WM_CAPTURECHANGED):
            if dragging != nil {
                dragging = nil
                if message == UINT(WM_LBUTTONUP) { ReleaseCapture() }
            }
            return 0
        case UINT(WM_DPICHANGED):
            if let suggested = UnsafePointer<RECT>(bitPattern: Int(lParam))?.pointee, let hwnd {
                SetWindowPos(hwnd, nil, suggested.left, suggested.top, suggested.right - suggested.left,
                             suggested.bottom - suggested.top, UINT(SWP_NOZORDER) | UINT(SWP_NOACTIVATE))
            }
            square = nil
            hueBar = nil
            invalidate()
            return 0
        default:
            return nil
        }
    }

    private func dip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / dpiScale, y: p.y / dpiScale) }

    private func update(at p: CGPoint) {
        switch dragging {
        case .square:
            let r = squareRect
            saturation = Double(min(max((p.x - r.minX) / r.width, 0), 1))
            value = Double(1 - min(max((p.y - r.minY) / r.height, 0), 1))
        case .hue:
            let r = hueRect
            hue = Double(min(max((p.x - r.minX) / r.width, 0), 0.9999))
        case nil:
            return
        }
        editor?.model.color = RGBAColor(hue: hue, saturation: saturation, value: value)
        invalidate()
    }

    // MARK: Painting

    private func paint() {
        guard let hwnd else { return }
        var ps = PAINTSTRUCT()
        guard let hdc = BeginPaint(hwnd, &ps) else { return }
        defer { EndPaint(hwnd, &ps) }
        let size = clientSize
        let w = Int(size.width), h = Int(size.height)
        guard w > 0, h > 0 else { return }
        if surface?.width != w || surface?.height != h { surface = DIBSurface(width: w, height: h) }
        guard let surface, let bitmap = surface.makeBitmap(), let g = GpGraphics(bitmap: bitmap) else { return }
        let s = dpiScale
        g.clear(theme.toolbarBackground)

        // Saturation (x) / brightness (y) square for the current hue.
        let sq = scaled(squareRect, s)
        if square == nil || squareHue != hue || square?.width != Int(sq.width) || square?.height != Int(sq.height) {
            square = makeSquare(width: Int(sq.width), height: Int(sq.height))
            squareHue = hue
        }
        if let square, let b = GpBitmap(wrapping: square) {
            g.setInterpolation(Int32(CGP_InterpolationModeNearestNeighbor))
            g.draw(b, in: sq)
        }
        g.stroke(sq.insetBy(dx: 0.5, dy: 0.5), theme.controlBorder, width: 1)
        let knob = CGPoint(x: sq.minX + CGFloat(saturation) * sq.width, y: sq.minY + CGFloat(1 - value) * sq.height)
        let k = 6 * s
        g.strokeEllipse(CGRect(x: knob.x - k, y: knob.y - k, width: 2 * k, height: 2 * k), 0xFF00_0000, width: 3 * s)
        g.strokeEllipse(CGRect(x: knob.x - k, y: knob.y - k, width: 2 * k, height: 2 * k), 0xFFFF_FFFF, width: 1.5 * s)

        // Hue bar.
        let hr = scaled(hueRect, s)
        if hueBar == nil || hueBar?.width != Int(hr.width) || hueBar?.height != Int(hr.height) {
            hueBar = makeHueBar(width: Int(hr.width), height: Int(hr.height))
        }
        if let hueBar, let b = GpBitmap(wrapping: hueBar) {
            g.draw(b, in: hr)
        }
        g.stroke(hr.insetBy(dx: 0.5, dy: 0.5), theme.controlBorder, width: 1)
        let hx = hr.minX + CGFloat(hue) * hr.width
        let marker = CGRect(x: hx - 3 * s, y: hr.minY - 2 * s, width: 6 * s, height: hr.height + 4 * s)
        g.fillRoundedRect(marker, radius: 2 * s, 0xFFFF_FFFF)
        g.strokeRoundedRect(marker, radius: 2 * s, 0xFF00_0000, width: 1 * s)

        // Preview + hex.
        let color = RGBAColor(hue: hue, saturation: saturation, value: value)
        let pr = scaled(previewRect, s)
        g.fillRoundedRect(pr, radius: 4 * s, color.argb32)
        g.strokeRoundedRect(pr.insetBy(dx: 0.5, dy: 0.5), radius: 4 * s, theme.controlBorder, width: 1)
        if let font = GpFont.ui(size: 13 * s) {
            let text = color.hexString
            let t = g.measure(text, font: font)
            g.drawString(text, font: font, at: CGPoint(x: pr.maxX + 10 * s, y: pr.midY - t.height / 2), theme.text)
        }
        g.flush()
        BitBlt(hdc, 0, 0, Int32(w), Int32(h), surface.dc, 0, 0, SRCCOPY)
    }

    private func scaled(_ r: CGRect, _ s: CGFloat) -> CGRect {
        CGRect(x: (r.minX * s).rounded(), y: (r.minY * s).rounded(), width: (r.width * s).rounded(), height: (r.height * s).rounded())
    }

    private func makeSquare(width: Int, height: Int) -> PixelBuffer {
        let buffer = PixelBuffer(width: max(width, 1), height: max(height, 1))
        let pure = RGBAColor(hue: hue, saturation: 1, value: 1)
        for y in 0..<buffer.height {
            let v = 1 - Double(y) / Double(max(buffer.height - 1, 1))
            for x in 0..<buffer.width {
                let s = Double(x) / Double(max(buffer.width - 1, 1))
                let c = RGBAColor(red: (1 - s + s * pure.red) * v, green: (1 - s + s * pure.green) * v, blue: (1 - s + s * pure.blue) * v)
                buffer[x, y] = c.argb32
            }
        }
        return buffer
    }

    private func makeHueBar(width: Int, height: Int) -> PixelBuffer {
        let buffer = PixelBuffer(width: max(width, 1), height: max(height, 1))
        for x in 0..<buffer.width {
            let c = RGBAColor(hue: Double(x) / Double(buffer.width), saturation: 1, value: 1).argb32
            for y in 0..<buffer.height { buffer[x, y] = c }
        }
        return buffer
    }
}
