import Foundation
import WinSDK

// Small helpers over WinSDK. Most Win32 macros import as Int32 (a few as UInt32),
// so call sites convert each constant explicitly, e.g. DWORD(WS_CAPTION).

extension String {
    /// NUL-terminated UTF-16, for Win32 `LPCWSTR` parameters.
    var wide: [WCHAR] { Array(utf16) + [0] }

    init(wide buffer: UnsafePointer<WCHAR>) {
        self = String(decodingCString: buffer, as: UTF16.self)
    }
}

/// Copies `string` (truncated, NUL-terminated) into a fixed-size WCHAR array that
/// Swift imports as a tuple, such as NOTIFYICONDATAW.szTip.
func copyWide<T>(_ string: String, into tuple: inout T) {
    withUnsafeMutableBytes(of: &tuple) { raw in
        let buffer = raw.bindMemory(to: WCHAR.self)
        let units = Array(string.utf16.prefix(buffer.count - 1))
        for (i, u) in units.enumerated() { buffer[i] = u }
        buffer[units.count] = 0
    }
}

func loword<T: BinaryInteger>(_ value: T) -> UInt16 { UInt16(truncatingIfNeeded: value) }
func hiword<T: BinaryInteger>(_ value: T) -> UInt16 { UInt16(truncatingIfNeeded: UInt64(truncatingIfNeeded: value) >> 16) }

/// Signed client coordinates packed in a mouse message's LPARAM (GET_X/Y_LPARAM).
func point(fromLParam lParam: LPARAM) -> CGPoint {
    CGPoint(x: CGFloat(Int16(truncatingIfNeeded: lParam)), y: CGFloat(Int16(truncatingIfNeeded: lParam >> 16)))
}

/// MAKEINTRESOURCEW.
func makeIntResource(_ id: Int) -> UnsafePointer<WCHAR>? {
    UnsafePointer<WCHAR>(bitPattern: UInt(id))
}

enum Win32 {
    static let hwndTopmost = HWND(bitPattern: -1)
    static let hwndNoTopmost = HWND(bitPattern: -2)
    static let hkeyCurrentUser = HKEY(bitPattern: UInt(0x8000_0001))
    static let dpiAwarenessPerMonitorV2 = DPI_AWARENESS_CONTEXT(bitPattern: -4)
    static let errorHotkeyAlreadyRegistered: DWORD = 1409

    // Standard cursor ids (IDC_*).
    static let idcArrow = 32512, idcIBeam = 32513, idcCross = 32515
    static let idcSizeNWSE = 32642, idcSizeNESW = 32643, idcSizeAll = 32646, idcHand = 32649

    static var instance: HINSTANCE? { GetModuleHandleW(nil) }

    static func cursor(_ id: Int) -> HCURSOR? { LoadCursorW(nil, makeIntResource(id)) }

    static var lastError: DWORD { GetLastError() }

    /// Human-readable text for a Win32 error code.
    static func describe(_ code: DWORD) -> String {
        var buffer = [WCHAR](repeating: 0, count: 512)
        let flags = DWORD(FORMAT_MESSAGE_FROM_SYSTEM) | DWORD(FORMAT_MESSAGE_IGNORE_INSERTS)
        let n = FormatMessageW(flags, nil, code, 0, &buffer, DWORD(buffer.count), nil)
        let text = n > 0 ? String(decoding: buffer[0..<Int(n)], as: UTF16.self) : ""
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isKeyDown(_ vk: Int32) -> Bool { GetKeyState(vk) < 0 }

    static func messageBox(_ owner: HWND?, _ text: String, title: String = "Screenshot App", flags: Int32 = MB_OK | MB_ICONWARNING) -> Int32 {
        MessageBoxW(owner, text.wide, title.wide, UINT(flags) | UINT(MB_SETFOREGROUND))
    }

    /// Logs to the debugger (DebugView / Visual Studio output).
    static func log(_ message: String) {
        OutputDebugStringW(("ScreenshotApp: " + message + "\n").wide)
    }

    /// Reads a REG_DWORD under HKEY_CURRENT_USER.
    static func readUserDWORD(_ subKey: String, _ value: String) -> DWORD? {
        var data: DWORD = 0
        var size = DWORD(MemoryLayout<DWORD>.size)
        let status = RegGetValueW(hkeyCurrentUser, subKey.wide, value.wide, DWORD(RRF_RT_REG_DWORD), nil, &data, &size)
        return status == ERROR_SUCCESS ? data : nil
    }

    /// Windows "apps use light theme" setting (dark mode when false).
    static var appsUseLightTheme: Bool {
        readUserDWORD("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", "AppsUseLightTheme") != 0
    }

    /// Taskbar/system light theme (tray icon colour).
    static var systemUsesLightTheme: Bool {
        readUserDWORD("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", "SystemUsesLightTheme") == 1
    }

    /// The user's accent colour as straight 0xAARRGGBB (Windows default blue if unset).
    static var accentColor: UInt32 {
        // DWM stores it as 0xAABBGGRR.
        if let abgr = readUserDWORD("Software\\Microsoft\\Windows\\DWM", "AccentColor") {
            let r = abgr & 0xFF, g = (abgr >> 8) & 0xFF, b = (abgr >> 16) & 0xFF
            return 0xFF00_0000 | r << 16 | g << 8 | b
        }
        return 0xFF00_78D4
    }

    static func monitorInfo(_ monitor: HMONITOR?) -> MONITORINFO {
        var info = MONITORINFO()
        info.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
        GetMonitorInfoW(monitor, &info)
        return info
    }

    /// Effective DPI of a monitor (96 = 100%).
    static func dpi(of monitor: HMONITOR?) -> UINT {
        var x: UINT = 96, y: UINT = 96
        if GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &x, &y) != S_OK { return 96 }
        return x
    }

    static func allMonitors() -> [HMONITOR] {
        final class Box { var monitors: [HMONITOR] = [] }
        let box = Box()
        let context = LPARAM(Int(bitPattern: Unmanaged.passUnretained(box).toOpaque()))
        EnumDisplayMonitors(nil, nil, { monitor, _, _, data in
            let box = Unmanaged<Box>.fromOpaque(UnsafeRawPointer(bitPattern: Int(data))!).takeUnretainedValue()
            if let monitor { box.monitors.append(monitor) }
            return true
        }, context)
        return withExtendedLifetime(box) { box.monitors }
    }
}

extension RECT {
    init(_ r: CGRect) {
        self.init(left: LONG(r.minX.rounded()), top: LONG(r.minY.rounded()), right: LONG(r.maxX.rounded()), bottom: LONG(r.maxY.rounded()))
    }

    var cgRect: CGRect {
        CGRect(x: CGFloat(left), y: CGFloat(top), width: CGFloat(right - left), height: CGFloat(bottom - top))
    }
}

// MARK: - Window base class

/// Options for a window class, registered on first use.
struct WindowClass {
    var name: String
    var style: UINT = UINT(CS_HREDRAW) | UINT(CS_VREDRAW)
    var cursor: Int = Win32.idcArrow
    var background: HBRUSH? = nil
}

/// Base class for every window: routes messages from a single C window procedure
/// to `handle(_:_:_:)` on the Swift object stored in GWLP_USERDATA.
///
/// Whoever creates a window keeps a strong reference to the object until
/// `onDestroy` runs; the window procedure itself only borrows it.
class Win32Window {
    private(set) var hwnd: HWND?
    /// Called once, after the window has been destroyed (WM_NCDESTROY).
    var onDestroy: (() -> Void)?

    private static var registered: Set<String> = []

    @discardableResult
    func create(_ cls: WindowClass, title: String, style: DWORD, exStyle: DWORD = 0,
                frame: CGRect, owner: HWND? = nil) -> Bool {
        Self.register(cls)
        let me = Unmanaged.passUnretained(self).toOpaque()
        let h = CreateWindowExW(exStyle, cls.name.wide, title.wide, style,
                                Int32(frame.minX), Int32(frame.minY), Int32(frame.width), Int32(frame.height),
                                owner, nil, Win32.instance, me)
        if h == nil { Win32.log("CreateWindowExW(\(cls.name)) failed: \(Win32.describe(Win32.lastError))") }
        return h != nil
    }

    private static func register(_ cls: WindowClass) {
        guard !registered.contains(cls.name) else { return }
        registered.insert(cls.name)
        var wc = WNDCLASSEXW()
        wc.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        wc.style = cls.style
        wc.lpfnWndProc = windowProcedure
        wc.hInstance = Win32.instance
        wc.hCursor = Win32.cursor(cls.cursor)
        wc.hbrBackground = cls.background
        wc.hIcon = AppIcon.large
        wc.hIconSm = AppIcon.small
        let name = cls.name.wide
        name.withUnsafeBufferPointer { buffer in
            wc.lpszClassName = buffer.baseAddress
            if RegisterClassExW(&wc) == 0 {
                Win32.log("RegisterClassExW(\(cls.name)) failed: \(Win32.describe(Win32.lastError))")
            }
        }
    }

    /// Return nil to get the default behaviour (DefWindowProcW).
    func handle(_ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? { nil }

    func destroy() {
        if let hwnd { DestroyWindow(hwnd) }
    }

    var isAlive: Bool { hwnd != nil }

    /// Effective DPI of the window (96 = 100%).
    var dpi: UINT { hwnd.map { GetDpiForWindow($0) } ?? 96 }
    /// Physical pixels per DIP.
    var dpiScale: CGFloat { CGFloat(max(dpi, 96)) / 96 }

    var clientSize: CGSize {
        var r = RECT()
        GetClientRect(hwnd, &r)
        return CGSize(width: CGFloat(r.right - r.left), height: CGFloat(r.bottom - r.top))
    }

    func invalidate() {
        if let hwnd { InvalidateRect(hwnd, nil, false) }
    }

    fileprivate func attach(_ hwnd: HWND) { self.hwnd = hwnd }

    fileprivate func detach() {
        hwnd = nil
        let callback = onDestroy
        onDestroy = nil
        callback?()
    }
}

private func windowProcedure(_ hwnd: HWND?, _ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT {
    if message == UINT(WM_NCCREATE),
       let cs = UnsafePointer<CREATESTRUCTW>(bitPattern: Int(lParam)),
       let param = cs.pointee.lpCreateParams, let hwnd {
        let window = Unmanaged<Win32Window>.fromOpaque(param).takeUnretainedValue()
        window.attach(hwnd)
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, LONG_PTR(Int(bitPattern: param)))
    }
    let stored = GetWindowLongPtrW(hwnd, GWLP_USERDATA)
    guard stored != 0, let raw = UnsafeRawPointer(bitPattern: Int(stored)) else {
        return DefWindowProcW(hwnd, message, wParam, lParam)
    }
    let window = Unmanaged<Win32Window>.fromOpaque(raw).takeUnretainedValue()
    return withExtendedLifetime(window) {
        let result = window.handle(message, wParam, lParam) ?? DefWindowProcW(hwnd, message, wParam, lParam)
        if message == UINT(WM_NCDESTROY) {
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0)
            window.detach()
        }
        return result
    }
}

// MARK: - Offscreen surface

/// A top-down 32-bit DIB section with its own memory DC: the back buffer windows
/// paint into (then BitBlt), and the surface for per-pixel-alpha layered windows.
final class DIBSurface {
    let width: Int
    let height: Int
    let dc: HDC
    let bits: UnsafeMutablePointer<UInt32>
    private let bitmap: HBITMAP
    private let previous: HGDIOBJ?

    init?(width: Int, height: Int) {
        guard width > 0, height > 0 else { return nil }
        var info = BITMAPINFO()
        info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        info.bmiHeader.biWidth = LONG(width)
        info.bmiHeader.biHeight = -LONG(height) // top-down
        info.bmiHeader.biPlanes = 1
        info.bmiHeader.biBitCount = 32
        info.bmiHeader.biCompression = DWORD(BI_RGB)
        var raw: UnsafeMutableRawPointer?
        guard let dc = CreateCompatibleDC(nil) else { return nil }
        guard let bitmap = CreateDIBSection(dc, &info, UINT(DIB_RGB_COLORS), &raw, nil, 0), let raw else {
            DeleteDC(dc)
            return nil
        }
        self.width = width
        self.height = height
        self.dc = dc
        self.bitmap = bitmap
        bits = raw.bindMemory(to: UInt32.self, capacity: width * height)
        previous = SelectObject(dc, UnsafeMutableRawPointer(bitmap))
    }

    deinit {
        SelectObject(dc, previous)
        DeleteObject(UnsafeMutableRawPointer(bitmap))
        DeleteDC(dc)
    }

    var size: CGSize { CGSize(width: width, height: height) }

    /// GDI+ view of the pixels as premultiplied ARGB (alpha is respected).
    func makeBitmap() -> GpBitmap? {
        GpBitmap(bits: bits, width: width, height: height, owner: self)
    }

    func fill(_ value: UInt32) {
        bits.update(repeating: value, count: width * height)
    }
}

/// Window icon (taskbar / Alt+Tab / dialogs), drawn at runtime: the exe has no
/// resource section.
enum AppIcon {
    static var large: HICON? = nil
    static var small: HICON? = nil
}
