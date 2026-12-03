import CGdiPlus
import Foundation
import ScreenshotCore
import WinSDK

/// `ScreenshotApp.exe --self-test <dir>`: runs the Windows-specific parts that unit
/// tests can't reach (GDI+ rendering, PNG/clipboard export, the editor, overlay and
/// colour-picker windows driven by synthetic messages) and writes report.txt plus
/// PNGs to <dir>. Used by CI on a clean PATH to prove the packaged exe and its
/// DLLs work. Exit code 0 = every required check passed.
enum SelfTest {
    private static var lines: [String] = []
    private static var failures = 0
    /// CI sessions without a usable clipboard downgrade the checks that need it.
    private static var clipboardWorks = false

    private static var reportURL: URL?

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "", required: Bool = true) {
        let status = ok ? "PASS" : (required ? "FAIL" : "WARN")
        if !ok && required { failures += 1 }
        append("\(status)  \(name)\(detail.isEmpty ? "" : " — \(detail)")")
    }

    private static func note(_ text: String) { append("INFO  \(text)") }

    /// Rewrites report.txt after every line, so a crash still leaves the last step on disk.
    private static func append(_ line: String) {
        lines.append(line)
        guard let reportURL else { return }
        try? (lines.joined(separator: "\n") + "\n").write(to: reportURL, atomically: false, encoding: .utf8)
    }

    static func run(outputDirectory: String) -> Int32 {
        let dir = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        reportURL = dir.appendingPathComponent("report.txt")
        note("exe: \(LoginItem.executablePath)")
        note("Windows \(windowsVersion), system DPI \(GetDpiForSystem()), primary \(GetSystemMetrics(SM_CXSCREEN))x\(GetSystemMetrics(SM_CYSCREEN))")
        let comctl = moduleVersionPath("comctl32.dll")
        check("Common Controls v6 (visual styles) via the embedded manifest", comctl.lowercased().contains("winsxs"), comctl, required: false)

        let image = syntheticImage(width: 480, height: 320)
        note("-- testRendering")
        testRendering(image, dir: dir)
        note("-- testConfig")
        testConfig(dir: dir)
        note("-- testShortcuts")
        testShortcuts()
        note("-- testClipboard")
        testClipboard(image)
        note("-- testCapture")
        testCapture()
        note("-- testWindows")
        testWindows(image, dir: dir)

        append(failures == 0 ? "RESULT: all required checks passed" : "RESULT: \(failures) required check(s) failed")
        return failures == 0 ? 0 : 1
    }

    // MARK: Rendering + PNG

    /// Grey gradient with a black/white checker band, so highlight and pixellate
    /// effects are measurable.
    static func syntheticImage(width: Int, height: Int) -> PixelBuffer {
        let buffer = PixelBuffer(width: width, height: height)
        for y in 0..<height {
            for x in 0..<width {
                var v = UInt32(200 + (x * 40) / width)
                if y >= 200 && y < 260 { v = ((x / 4 + y / 4) % 2 == 0) ? 0 : 255 }
                buffer[x, y] = 0xFF00_0000 | v << 16 | v << 8 | v
            }
        }
        return buffer
    }

    private static func makeModel(_ image: PixelBuffer, scale: CGFloat = 1) -> (EditorModel, UndoStack) {
        let undo = UndoStack()
        let model = EditorModel(pixelSize: CGSize(width: image.width, height: image.height), scale: scale, undo: undo,
                                measure: { TextMetrics.shared.measure($0, fontSize: $1) })
        return (model, undo)
    }

    private static func drag(_ model: EditorModel, _ a: CGPoint, _ b: CGPoint, clickCount: Int = 1) {
        model.dragBegan(at: a, viewScale: 1, clickCount: clickCount)
        model.dragChanged(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2))
        model.dragChanged(to: b)
        model.dragEnded(at: b)
    }

    private static func annotate(_ model: EditorModel) {
        model.color = RGBAColor.swatches[0] // red
        model.tool = .arrow
        drag(model, CGPoint(x: 20, y: 20), CGPoint(x: 140, y: 80))
        model.tool = .rectangle
        drag(model, CGPoint(x: 200, y: 20), CGPoint(x: 300, y: 90))
        model.selectedID = nil
        model.tool = .pen
        drag(model, CGPoint(x: 330, y: 40), CGPoint(x: 450, y: 60))
        model.selectedID = nil
        model.tool = .highlight
        model.color = RGBAColor.swatches[2] // yellow
        drag(model, CGPoint(x: 20, y: 120), CGPoint(x: 200, y: 160))
        model.selectedID = nil
        model.tool = .blur
        drag(model, CGPoint(x: 240, y: 200), CGPoint(x: 340, y: 260))
        model.selectedID = nil
        model.tool = .text
        model.color = RGBAColor.swatches[4] // blue
        model.dragBegan(at: CGPoint(x: 250, y: 140), viewScale: 1, clickCount: 1)
        model.dragEnded(at: CGPoint(x: 250, y: 140))
        model.addText("Hello, Windows")
    }

    private static func channel(_ p: UInt32, _ shift: UInt32) -> Int { Int((p >> shift) & 0xFF) }

    private static func testRendering(_ image: PixelBuffer, dir: URL) {
        let (model, undo) = makeModel(image)
        annotate(model)
        check("model: six annotations from simulated drags", model.annotations.count == 6, "got \(model.annotations.count)")
        check("undo stack has one step per annotation", undo.undoSteps.count == 6, "got \(undo.undoSteps.count)")

        let painter = AnnotationPainter(base: image, scale: 1)
        let out = painter.renderFinal(model.annotations)

        // Arrow shaft midpoint is red.
        let a = out[80, 50]
        check("arrow pixels are red", channel(a, 16) > 200 && channel(a, 8) < 120 && channel(a, 0) < 120, String(a, radix: 16))
        // Rectangle edge (top edge at y = 20) is red; inside stays untouched.
        let r = out[250, 20], inside = out[250, 55]
        check("rectangle stroke is red", channel(r, 16) > 200 && channel(r, 8) < 120, String(r, radix: 16))
        check("rectangle interior untouched", inside == image[250, 55], String(inside, radix: 16))
        // Highlight: multiply with yellow keeps red/green, lowers blue.
        let h = out[100, 140], base = image[100, 140]
        check("highlight multiplies (blue drops, red stays)",
              channel(h, 0) < channel(base, 0) - 40 && abs(channel(h, 16) - channel(base, 16)) < 6, "\(String(h, radix: 16)) over \(String(base, radix: 16))")
        // Pixellate: the checker inside becomes flat grey blocks.
        let b = out[290, 230]
        check("pixellate averages the checkerboard", channel(b, 16) > 60 && channel(b, 16) < 200, String(b, radix: 16))
        // Text: some clearly blue pixels near the text origin.
        var blue = 0
        for y in 120..<175 { for x in 250..<420 where channel(out[x, y], 0) > 180 && channel(out[x, y], 16) < 80 { blue += 1 } }
        check("text is drawn in blue", blue > 50, "\(blue) blue pixels")
        let textSize = TextMetrics.shared.measure("Hello, Windows", fontSize: 20)
        check("text measurement is plausible", textSize.width > 80 && textSize.width < 220 && textSize.height > 18 && textSize.height < 40,
              "\(textSize.width) x \(textSize.height)")

        // PNG to disk and back.
        let pngURL = dir.appendingPathComponent("annotated.png")
        do {
            try ImageExport.writePNG(out, scale: 1.5, to: pngURL.windowsPath)
            let data = try Data(contentsOf: pngURL)
            check("PNG signature", data.starts(with: [0x89, 0x50, 0x4E, 0x47]), "\(data.count) bytes")
            if let decoded = GpBitmap(contentsOfFile: pngURL.windowsPath) {
                check("PNG decodes at the same size", decoded.width == out.width && decoded.height == out.height,
                      "\(decoded.width)x\(decoded.height)")
                let d = decoded.pixel(x: 80, y: 50)
                check("PNG pixel matches the render", (d & 0xFF_FFFF) == (a & 0xFF_FFFF), "\(String(d, radix: 16)) vs \(String(a, radix: 16))")
                var dpi: REAL = 0
                GdipGetImageHorizontalResolution(decoded.handle, &dpi)
                check("PNG records 144 DPI for a 150% capture", abs(dpi - 144) < 1, "\(dpi)")
            } else {
                check("PNG decodes", false)
            }
        } catch {
            check("PNG written", false, error.localizedDescription)
        }

        let dib = ImageExport.dibData(out)
        check("CF_DIB size", dib.count == 40 + out.count * 4, "\(dib.count)")
        // Bottom-up: the first row in the DIB is the image's last row.
        let firstDIBPixel = dib.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 40, as: UInt32.self) }
        check("CF_DIB rows are bottom-up", firstDIBPixel == (out[0, out.height - 1] | 0xFF00_0000))

        // Undo everything returns to the original pixels.
        while model.canUndo { model.undo() }
        let restored = painter.renderFinal(model.annotations)
        check("undo all restores the screenshot", model.annotations.isEmpty && memcmp(restored.pixels, image.pixels, image.count * 4) == 0,
              "\(model.annotations.count) annotation(s) left")
    }

    // MARK: Config + shortcuts

    private static func testConfig(dir: URL) {
        let store = ConfigStore(directoryURL: dir.appendingPathComponent("config-test", isDirectory: true))
        try? FileManager.default.removeItem(at: store.directoryURL)
        do {
            let config = try store.load()
            check("config.json created with Windows defaults", config.hotkey == "shift+ctrl+2" && config.closeAndCopy == "esc" && store.fileExists,
                  config.hotkey)
            try store.save(Config(hotkey: "ctrl+alt+s", closeAndCopy: "ctrl+enter"))
            let reloaded = try store.load()
            check("config.json round-trips", reloaded.hotkey == "ctrl+alt+s")
        } catch {
            check("config.json", false, error.localizedDescription)
        }
        note("real config path: \(ConfigStore.windows.fileURL.windowsPath)")
    }

    private static func testShortcuts() {
        let hotkey = Shortcut.defaultHotkey(for: .windows)
        check("default hotkey reads Ctrl+Shift+2", hotkey.display == "Ctrl+Shift+2", hotkey.display)
        let vk = HotKeyManager.virtualKey(for: hotkey)
        check("'2' maps to VK 0x32 on this layout", vk == 0x32, vk.map { String($0, radix: 16) } ?? "nil", required: false)
        if let z = try? Shortcut.parse("ctrl+z") {
            note("ctrl+z -> VK \(HotKeyManager.virtualKey(for: z).map { String($0, radix: 16) } ?? "nil") on this layout")
        }
        // RegisterHotKey round trip on a throwaway window.
        let window = HiddenWindow()
        if window.create(WindowClass(name: "ScreenshotApp.SelfTest"), title: "self-test", style: DWORD(WS_OVERLAPPED), frame: .zero),
           let hwnd = window.hwnd {
            let manager = HotKeyManager { hwnd }
            let status = manager.register(Shortcut.defaultHotkey(for: .windows))
            check("RegisterHotKey(Ctrl+Shift+2)", status == 0, status == 0 ? "" : HotKeyManager.describe(status), required: false)
            manager.unregister()
            window.destroy()
        }
    }

    // MARK: Clipboard

    private static func testClipboard(_ image: PixelBuffer) {
        let window = HiddenWindow()
        guard window.create(WindowClass(name: "ScreenshotApp.SelfTest"), title: "clipboard", style: DWORD(WS_OVERLAPPED), frame: .zero) else { return }
        defer { window.destroy() }
        let copied = ImageExport.copyToClipboard(image, scale: 1, owner: window.hwnd)
        check("clipboard: copy", copied, required: false)
        clipboardWorks = copied
        guard copied else { return }
        let png = RegisterClipboardFormatW("PNG".wide)
        check("clipboard offers CF_DIB", IsClipboardFormatAvailable(UINT(CF_DIB)), required: false)
        check("clipboard offers CF_BITMAP (synthesised)", IsClipboardFormatAvailable(UINT(CF_BITMAP)), required: false)
        check("clipboard offers PNG", IsClipboardFormatAvailable(png), required: false)
    }

    // MARK: Screen capture

    private static func testCapture() {
        let rect = CGRect(x: 0, y: 0, width: 64, height: 48)
        let shot = ScreenCapture.capture(rect, excluding: [])
        check("BitBlt screen capture", shot != nil && shot?.width == 64, required: false)
    }

    // MARK: Windows

    private static func pump(milliseconds: Int) {
        let end = GetTickCount64() + UInt64(milliseconds)
        var msg = MSG()
        while GetTickCount64() < end {
            while PeekMessageW(&msg, nil, 0, 0, UINT(PM_REMOVE)) {
                TranslateMessage(&msg)
                DispatchMessageW(&msg)
            }
            Sleep(10)
        }
    }

    private static func lParam(_ x: Int, _ y: Int) -> LPARAM {
        LPARAM(Int(UInt16(truncatingIfNeeded: x)) | Int(UInt16(truncatingIfNeeded: y)) << 16)
    }

    private static func click(_ hwnd: HWND, _ from: (Int, Int), _ to: (Int, Int)) {
        SendMessageW(hwnd, UINT(WM_LBUTTONDOWN), WPARAM(MK_LBUTTON), lParam(from.0, from.1))
        SendMessageW(hwnd, UINT(WM_MOUSEMOVE), WPARAM(MK_LBUTTON), lParam((from.0 + to.0) / 2, (from.1 + to.1) / 2))
        SendMessageW(hwnd, UINT(WM_MOUSEMOVE), WPARAM(MK_LBUTTON), lParam(to.0, to.1))
        SendMessageW(hwnd, UINT(WM_LBUTTONUP), 0, lParam(to.0, to.1))
    }

    private static func testWindows(_ image: PixelBuffer, dir: URL) {
        let controller = AppController()

        // Region selection: drag on the primary monitor's overlay.
        let session = SelectionSession(hotKeyWindow: nil)
        var request: CaptureRequest?
        var finished = false
        session.begin { request = $0; finished = true }
        pump(milliseconds: 300)
        let overlays = session.windows
        check("selection overlay per monitor", !overlays.isEmpty, "\(overlays.count) overlay(s)")
        let primary = MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY))
        if let overlay = overlays.first(where: { MonitorFromWindow($0, DWORD(MONITOR_DEFAULTTONULL)) == primary }) ?? overlays.first {
            var origin = RECT()
            GetWindowRect(overlay, &origin)
            click(overlay, (40, 30), (240, 130))
            pump(milliseconds: 100)
            check("drag on the overlay finishes the selection", finished)
            if let request {
                let expected = CGRect(x: CGFloat(origin.left + 40), y: CGFloat(origin.top + 30), width: 200, height: 100)
                check("selection rect in physical pixels", request.rect == expected, "\(request.rect) vs \(expected), scale \(request.scale)")
            }
        }
        if !finished { session.cancel() }

        // Esc cancels a new selection.
        let second = SelectionSession(hotKeyWindow: nil)
        var cancelled = false
        second.begin { cancelled = $0 == nil }
        pump(milliseconds: 100)
        if let overlay = second.windows.first {
            SendMessageW(overlay, UINT(WM_KEYDOWN), WPARAM(VK_ESCAPE), 0)
        }
        check("Esc cancels the selection", cancelled)
        if !cancelled { second.cancel() }

        // Editor window driven with synthetic mouse / key messages.
        let editor = controller.openEditor(image: image, scale: 1, monitor: primary)
        pump(milliseconds: 300)
        guard let hwnd = editor.hwnd else { check("editor window opens", false); return }
        check("editor window opens", IsWindowVisible(hwnd))
        var client = RECT()
        GetClientRect(hwnd, &client)
        note("editor client \(client.right)x\(client.bottom) at DPI \(GetDpiForWindow(hwnd))")

        // Canvas is centred below the toolbar; at 100 % and this window size it's 1:1.
        let s = CGFloat(GetDpiForWindow(hwnd)) / 96
        let toolbar = Int((ToolbarLayout.height * s).rounded()) + 1
        let areaH = Int(client.bottom) - toolbar
        let cw = image.width, ch = image.height
        let fitDIP = EditorLayout.fitScale(container: CGSize(width: CGFloat(client.right) / s, height: CGFloat(areaH) / s),
                                           pixelSize: CGSize(width: cw, height: ch), scale: 1)
        let f = fitDIP * s
        let x0 = Int((CGFloat(client.right) / 2 - (CGFloat(cw) * f).rounded() / 2).rounded())
        let y0 = Int((CGFloat(toolbar) + CGFloat(areaH) / 2 - (CGFloat(ch) * f).rounded() / 2).rounded())
        func canvas(_ x: Int, _ y: Int) -> (Int, Int) { (x0 + Int(CGFloat(x) * f), y0 + Int(CGFloat(y) * f)) }

        SendMessageW(hwnd, UINT(WM_CHAR), WPARAM(UInt8(ascii: "r")), 0)
        check("typing R picks the rectangle tool", editor.model.tool == .rectangle)
        click(hwnd, canvas(60, 60), canvas(200, 140))
        check("dragging on the canvas adds a rectangle", editor.model.annotations.count == 1)
        editor.model.selectedID = nil
        SendMessageW(hwnd, UINT(WM_CHAR), WPARAM(UInt8(ascii: "a")), 0)
        click(hwnd, canvas(250, 60), canvas(400, 180))
        check("arrow tool via A + drag", editor.model.annotations.count == 2 && editor.model.tool == .arrow)
        SendMessageW(hwnd, UINT(WM_CHAR), WPARAM(UInt8(ascii: "v")), 0)
        click(hwnd, canvas(60, 100), canvas(60, 100))
        check("select tool: click selects the rectangle", editor.model.selectedID == editor.model.annotations.first?.id)
        pump(milliseconds: 100)
        capture(hwnd, to: dir.appendingPathComponent("editor.png"))

        SendMessageW(hwnd, UINT(WM_KEYDOWN), WPARAM(VK_DELETE), 0)
        check("Delete removes the selection", editor.model.annotations.count == 1)

        // Toolbar: width slider and a swatch, in DIPs from the shared layout.
        let layout = ToolbarLayout(width: CGFloat(client.right) / s, showsFontSize: false)
        if let swatch = layout.frame(of: .swatch(4)) {
            let p = (Int(swatch.midX * s), Int(swatch.midY * s))
            click(hwnd, p, p)
            check("clicking the blue swatch sets the colour", editor.model.color == RGBAColor.swatches[4])
        }
        if let slider = layout.frame(of: .widthSlider) {
            let p = (Int((slider.maxX - 2) * s), Int(slider.midY * s))
            click(hwnd, p, p)
            check("width slider at the right end", editor.model.strokeWidth > 19, "\(editor.model.strokeWidth)")
        }

        // Colour picker: opens next to the well, edits the colour live, Esc closes only it.
        if let well = layout.frame(of: .colorWell) {
            let p = (Int(well.midX * s), Int(well.midY * s))
            click(hwnd, p, p)
            pump(milliseconds: 200)
            let picker = FindWindowW("ScreenshotApp.ColorPicker".wide, nil)
            check("colour well opens the picker", picker != nil)
            if let picker {
                let ps = CGFloat(GetDpiForWindow(picker)) / 96
                let before = editor.model.color
                let q = (Int(20 * ps), Int(150 * ps))
                click(picker, q, q)
                check("picker changes the editor colour", editor.model.color != before, editor.model.color.hexString)
                pump(milliseconds: 100)
                capture(picker, to: dir.appendingPathComponent("color-picker.png"))
                SendMessageW(picker, UINT(WM_KEYDOWN), WPARAM(VK_ESCAPE), 0)
                pump(milliseconds: 50)
                check("Esc closes only the picker", !IsWindow(picker) && IsWindow(hwnd))
            }
        }

        // Text tool shows the font-size stepper.
        SendMessageW(hwnd, UINT(WM_CHAR), WPARAM(UInt8(ascii: "t")), 0)
        pump(milliseconds: 100)
        capture(hwnd, to: dir.appendingPathComponent("editor-text-tool.png"))
        let textLayout = ToolbarLayout(width: CGFloat(client.right) / s, showsFontSize: true)
        if let plus = textLayout.frame(of: .fontSizeUp) {
            let before = editor.model.fontSize
            let p = (Int(plus.midX * s), Int(plus.midY * s))
            click(hwnd, p, p)
            check("text size + button", editor.model.fontSize == before + EditorModel.fontSizeStep, "\(editor.model.fontSize)")
        }

        // Whole desktop, to see the editor in context (needs an interactive session).
        if let desktop = ScreenCapture.capture(CGRect(x: 0, y: 0, width: Int(GetSystemMetrics(SM_CXSCREEN)), height: Int(GetSystemMetrics(SM_CYSCREEN))),
                                               excluding: []) {
            try? ImageExport.writePNG(desktop, scale: 1, to: dir.appendingPathComponent("desktop.png").windowsPath)
        }

        // Close-and-copy (default Esc) closes the editor.
        SendMessageW(hwnd, UINT(WM_KEYDOWN), WPARAM(VK_ESCAPE), 0)
        pump(milliseconds: 100)
        check("Esc (close & copy) closes the editor", !IsWindow(hwnd), required: clipboardWorks)
        withExtendedLifetime(controller) {}
    }

    /// Renders a window (PrintWindow) into a PNG for the CI artifacts.
    private static func capture(_ hwnd: HWND, to url: URL) {
        var r = RECT()
        GetWindowRect(hwnd, &r)
        let w = Int(r.right - r.left), h = Int(r.bottom - r.top)
        guard let surface = DIBSurface(width: w, height: h) else { return }
        PrintWindow(hwnd, surface.dc, UINT(PW_RENDERFULLCONTENT))
        let buffer = PixelBuffer(width: w, height: h)
        withExtendedLifetime(surface) { buffer.pixels.update(from: surface.bits, count: w * h) }
        buffer.makeOpaque()
        try? ImageExport.writePNG(buffer, scale: 1, to: url.windowsPath)
    }

    // MARK: Environment

    private static var windowsVersion: String {
        let build = ProcessInfo.processInfo.operatingSystemVersion
        return "\(build.majorVersion).\(build.minorVersion).\(build.patchVersion)"
    }

    private static func moduleVersionPath(_ name: String) -> String {
        guard let module = GetModuleHandleW(name.wide) else { return "not loaded" }
        var buffer = [WCHAR](repeating: 0, count: 1024)
        let n = GetModuleFileNameW(module, &buffer, DWORD(buffer.count))
        return String(decoding: buffer[0..<Int(n)], as: UTF16.self)
    }
}

/// Bare window for tests (clipboard owner, hotkey target).
private final class HiddenWindow: Win32Window {}
