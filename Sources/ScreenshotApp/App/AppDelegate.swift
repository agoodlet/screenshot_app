import AppKit
import Carbon.HIToolbox
import ScreenshotCore

/// Owns the status-bar item, the global hotkey, the in-progress region selection
/// and every open editor window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var shortcutInfoItem: NSMenuItem!
    private var closeAndCopyInfoItem: NSMenuItem!
    /// Editor-local close-and-copy shortcut from config.json (never a global hotkey).
    private var closeAndCopyShortcut = Shortcut.defaultCloseAndCopy(for: .macOS)
    private var launchAtLoginItem: NSMenuItem!
    private let hotKey = HotKeyManager()
    private var selection: RegionSelectionController?
    private var editors: [EditorWindowController] = []
    /// Local monitor that dismisses a key auxiliary panel (e.g. the colour picker) on Esc.
    private var auxiliaryEscMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install()
        setUpStatusItem()
        applyConfig()
        installAuxiliaryEscMonitor()
    }

    // Keep running when the last editor window closes; we live in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: Config + hotkey

    /// Reads config.json and (re-)registers the hotkey. Any problem is logged, the
    /// default ⇧⌘2 is used instead, and an alert explains what happened.
    private func applyConfig() {
        var problems: [String] = []
        let defaultHotkey = Shortcut.defaultHotkey(for: .macOS)
        let defaultCloseAndCopy = Shortcut.defaultCloseAndCopy(for: .macOS)
        var wanted = defaultHotkey
        var closeAndCopyString = Config.default.closeAndCopy
        let store = ConfigStore.macOS

        do {
            let config = try store.load()
            closeAndCopyString = config.closeAndCopy
            do {
                wanted = try Shortcut.parse(config.hotkey, platform: .macOS)
            } catch {
                problems.append(error.localizedDescription)
            }
        } catch {
            problems.append("Couldn't read \(store.fileURL.path): \(error.localizedDescription)")
        }

        var status = hotKey.register(wanted) { [weak self] in self?.startCapture() }

        if status != noErr && wanted != defaultHotkey {
            problems.append("\(wanted.display) couldn't be registered (\(Self.describe(status))).")
            wanted = defaultHotkey
            status = hotKey.register(wanted) { [weak self] in self?.startCapture() }
        }
        if status != noErr {
            problems.append("The default shortcut \(defaultHotkey.display) couldn't be registered either (\(Self.describe(status))). Use the menu-bar icon to capture.")
        }

        // Local close-and-copy shortcut: bare keys allowed because it is only matched
        // against key events in our own editor windows.
        var local = defaultCloseAndCopy
        do {
            local = try Shortcut.parse(closeAndCopyString, allowBare: true, platform: .macOS)
        } catch {
            problems.append("closeAndCopy: \(error.localizedDescription) Using \(defaultCloseAndCopy.display) instead.")
        }
        if let current = hotKey.current, current == local {
            problems.append("closeAndCopy is the same as the capture hotkey (\(local.display)). The global hotkey wins, so close-and-copy won't fire.")
        }
        closeAndCopyShortcut = local
        editors.forEach { $0.closeAndCopyShortcut = local }

        updateShortcutMenuItem()

        guard !problems.isEmpty else { return }
        problems.forEach { NSLog("ScreenshotApp config: %@", $0) }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "There's a problem with config.json"
        alert.informativeText = problems.joined(separator: "\n\n")
            + "\n\nActive now: capture \(hotKey.current?.display ?? "none"), close & copy \(closeAndCopyShortcut.display) (in the editor)."
            + "\n\nEdit \(store.fileURL.path), then choose Reload Config from the menu-bar icon."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open Config…")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            openConfig(nil)
        }
    }

    private static func describe(_ status: OSStatus) -> String {
        if status == OSStatus(eventHotKeyExistsErr) {
            return "another app is already using it, OSStatus \(status)"
        }
        if status == OSStatus(eventHotKeyInvalidErr) {
            return "macOS rejected the key combination, OSStatus \(status)"
        }
        return "OSStatus \(status)"
    }

    private func updateShortcutMenuItem() {
        shortcutInfoItem.title = "Shortcut: \(hotKey.current?.display ?? "none")"
        closeAndCopyInfoItem.title = "Close & Copy (in editor): \(closeAndCopyShortcut.display)"
    }

    @objc private func reloadConfig(_ sender: Any?) {
        applyConfig()
    }

    @objc private func openConfig(_ sender: Any?) {
        let store = ConfigStore.macOS
        // Make sure the file exists so there's something to open.
        if !store.fileExists {
            do { try store.save(.default) } catch { present(error); return }
        }
        // Opens with whatever app is the default for .json files. If nothing claims
        // .json, reveal the file in Finder instead.
        if !NSWorkspace.shared.open(store.fileURL) {
            NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
        }
    }

    // MARK: Status item

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Screenshot")
            image?.isTemplate = true // lets the menu bar tint it for light/dark mode
            button.image = image
        }

        let menu = NSMenu()
        let capture = NSMenuItem(title: "Capture Region", action: #selector(captureFromMenu(_:)), keyEquivalent: "")
        capture.target = self
        menu.addItem(capture)

        // Informational, disabled row showing the active global shortcut.
        shortcutInfoItem = NSMenuItem(title: "Shortcut: …", action: nil, keyEquivalent: "")
        shortcutInfoItem.isEnabled = false
        menu.addItem(shortcutInfoItem)
        closeAndCopyInfoItem = NSMenuItem(title: "Close & Copy (in editor): …", action: nil, keyEquivalent: "")
        closeAndCopyInfoItem.isEnabled = false
        menu.addItem(closeAndCopyInfoItem)
        menu.addItem(.separator())

        let reload = NSMenuItem(title: "Reload Config", action: #selector(reloadConfig(_:)), keyEquivalent: "")
        reload.target = self
        menu.addItem(reload)
        let open = NSMenuItem(title: "Open Config…", action: #selector(openConfig(_:)), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())

        launchAtLoginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)
        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "Quit Screenshot App", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.autoenablesItems = false // keep the shortcut row disabled, everything else enabled
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        launchAtLoginItem.state = LoginItem.isEnabled ? .on : .off
        updateShortcutMenuItem()
    }

    @objc private func captureFromMenu(_ sender: Any?) {
        // Let the status menu finish closing before the overlay grabs the screen.
        DispatchQueue.main.async { [weak self] in self?.startCapture() }
    }

    @objc private func toggleLaunchAtLogin(_ sender: Any?) {
        do {
            try LoginItem.setEnabled(!LoginItem.isEnabled)
        } catch {
            present(error)
        }
        if LoginItem.needsApproval {
            LoginItem.openSystemSettings()
        }
    }

    // MARK: Capture flow

    func startCapture() {
        guard selection == nil else { return } // already selecting
        guard ScreenRecordingPermission.ensureAccess() else { return }

        let controller = RegionSelectionController()
        selection = controller
        controller.begin { [weak self] request in
            guard let self else { return }
            self.selection = nil
            guard let request else { return } // cancelled
            Task { @MainActor in
                do {
                    let image = try await ScreenCapturer.capture(request)
                    self.openEditor(image: image, scale: request.scale)
                } catch {
                    self.present(error)
                }
            }
        }
    }

    private func openEditor(image: CGImage, scale: CGFloat) {
        let controller = EditorWindowController(image: image, scale: scale)
        controller.onClose = { [weak self, weak controller] in
            self?.editors.removeAll { $0 === controller }
        }
        controller.closeAndCopyShortcut = closeAndCopyShortcut
        controller.onCloseAndCopy = { [weak self] source in self?.closeAndCopy(from: source) }
        editors.append(controller)
        controller.show()
    }

    /// Close-and-copy: put `source`'s annotated image on the clipboard, then close every
    /// editor window, any open selection overlay, and auxiliary panels such as the
    /// colour picker. If rendering fails, nothing closes.
    private func closeAndCopy(from source: EditorWindowController) {
        guard source.copyToClipboard() else { return }
        selection?.cancel()
        closeAuxiliaryPanels()
        // Iterate over a copy: each close() triggers windowWillClose -> onClose, which
        // removes that controller from `editors`.
        for editor in editors {
            editor.window.close()
        }
    }

    // MARK: Auxiliary windows (colour picker, etc.)

    /// Local Esc monitor for floating palettes such as NSColorPanel. Those panels
    /// don't dismiss on Esc by themselves, and each editor's key monitor only
    /// handles events whose `event.window` is that editor, so without this the
    /// colour picker would stay open.
    ///
    /// Routing (always based on `NSApp.keyWindow`, and only bare Esc):
    /// - Editor is key → leave the event alone; the editor's own monitor runs
    ///   close-and-copy (or deselect). AppDelegate then closes auxiliary panels
    ///   as part of close-and-copy.
    /// - A sheet is key (Add text, Save) → leave the event alone so Cancel works.
    /// - A region-selection overlay is key → leave the event alone so the
    ///   overlay's monitor can cancel the capture.
    /// - An auxiliary panel is key → close only that panel. No copy, editors stay.
    private func installAuxiliaryEscMonitor() {
        auxiliaryEscMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            guard event.keyCode == UInt16(kVK_Escape), mods.isEmpty else { return event }

            guard let keyWindow = NSApp.keyWindow else { return event }
            if self.shouldLeaveEscAlone(in: keyWindow) { return event }
            guard Self.isAuxiliaryPanel(keyWindow) else { return event }

            keyWindow.close()
            return nil
        }
    }

    /// Sheets, modal alerts, editor windows, and the region overlay all have their
    /// own Esc behaviour; this monitor must not swallow those events.
    private func shouldLeaveEscAlone(in keyWindow: NSWindow) -> Bool {
        if keyWindow.isSheet || keyWindow.sheetParent != nil { return true }
        if keyWindow.attachedSheet != nil { return true }
        if keyWindow === NSApp.modalWindow { return true }
        if keyWindow is SelectionOverlayWindow { return true }
        if editors.contains(where: { $0.window === keyWindow }) { return true }
        return false
    }

    /// Colour picker, font panel, or any other utility / floating / HUD palette.
    /// Editor windows and the region overlay do not match these style bits.
    private static func isAuxiliaryPanel(_ window: NSWindow) -> Bool {
        if window is SelectionOverlayWindow { return false }
        if window is NSColorPanel || window is NSFontPanel { return true }
        let mask = window.styleMask
        return mask.contains(.utilityWindow) || mask.contains(.nonactivatingPanel) || mask.contains(.hudWindow)
    }

    /// Hide palettes such as the shared colour picker. Called from close-and-copy
    /// so the close-and-copy shortcut in the editor dismisses them along with the
    /// editor windows.
    private func closeAuxiliaryPanels() {
        for window in NSApp.windows where window.isVisible && Self.isAuxiliaryPanel(window) {
            window.close()
        }
    }

    private func present(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        NSAlert(error: error).runModal()
    }
}
