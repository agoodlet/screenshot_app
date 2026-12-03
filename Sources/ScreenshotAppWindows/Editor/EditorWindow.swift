import CGdiPlus
import Foundation
import ScreenshotCore
import WinSDK

/// One annotation editor: a custom-drawn toolbar over a zoom-to-fit canvas.
/// The shared EditorModel does the editing; this class turns Win32 input into
/// model calls and paints the model. Windows counterpart of the Mac's
/// EditorWindowController + EditorView.
final class EditorWindow: Win32Window {
    let model: EditorModel
    let undoStack = UndoStack()
    let painter: AnnotationPainter
    /// Physical pixels per DIP of the monitor the screenshot came from.
    let scale: CGFloat
    /// Editor-local close-and-copy shortcut (config key `closeAndCopy`, default Esc).
    var closeAndCopyShortcut = Shortcut.defaultCloseAndCopy(for: .windows)
    var onCloseAndCopy: ((EditorWindow) -> Void)?
    var onOpenColorPicker: ((EditorWindow) -> Void)?
    /// Called after any change the colour picker may want to reflect.
    var onModelChange: (() -> Void)?

    private static let windowClass = WindowClass(name: "ScreenshotApp.Editor",
                                                 style: UINT(CS_HREDRAW) | UINT(CS_VREDRAW) | UINT(CS_DBLCLKS))
    private static let showTextPromptMessage = UINT(WM_APP) + 10

    private var theme = Theme.current
    private var backBuffer: DIBSurface?
    /// Screenshot + committed annotations, re-rendered only when they change.
    private var composite: PixelBuffer
    private var compositeAnnotations: [Annotation] = []
    /// Composite + the shape being dragged out.
    private var draftBuffer: PixelBuffer?
    private var toolbar = ToolbarLayout(width: 0, showsFontSize: false)
    private var tooltip: HWND?
    private var tooltipCount = 0
    private var hovered: ToolbarItem?
    private var pressed: ToolbarItem?
    private var draggingSlider = false
    private var draggingCanvas = false
    private var trackingMouse = false
    private var lastCanvasPoint = CGPoint.zero
    private var invalidatePending = false

    init(image: PixelBuffer, scale: CGFloat) {
        self.scale = scale
        painter = AnnotationPainter(base: image, scale: scale)
        composite = image.copy()
        let metrics = TextMetrics.shared
        model = EditorModel(pixelSize: CGSize(width: image.width, height: image.height), scale: scale,
                            undo: undoStack, measure: { metrics.measure($0, fontSize: $1) })
        super.init()
        model.onWillChange = { [weak self] in self?.setNeedsDisplay() }
        undoStack.onChange = { [weak self] in self?.setNeedsDisplay() }
    }

    // MARK: Showing

    /// Opens the window centred on `monitor`, sized like the Mac editor.
    func show(on monitor: HMONITOR?) {
        let info = Win32.monitorInfo(monitor)
        let work = info.rcWork.cgRect
        let monitorScale = CGFloat(Win32.dpi(of: monitor)) / 96
        let pointSize = CGSize(width: model.pixelSize.width / scale, height: model.pixelSize.height / scale)
        let visible = CGSize(width: work.width / monitorScale, height: work.height / monitorScale)
        var content = EditorLayout.initialContentSize(pointSize: pointSize, visible: visible)
        content.width = min(max(content.width, minimumContentSize.width), visible.width)
        let frameSize = windowSize(forContent: content, dpi: UINT(monitorScale * 96))
        let frame = CGRect(x: (work.midX - frameSize.width / 2).rounded(), y: (work.midY - frameSize.height / 2).rounded(),
                           width: frameSize.width, height: frameSize.height)

        let title = "Screenshot — \(Int(model.pixelSize.width)) × \(Int(model.pixelSize.height))"
        guard create(Self.windowClass, title: title, style: DWORD(WS_OVERLAPPEDWINDOW), frame: frame), let hwnd else { return }
        applyTheme()
        createTooltip()
        relayout()
        ShowWindow(hwnd, SW_SHOW)
        SetForegroundWindow(hwnd)
    }

    private static let windowStyle = DWORD(WS_OVERLAPPEDWINDOW)

    private func windowSize(forContent content: CGSize, dpi: UINT) -> CGSize {
        let s = CGFloat(dpi) / 96
        var r = RECT(left: 0, top: 0, right: LONG((content.width * s).rounded()), bottom: LONG((content.height * s).rounded()))
        AdjustWindowRectExForDpi(&r, Self.windowStyle, false, 0, dpi)
        return r.cgRect.size
    }

    private var minimumContentSize: CGSize {
        CGSize(width: max(EditorLayout.minimumContentSize.width, ToolbarLayout(width: 0, showsFontSize: false).naturalWidth),
               height: EditorLayout.minimumContentSize.height)
    }

    private func applyTheme() {
        theme = Theme.current
        guard let hwnd else { return }
        var dark: Int32 = theme.dark ? 1 : 0
        DwmSetWindowAttribute(hwnd, DWORD(DWMWA_USE_IMMERSIVE_DARK_MODE.rawValue), &dark, DWORD(MemoryLayout<Int32>.size))
    }

    // MARK: Geometry (physical pixels unless noted)

    private var toolbarHeight: CGFloat { (ToolbarLayout.height * dpiScale).rounded() }

    /// The area below the toolbar and its divider.
    private var canvasArea: CGRect {
        let size = clientSize
        let top = toolbarHeight + 1
        return CGRect(x: 0, y: top, width: size.width, height: max(size.height - top, 0))
    }

    /// DIPs per image pixel (the model's view scale), as on the Mac: never larger than
    /// the image's natural size, smaller if the window is smaller.
    private var fit: CGFloat {
        let area = canvasArea
        return EditorLayout.fitScale(container: CGSize(width: area.width / dpiScale, height: area.height / dpiScale),
                                     pixelSize: model.pixelSize, scale: scale)
    }

    /// Where the image is drawn, centred in the canvas area.
    private var canvasRect: CGRect {
        let area = canvasArea
        let f = fit * dpiScale
        let w = (model.pixelSize.width * f).rounded(), h = (model.pixelSize.height * f).rounded()
        return CGRect(x: (area.midX - w / 2).rounded(), y: (area.midY - h / 2).rounded(), width: w, height: h)
    }

    private func imagePoint(_ p: CGPoint) -> CGPoint {
        let r = canvasRect
        return CGPoint(x: (p.x - r.minX) * model.pixelSize.width / max(r.width, 1),
                       y: (p.y - r.minY) * model.pixelSize.height / max(r.height, 1))
    }

    private func screenPoint(_ p: CGPoint) -> CGPoint {
        let r = canvasRect
        return CGPoint(x: r.minX + p.x * r.width / model.pixelSize.width, y: r.minY + p.y * r.height / model.pixelSize.height)
    }

    private func screenRect(_ r: CGRect) -> CGRect {
        let a = screenPoint(CGPoint(x: r.minX, y: r.minY)), b = screenPoint(CGPoint(x: r.maxX, y: r.maxY))
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    private var showsFontSize: Bool { model.tool == .text || model.selectedIsText }

    private func relayout() {
        let layout = ToolbarLayout(width: clientSize.width / dpiScale, showsFontSize: showsFontSize)
        let changed = layout.frames.map(\.rect) != toolbar.frames.map(\.rect) || layout.showsFontSize != toolbar.showsFontSize
        toolbar = layout
        if changed { updateTooltips() }
    }

    // MARK: Model changes

    private func setNeedsDisplay() {
        guard !invalidatePending, let hwnd else { return }
        invalidatePending = true
        // The model notifies BEFORE changing; repaint (and re-layout) once it's done.
        PostMessageW(hwnd, UINT(WM_APP) + 11, 0, 0)
    }

    // MARK: Messages

    override func handle(_ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        switch message {
        case UINT(WM_APP) + 11:
            invalidatePending = false
            relayout()
            invalidate()
            onModelChange?()
            return 0
        case Self.showTextPromptMessage:
            showTextPrompt()
            return 0
        case UINT(WM_PAINT):
            paint()
            return 0
        case UINT(WM_ERASEBKGND):
            return 1
        case UINT(WM_SIZE):
            relayout()
            invalidate()
            return 0
        case UINT(WM_GETMINMAXINFO):
            if let info = UnsafeMutablePointer<MINMAXINFO>(bitPattern: Int(lParam)) {
                let size = windowSize(forContent: minimumContentSize, dpi: dpi)
                info.pointee.ptMinTrackSize = POINT(x: LONG(size.width), y: LONG(size.height))
            }
            return 0
        case UINT(WM_DPICHANGED):
            if let suggested = UnsafePointer<RECT>(bitPattern: Int(lParam))?.pointee, let hwnd {
                SetWindowPos(hwnd, nil, suggested.left, suggested.top, suggested.right - suggested.left,
                             suggested.bottom - suggested.top, UINT(SWP_NOZORDER) | UINT(SWP_NOACTIVATE))
            }
            relayout()
            updateTooltips()
            invalidate()
            return 0
        case UINT(WM_SETTINGCHANGE), UINT(WM_THEMECHANGED), UINT(WM_DWMCOLORIZATIONCOLORCHANGED):
            applyTheme()
            invalidate()
            return nil
        case UINT(WM_LBUTTONDOWN), UINT(WM_LBUTTONDBLCLK):
            mouseDown(at: point(fromLParam: lParam), clickCount: message == UINT(WM_LBUTTONDBLCLK) ? 2 : 1)
            return 0
        case UINT(WM_MOUSEMOVE):
            mouseMoved(to: point(fromLParam: lParam))
            return 0
        case UINT(WM_LBUTTONUP):
            mouseUp(at: point(fromLParam: lParam))
            return 0
        case UINT(WM_MOUSELEAVE):
            trackingMouse = false
            if hovered != nil { hovered = nil; invalidate() }
            return 0
        case UINT(WM_CAPTURECHANGED):
            // Capture taken away mid-drag (e.g. Alt+Tab): finish the drag where it was.
            if draggingCanvas { endCanvasDrag(at: lastCanvasPoint) }
            draggingSlider = false
            if pressed != nil { pressed = nil; invalidate() }
            return 0
        case UINT(WM_KEYDOWN), UINT(WM_SYSKEYDOWN):
            return keyDown(message, wParam, lParam)
        case UINT(WM_CHAR):
            return character(wParam)
        default:
            return nil
        }
    }

    // MARK: Keyboard

    private func keyDown(_ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        // Close-and-copy first, with its own exact modifier match (like the Mac).
        if KeyEvent.matches(closeAndCopyShortcut, wParam: wParam, lParam: lParam) {
            onCloseAndCopy?(self)
            return 0
        }
        let mods = KeyEvent.currentModifiers
        let vk = Int32(truncatingIfNeeded: wParam)
        if mods == .control {
            switch vk {
            case 0x5A: model.undo(); return 0 // Z
            case 0x59: model.redo(); return 0 // Y
            case 0x43: copyToClipboard(); return 0 // C
            case 0x53: save(); return 0 // S
            case 0x57: destroy(); return 0 // W
            default: break
            }
        } else if mods == [.control, .shift], vk == 0x5A {
            model.redo()
            return 0
        } else if mods.isEmpty {
            switch vk {
            case VK_DELETE, VK_BACK:
                model.deleteSelected()
                return 0
            case VK_ESCAPE:
                model.selectedID = nil
                return 0
            default: break
            }
        }
        return message == UINT(WM_SYSKEYDOWN) ? nil : 0
    }

    /// Single letters pick tools (V A R P T H B), typed without modifiers.
    private func character(_ wParam: WPARAM) -> LRESULT? {
        guard KeyEvent.currentModifiers.isEmpty,
              let scalar = Unicode.Scalar(UInt32(truncatingIfNeeded: wParam)) else { return 0 }
        if let tool = Tool(rawValue: String(Character(scalar)).lowercased()) {
            model.tool = tool
        }
        return 0
    }

    // MARK: Mouse

    private func mouseDown(at p: CGPoint, clickCount: Int) {
        guard let hwnd else { return }
        SetFocus(hwnd)
        if p.y < toolbarHeight {
            let dip = CGPoint(x: p.x / dpiScale, y: p.y / dpiScale)
            guard let item = toolbar.item(at: dip), isEnabled(item) else { return }
            pressed = item
            SetCapture(hwnd)
            switch item {
            case let .tool(tool):
                model.tool = tool
            case let .swatch(index):
                model.color = RGBAColor.swatches[index]
            case .widthSlider:
                draggingSlider = true
                updateSlider(dip.x)
            default:
                break
            }
            invalidate()
            return
        }
        guard canvasRect.contains(p) else { return }
        draggingCanvas = true
        lastCanvasPoint = p
        SetCapture(hwnd)
        model.isPointerDown = true
        model.dragBegan(at: imagePoint(p), viewScale: fit, clickCount: clickCount)
        model.dragChanged(to: imagePoint(p))
    }

    private func mouseMoved(to p: CGPoint) {
        if !trackingMouse, let hwnd {
            var tme = TRACKMOUSEEVENT(cbSize: DWORD(MemoryLayout<TRACKMOUSEEVENT>.size), dwFlags: DWORD(TME_LEAVE), hwndTrack: hwnd, dwHoverTime: 0)
            trackingMouse = TrackMouseEvent(&tme)
        }
        if draggingCanvas {
            lastCanvasPoint = p
            model.dragChanged(to: imagePoint(p))
            return
        }
        let dip = CGPoint(x: p.x / dpiScale, y: p.y / dpiScale)
        if draggingSlider {
            updateSlider(dip.x)
            return
        }
        let item = p.y < toolbarHeight ? toolbar.item(at: dip) : nil
        if item != hovered {
            hovered = item
            invalidate()
        }
    }

    private func mouseUp(at p: CGPoint) {
        if draggingCanvas {
            endCanvasDrag(at: p)
            ReleaseCapture()
            return
        }
        let item = pressed
        let wasSlider = draggingSlider
        draggingSlider = false
        pressed = nil
        ReleaseCapture()
        invalidate()
        guard let item, !wasSlider else { return }
        let dip = CGPoint(x: p.x / dpiScale, y: p.y / dpiScale)
        guard toolbar.item(at: dip) == item, isEnabled(item) else { return }
        perform(item)
    }

    private func endCanvasDrag(at p: CGPoint) {
        guard draggingCanvas else { return }
        draggingCanvas = false
        model.dragEnded(at: imagePoint(p))
        model.isPointerDown = false
        invalidate()
        if model.pendingTextLocation != nil, let hwnd {
            // Ask for the text after the mouse-up has been fully handled.
            PostMessageW(hwnd, Self.showTextPromptMessage, 0, 0)
        }
    }

    private func updateSlider(_ x: CGFloat) {
        guard let rect = toolbar.frame(of: .widthSlider) else { return }
        model.strokeWidth = ToolbarLayout.sliderValue(at: x, in: rect, range: EditorModel.strokeWidthRange)
    }

    private func isEnabled(_ item: ToolbarItem) -> Bool {
        switch item {
        case .undo: return model.canUndo
        case .redo: return model.canRedo
        case .delete: return model.selectedID != nil
        case .fontSizeDown: return model.fontSize > EditorModel.fontSizeRange.lowerBound
        case .fontSizeUp: return model.fontSize < EditorModel.fontSizeRange.upperBound
        default: return true
        }
    }

    private func perform(_ item: ToolbarItem) {
        switch item {
        case .undo: model.undo()
        case .redo: model.redo()
        case .delete: model.deleteSelected()
        case .copy: copyToClipboard()
        case .save: save()
        case .colorWell: onOpenColorPicker?(self)
        case .fontSizeDown:
            model.fontSize = max(model.fontSize - EditorModel.fontSizeStep, EditorModel.fontSizeRange.lowerBound)
        case .fontSizeUp:
            model.fontSize = min(model.fontSize + EditorModel.fontSizeStep, EditorModel.fontSizeRange.upperBound)
        case .tool, .swatch, .widthSlider: break
        }
    }

    /// Where the colour well is on screen (to place the picker next to it).
    var colorWellScreenRect: CGRect? {
        guard let hwnd, let r = toolbar.frame(of: .colorWell) else { return nil }
        var origin = POINT(x: LONG(r.minX * dpiScale), y: LONG(r.maxY * dpiScale))
        ClientToScreen(hwnd, &origin)
        return CGRect(x: CGFloat(origin.x), y: CGFloat(origin.y), width: r.width * dpiScale, height: 0)
    }

    // MARK: Text prompt

    private func showTextPrompt() {
        guard model.pendingTextLocation != nil, let hwnd else { return }
        let editing = model.editingTextID != nil
        let result = TextPrompt.run(owner: hwnd, title: editing ? "Edit text" : "Add text",
                                    text: model.textInput, okTitle: editing ? "Save" : "Add")
        if let text = result {
            model.addText(text)
            model.textInput = ""
        } else {
            model.textInput = ""
            model.pendingTextLocation = nil
        }
    }

    // MARK: Copy / Save

    func renderFinalImage() -> PixelBuffer {
        painter.renderFinal(model.annotations)
    }

    /// Flattens screenshot + annotations (exactly what Save writes) onto the clipboard.
    /// Returns false (and beeps) on failure.
    @discardableResult
    func copyToClipboard() -> Bool {
        let image = renderFinalImage()
        guard ImageExport.copyToClipboard(image, scale: scale, owner: hwnd) else {
            MessageBeep(UINT(MB_ICONWARNING))
            return false
        }
        return true
    }

    func save() {
        let image = renderFinalImage()
        guard let path = ImageExport.askForSavePath(owner: hwnd, defaultName: ExportNaming.defaultFileName()) else { return }
        do {
            try ImageExport.writePNG(image, scale: scale, to: path)
        } catch {
            _ = Win32.messageBox(hwnd, "Couldn't save \(path).\n\n\(error.localizedDescription)", flags: MB_OK | MB_ICONERROR)
        }
    }

    // MARK: Tooltips

    private func createTooltip() {
        guard let hwnd else { return }
        let style = DWORD(WS_POPUP) | DWORD(TTS_ALWAYSTIP) | DWORD(TTS_NOPREFIX)
        tooltip = CreateWindowExW(DWORD(WS_EX_TOPMOST), "tooltips_class32".wide, nil, style,
                                  Int32(bitPattern: 0x8000_0000), Int32(bitPattern: 0x8000_0000),
                                  Int32(bitPattern: 0x8000_0000), Int32(bitPattern: 0x8000_0000),
                                  hwnd, nil, Win32.instance, nil)
        if let tooltip {
            SetWindowPos(tooltip, Win32.hwndTopmost, 0, 0, 0, 0, UINT(SWP_NOMOVE) | UINT(SWP_NOSIZE) | UINT(SWP_NOACTIVATE))
        }
    }

    private func updateTooltips() {
        guard let tooltip, let hwnd else { return }
        var info = TTTOOLINFOW()
        info.cbSize = UINT(MemoryLayout<TTTOOLINFOW>.size)
        info.hwnd = hwnd
        for id in 0..<tooltipCount {
            info.uId = UINT_PTR(id)
            withUnsafeMutablePointer(to: &info) { _ = SendMessageW(tooltip, UINT(TTM_DELTOOLW), 0, LPARAM(Int(bitPattern: $0))) }
        }
        tooltipCount = 0
        let s = dpiScale
        for (index, entry) in toolbar.frames.enumerated() {
            guard let text = entry.item.tooltip else { continue }
            var wide = text.wide
            info.uFlags = UINT(TTF_SUBCLASS)
            info.uId = UINT_PTR(index)
            info.rect = RECT(CGRect(x: entry.rect.minX * s, y: entry.rect.minY * s, width: entry.rect.width * s, height: entry.rect.height * s))
            wide.withUnsafeMutableBufferPointer { buffer in
                info.lpszText = buffer.baseAddress
                withUnsafeMutablePointer(to: &info) { _ = SendMessageW(tooltip, UINT(TTM_ADDTOOLW), 0, LPARAM(Int(bitPattern: $0))) }
            }
            tooltipCount = max(tooltipCount, index + 1)
        }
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
        if backBuffer?.width != w || backBuffer?.height != h {
            backBuffer = DIBSurface(width: w, height: h)
        }
        guard let surface = backBuffer, let bitmap = surface.makeBitmap(), let g = GpGraphics(bitmap: bitmap) else { return }

        g.clear(theme.canvasBackground)
        drawCanvas(g)
        drawToolbar(g)
        g.flush()
        BitBlt(hdc, 0, 0, Int32(w), Int32(h), surface.dc, 0, 0, SRCCOPY)
    }

    private func displayedImage() -> PixelBuffer {
        if compositeAnnotations != model.annotations {
            composite.copyPixels(from: painter.base)
            painter.draw(model.annotations, into: composite)
            compositeAnnotations = model.annotations
        }
        guard let draft = model.draft else { return composite }
        if draftBuffer == nil { draftBuffer = PixelBuffer(width: composite.width, height: composite.height) }
        let buffer = draftBuffer!
        buffer.copyPixels(from: composite)
        painter.draw([draft], into: buffer)
        return buffer
    }

    private func drawCanvas(_ g: GpGraphics) {
        let rect = canvasRect
        let area = canvasArea
        g.clip(to: area)
        // Soft shadow (the Mac's .shadow(radius: 4)).
        for i in stride(from: 4, through: 1, by: -1) {
            let d = CGFloat(i) * dpiScale
            g.fillRoundedRect(rect.insetBy(dx: -d, dy: -d).offsetBy(dx: 0, dy: dpiScale), radius: d, UInt32(10 + (4 - i) * 6) << 24)
        }
        if let bitmap = GpBitmap(wrapping: displayedImage()) {
            let oneToOne = abs(rect.width - model.pixelSize.width) < 0.5 && abs(rect.height - model.pixelSize.height) < 0.5
            if oneToOne {
                g.setInterpolation(Int32(CGP_InterpolationModeNearestNeighbor))
            } else if model.isPointerDown {
                g.setInterpolation(Int32(CGP_InterpolationModeHighQualityBilinear))
            } else {
                g.setInterpolation(Int32(CGP_InterpolationModeHighQualityBicubic))
            }
            g.setCompositingCopy(true)
            g.draw(bitmap, in: rect)
            g.setCompositingCopy(false)
        }
        drawSelection(g, clip: rect)
        g.resetClip()
        // Divider under the toolbar.
        g.fill(CGRect(x: 0, y: toolbarHeight, width: area.width, height: 1), theme.divider)
    }

    /// Dashed outline + resize handles, constant size on screen (Mac: 1.5 pt dashes, 8 pt handles).
    private func drawSelection(_ g: GpGraphics, clip: CGRect) {
        guard let id = model.selectedID else { return }
        var all = model.annotations
        if let draft = model.draft { all.append(draft) }
        guard let annotation = all.first(where: { $0.id == id }) else { return }
        let s = dpiScale
        g.clip(to: clip)
        defer { g.resetClip() }

        let inset = RenderMetrics.selectionOutlineInset * s
        let outline = screenRect(annotation.bounds(measure: model.measure)).insetBy(dx: -inset, dy: -inset)
        let width = RenderMetrics.selectionOutlineWidth * s
        let dash = RenderMetrics.selectionDash.map { $0 * s }
        g.stroke(outline, 0xFFFF_FFFF, width: width, dash: dash)
        g.stroke(outline, theme.accent, width: width, dash: dash, dashOffset: RenderMetrics.selectionDashPhase * s)

        let side = RenderMetrics.handleSide * s
        for (_, point) in annotation.handles(measure: model.measure) {
            let c = screenPoint(point)
            let r = CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)
            g.fill(r, 0xFFFF_FFFF)
            g.stroke(r, theme.accent, width: 1 * s)
        }
    }

    private func drawToolbar(_ g: GpGraphics) {
        let s = dpiScale
        g.fill(CGRect(x: 0, y: 0, width: clientSize.width, height: toolbarHeight), theme.toolbarBackground)
        g.scale(s, s)
        defer { g.resetTransform() }

        // Segmented tool picker.
        let seg = toolbar.segmentFrame
        g.fillRoundedRect(seg, radius: 5, theme.controlBackground)
        for tool in Tool.allCases {
            guard let r = toolbar.frame(of: .tool(tool)) else { continue }
            let selected = model.tool == tool
            if selected {
                g.fillRoundedRect(r.insetBy(dx: 1.5, dy: 1.5), radius: 4, theme.accent)
            } else if hovered == .tool(tool) {
                g.fillRoundedRect(r.insetBy(dx: 1.5, dy: 1.5), radius: 4, theme.hover)
            }
            Icon.tool(tool).draw(in: r, color: selected ? 0xFFFF_FFFF : theme.text,
                                 background: selected ? theme.accent : theme.controlBackground, g: g)
        }
        g.strokeRoundedRect(seg.insetBy(dx: 0.5, dy: 0.5), radius: 5, theme.controlBorder, width: 1)

        for x in toolbar.dividers {
            g.fill(CGRect(x: x, y: ToolbarLayout.height / 2 - 10, width: 1, height: 20), theme.divider)
        }

        // Colours.
        for (index, swatch) in RGBAColor.swatches.enumerated() {
            guard let r = toolbar.frame(of: .swatch(index)) else { continue }
            g.fillEllipse(r, swatch.argb32)
            g.strokeEllipse(r.insetBy(dx: 0.5, dy: 0.5), theme.swatchOutline, width: 1)
        }
        if let well = toolbar.frame(of: .colorWell) {
            g.fillRoundedRect(well, radius: 4, hovered == .colorWell ? blend(theme.controlBackground, theme.hover) : theme.controlBackground)
            g.strokeRoundedRect(well.insetBy(dx: 0.5, dy: 0.5), radius: 4, theme.controlBorder, width: 1)
            g.fillRoundedRect(well.insetBy(dx: 4, dy: 4), radius: 2, model.color.withAlpha(1).argb32)
            g.strokeRoundedRect(well.insetBy(dx: 4, dy: 4), radius: 2, theme.swatchOutline, width: 1)
        }

        // Stroke width slider, or text size stepper.
        if toolbar.showsFontSize {
            if let font = GpFont.ui(size: 12) {
                g.drawString("Size \(Int(model.fontSize))", font: font, centredIn: toolbar.widthLabelFrame, theme.text)
            }
            for item in [ToolbarItem.fontSizeDown, .fontSizeUp] {
                guard let r = toolbar.frame(of: item) else { continue }
                drawButtonBackground(item, r, g: g, bordered: true)
                Icon(item)?.draw(in: r, color: isEnabled(item) ? theme.text : theme.disabledText, background: theme.controlBackground, g: g)
            }
        } else {
            Icon.lineWeight.draw(in: toolbar.widthLabelFrame, color: theme.secondaryText, background: theme.toolbarBackground, g: g)
            if let r = toolbar.frame(of: .widthSlider) {
                let range = EditorModel.strokeWidthRange
                let x = ToolbarLayout.sliderThumbX(value: model.strokeWidth, in: r, range: range)
                let track = CGRect(x: r.minX + 8, y: r.midY - 2, width: r.width - 16, height: 4)
                g.fillRoundedRect(track, radius: 2, theme.controlBorder)
                g.fillRoundedRect(CGRect(x: track.minX, y: track.minY, width: x - track.minX, height: 4), radius: 2, theme.accent)
                let thumb = CGRect(x: x - 7, y: r.midY - 7, width: 14, height: 14)
                g.fillEllipse(thumb, theme.controlBackground)
                g.strokeEllipse(thumb.insetBy(dx: 0.5, dy: 0.5), theme.controlBorder, width: 1)
                g.fillEllipse(thumb.insetBy(dx: 4, dy: 4), theme.accent)
            }
        }

        // Undo / redo / delete.
        let iconButtons: [(ToolbarItem, Icon)] = [(.undo, .undo), (.redo, .redo), (.delete, .trash)]
        for (item, icon) in iconButtons {
            guard let r = toolbar.frame(of: item) else { continue }
            drawButtonBackground(item, r, g: g, bordered: false)
            icon.draw(in: r, color: isEnabled(item) ? theme.text : theme.disabledText, background: theme.toolbarBackground, g: g)
        }

        // Copy / Save: bordered buttons with a label.
        if let font = GpFont.ui(size: 12) {
            let labelled: [(ToolbarItem, Icon, String)] = [(.copy, .copy, "Copy"), (.save, .save, "Save")]
            for (item, icon, title) in labelled {
                guard let r = toolbar.frame(of: item) else { continue }
                drawButtonBackground(item, r, g: g, bordered: true)
                let textSize = g.measure(title, font: font)
                let total = 16 + 6 + textSize.width
                let x0 = (r.midX - total / 2).rounded()
                icon.draw(in: CGRect(x: x0, y: r.minY, width: 16, height: r.height), color: theme.text,
                          background: theme.controlBackground, g: g)
                g.drawString(title, font: font, at: CGPoint(x: x0 + 22, y: r.midY - textSize.height / 2), theme.text)
            }
        }
    }

    private func drawButtonBackground(_ item: ToolbarItem, _ r: CGRect, g: GpGraphics, bordered: Bool) {
        let enabled = isEnabled(item)
        if bordered {
            g.fillRoundedRect(r, radius: 4, theme.controlBackground)
        }
        if enabled, pressed == item {
            g.fillRoundedRect(r, radius: 4, theme.pressed)
        } else if enabled, hovered == item {
            g.fillRoundedRect(r, radius: 4, theme.hover)
        }
        if bordered {
            g.strokeRoundedRect(r.insetBy(dx: 0.5, dy: 0.5), radius: 4, theme.controlBorder, width: 1)
        }
    }

    /// `top` (straight alpha) over opaque `bottom`.
    private func blend(_ bottom: UInt32, _ top: UInt32) -> UInt32 {
        let a = Double(top >> 24) / 255
        func ch(_ shift: UInt32) -> UInt32 {
            let b = Double((bottom >> shift) & 0xFF), t = Double((top >> shift) & 0xFF)
            return UInt32((b * (1 - a) + t * a).rounded()) << shift
        }
        return 0xFF00_0000 | ch(16) | ch(8) | ch(0)
    }
}

private extension Icon {
    init?(_ item: ToolbarItem) {
        switch item {
        case .fontSizeDown: self = .minus
        case .fontSizeUp: self = .plus
        default: return nil
        }
    }
}
