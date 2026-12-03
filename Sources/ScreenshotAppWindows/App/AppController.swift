import Foundation
import ScreenshotCore
import WinSDK

/// Owns the tray icon, the global hotkey, the in-progress region selection and
/// every open editor. Windows counterpart of the Mac's AppDelegate.
final class AppController {
    private let tray = TrayWindow()
    private lazy var hotKey = HotKeyManager { [weak self] in self?.tray.hwnd }
    /// Editor-local close-and-copy shortcut from config.json (never a global hotkey).
    private var closeAndCopyShortcut = Shortcut.defaultCloseAndCopy(for: .windows)
    private var selection: SelectionSession?
    private var editors: [EditorWindow] = []
    private var colorPicker: ColorPickerWindow?
    private let store = ConfigStore.windows

    func start() -> Bool {
        tray.controller = self
        guard tray.start() else { return false }
        applyConfig()
        return true
    }

    // MARK: Config + hotkey

    /// Reads config.json and (re-)registers the hotkey. Any problem is logged, the
    /// default Ctrl+Shift+2 is used instead, and a message explains what happened.
    func applyConfig() {
        var problems: [String] = []
        let defaultHotkey = Shortcut.defaultHotkey(for: .windows)
        let defaultCloseAndCopy = Shortcut.defaultCloseAndCopy(for: .windows)
        var wanted = defaultHotkey
        var closeAndCopyString = Config.defaults(for: .windows).closeAndCopy
        let path = store.fileURL.windowsPath

        do {
            let config = try store.load()
            closeAndCopyString = config.closeAndCopy
            do {
                wanted = try Shortcut.parse(config.hotkey, platform: .windows)
            } catch {
                problems.append(error.localizedDescription)
            }
        } catch {
            problems.append("Couldn't read \(path): \(error.localizedDescription)")
        }

        var status = hotKey.register(wanted)
        if status != 0 && wanted != defaultHotkey {
            problems.append("\(wanted.display) couldn't be registered (\(HotKeyManager.describe(status))).")
            wanted = defaultHotkey
            status = hotKey.register(wanted)
        }
        if status != 0 {
            problems.append("The default shortcut \(defaultHotkey.display) couldn't be registered either (\(HotKeyManager.describe(status))). Use the tray icon to capture.")
        }

        // Local close-and-copy shortcut: bare keys allowed because it is only matched
        // against key presses in our own editor windows.
        var local = defaultCloseAndCopy
        do {
            local = try Shortcut.parse(closeAndCopyString, allowBare: true, platform: .windows)
        } catch {
            problems.append("closeAndCopy: \(error.localizedDescription) Using \(defaultCloseAndCopy.display) instead.")
        }
        if let current = hotKey.current, current == local {
            problems.append("closeAndCopy is the same as the capture hotkey (\(local.display)). The global hotkey wins, so close-and-copy won't fire.")
        }
        closeAndCopyShortcut = local
        editors.forEach { $0.closeAndCopyShortcut = local }

        guard !problems.isEmpty else { return }
        problems.forEach { Win32.log("config: \($0)") }

        let text = "There's a problem with config.json.\n\n" + problems.joined(separator: "\n\n")
            + "\n\nActive now: capture \(hotKey.current?.display ?? "none"), close & copy \(closeAndCopyShortcut.display) (in the editor)."
            + "\n\nEdit \(path), then choose Reload Config from the tray icon."
            + "\n\nOpen config.json now?"
        if Win32.messageBox(nil, text, flags: MB_YESNO | MB_ICONWARNING) == IDYES {
            openConfig()
        }
    }

    func openConfig() {
        // Make sure the file exists so there's something to open.
        if !store.fileExists {
            do { try store.save(Config.defaults(for: .windows)) } catch { present(error); return }
        }
        let path = store.fileURL.windowsPath
        // Opens with the default app for .json; if nothing claims .json, show it in Explorer.
        let result = Int(bitPattern: ShellExecuteW(nil, "open".wide, path.wide, nil, nil, SW_SHOWNORMAL))
        if result <= 32 {
            ShellExecuteW(nil, "open".wide, "explorer.exe".wide, "/select,\"\(path)\"".wide, nil, SW_SHOWNORMAL)
        }
    }

    // MARK: Tray menu

    var shortcutTitle: String { "Shortcut: \(hotKey.current?.display ?? "none")" }
    var closeAndCopyTitle: String { "Close & Copy (in editor): \(closeAndCopyShortcut.display)" }

    func toggleLaunchAtLogin() {
        do {
            try LoginItem.setEnabled(!LoginItem.isEnabled)
        } catch {
            present(error)
        }
    }

    func quit() {
        selection?.cancel()
        colorPicker?.destroy()
        editors.forEach { $0.destroy() }
        hotKey.unregister()
        tray.stop()
        PostQuitMessage(0)
    }

    // MARK: Capture flow

    func hotKeyPressed(_ id: Int32) {
        if id == HotKeyManager.cancelSelectionID {
            selection?.cancel()
        } else if id == HotKeyManager.captureID {
            startCapture()
        }
    }

    func startCapture() {
        guard selection == nil else { return } // already selecting
        // No permission prompt on Windows: any desktop app may read the screen.
        let session = SelectionSession(hotKeyWindow: tray.hwnd)
        selection = session
        session.begin { [weak self] request in
            guard let self else { return }
            self.selection = nil
            guard let request else { return } // cancelled
            let own = self.editors.compactMap(\.hwnd) + [self.colorPicker?.hwnd].compactMap { $0 }
            guard let image = ScreenCapture.capture(request.rect, excluding: own) else {
                _ = Win32.messageBox(nil, "The screen couldn't be captured.", flags: MB_OK | MB_ICONERROR)
                return
            }
            self.openEditor(image: image, scale: request.scale, monitor: request.monitor)
        }
    }

    @discardableResult
    func openEditor(image: PixelBuffer, scale: CGFloat, monitor: HMONITOR?) -> EditorWindow {
        let editor = EditorWindow(image: image, scale: scale)
        editor.closeAndCopyShortcut = closeAndCopyShortcut
        editor.onCloseAndCopy = { [weak self] source in self?.closeAndCopy(from: source) }
        editor.onOpenColorPicker = { [weak self] source in self?.openColorPicker(for: source) }
        editor.onModelChange = { [weak self, weak editor] in
            guard let self, let editor, self.colorPicker?.editor === editor else { return }
            self.colorPicker?.syncFromEditor()
        }
        editor.onDestroy = { [weak self, weak editor] in
            self?.editors.removeAll { $0 === editor }
        }
        editors.append(editor)
        editor.show(on: monitor)
        return editor
    }

    /// One picker at a time, bound to the editor whose colour well was clicked.
    private func openColorPicker(for editor: EditorWindow) {
        if let picker = colorPicker, picker.isAlive {
            if picker.editor === editor, let hwnd = picker.hwnd {
                SetForegroundWindow(hwnd)
                return
            }
            picker.destroy()
        }
        let picker = ColorPickerWindow(editor: editor)
        picker.onDestroy = { [weak self, weak picker] in
            if self?.colorPicker === picker { self?.colorPicker = nil }
        }
        colorPicker = picker
        picker.show(near: editor.colorWellScreenRect)
    }

    /// Close-and-copy: put `source`'s annotated image on the clipboard, then close
    /// every editor, any open selection overlay, and the colour picker. If copying
    /// fails, nothing closes.
    private func closeAndCopy(from source: EditorWindow) {
        guard source.copyToClipboard() else { return }
        selection?.cancel()
        colorPicker?.destroy()
        // Iterate over a copy: each destroy() runs onDestroy, which edits `editors`.
        for editor in editors {
            editor.destroy()
        }
    }

    private func present(_ error: Error) {
        _ = Win32.messageBox(nil, error.localizedDescription, flags: MB_OK | MB_ICONERROR)
    }
}

/// Hidden window that owns the notification-area icon, receives WM_HOTKEY, and
/// shows the tray menu.
final class TrayWindow: Win32Window {
    weak var controller: AppController?
    private var icon: HICON?
    private var added = false
    private static let callbackMessage = UINT(WM_APP) + 1
    private static let captureMessage = UINT(WM_APP) + 2
    private static let windowClass = WindowClass(name: "ScreenshotApp.Tray")
    private let taskbarCreated = RegisterWindowMessageW("TaskbarCreated".wide)

    private enum Command: UINT {
        case capture = 1, shortcutInfo, closeAndCopyInfo, reload, openConfig, launchAtLogin, quit
    }

    func start() -> Bool {
        // A real (never shown) top-level window, not HWND_MESSAGE: message-only
        // windows don't get the TaskbarCreated broadcast after Explorer restarts.
        guard create(Self.windowClass, title: "Screenshot App", style: DWORD(WS_OVERLAPPED), frame: .zero) else { return false }
        addIcon()
        return true
    }

    func stop() {
        removeIcon()
        destroy()
    }

    private func notifyData() -> NOTIFYICONDATAW {
        var data = NOTIFYICONDATAW()
        data.cbSize = DWORD(MemoryLayout<NOTIFYICONDATAW>.size)
        data.hWnd = hwnd
        data.uID = 1
        return data
    }

    private func addIcon() {
        if let icon { DestroyIcon(icon) }
        icon = AppIconFactory.trayIcon(dpi: GetDpiForSystem())
        var data = notifyData()
        data.uFlags = UINT(NIF_MESSAGE) | UINT(NIF_ICON) | UINT(NIF_TIP)
        data.uCallbackMessage = Self.callbackMessage
        data.hIcon = icon
        copyWide("Screenshot App", into: &data.szTip)
        if added {
            added = Shell_NotifyIconW(DWORD(NIM_MODIFY), &data)
        } else {
            added = Shell_NotifyIconW(DWORD(NIM_ADD), &data)
        }
        if !added { Win32.log("Shell_NotifyIconW failed") }
    }

    private func removeIcon() {
        guard added else { return }
        var data = notifyData()
        Shell_NotifyIconW(DWORD(NIM_DELETE), &data)
        added = false
    }

    override func handle(_ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        switch message {
        case Self.callbackMessage:
            let event = UINT(loword(lParam))
            if event == UINT(WM_LBUTTONUP) || event == UINT(WM_RBUTTONUP) || event == UINT(WM_CONTEXTMENU) {
                showMenu()
            }
            return 0
        case Self.captureMessage:
            controller?.startCapture()
            return 0
        case UINT(WM_COMMAND):
            if hiword(wParam) == 0, let command = Command(rawValue: UINT(loword(wParam))) { perform(command) }
            return 0
        case UINT(WM_HOTKEY):
            controller?.hotKeyPressed(Int32(truncatingIfNeeded: wParam))
            return 0
        case UINT(WM_SETTINGCHANGE), UINT(WM_THEMECHANGED), UINT(WM_DPICHANGED), UINT(WM_DISPLAYCHANGE):
            // Light/dark taskbar or DPI changed: redraw the icon.
            if added { addIcon() }
            return nil
        case taskbarCreated where taskbarCreated != 0:
            // Explorer restarted: the icon is gone, add it again.
            added = false
            addIcon()
            return 0
        case UINT(WM_DESTROY):
            removeIcon()
            if let icon { DestroyIcon(icon) }
            icon = nil
            return 0
        default:
            return nil
        }
    }

    private func showMenu() {
        guard let hwnd, let controller, let menu = CreatePopupMenu() else { return }
        defer { DestroyMenu(menu) }
        func add(_ command: Command, _ title: String, enabled: Bool = true, checked: Bool = false) {
            // A single "&" would underline the next letter.
            let text = title.replacingOccurrences(of: "&", with: "&&")
            var flags = UINT(MF_STRING)
            if !enabled { flags |= UINT(MF_GRAYED) }
            if checked { flags |= UINT(MF_CHECKED) }
            AppendMenuW(menu, flags, UINT_PTR(command.rawValue), text.wide)
        }
        func separator() { AppendMenuW(menu, UINT(MF_SEPARATOR), 0, nil) }

        add(.capture, "Capture Region")
        add(.shortcutInfo, controller.shortcutTitle, enabled: false)
        add(.closeAndCopyInfo, controller.closeAndCopyTitle, enabled: false)
        separator()
        add(.reload, "Reload Config")
        add(.openConfig, "Open Config…")
        separator()
        add(.launchAtLogin, "Launch at Login", checked: LoginItem.isEnabled)
        separator()
        add(.quit, "Quit Screenshot App")

        var cursor = POINT()
        GetCursorPos(&cursor)
        // Required so the menu closes when the user clicks elsewhere.
        SetForegroundWindow(hwnd)
        // The choice arrives as WM_COMMAND (Swift maps BOOL to Bool, so the
        // TPM_RETURNCMD return value would lose the command id).
        let flags = UINT(TPM_RIGHTBUTTON) | UINT(TPM_BOTTOMALIGN)
        TrackPopupMenuEx(menu, flags, cursor.x, cursor.y, hwnd, nil)
        PostMessageW(hwnd, UINT(WM_NULL), 0, 0)
    }

    private func perform(_ command: Command) {
        guard let hwnd, let controller else { return }
        switch command {
        case .capture:
            // Let the menu finish closing before the overlay covers the screen.
            PostMessageW(hwnd, Self.captureMessage, 0, 0)
        case .reload:
            controller.applyConfig()
        case .openConfig:
            controller.openConfig()
        case .launchAtLogin:
            controller.toggleLaunchAtLogin()
        case .quit:
            controller.quit()
        case .shortcutInfo, .closeAndCopyInfo:
            break
        }
    }
}
