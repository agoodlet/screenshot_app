import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Hosts one EditorView in an NSWindow, and sits in the responder chain (as the
/// window's delegate) so Edit › Copy, File › Save and Edit › Undo reach it.
@MainActor
final class EditorWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    let document: EditorDocument
    var onClose: (() -> Void)?
    /// Editor-local "close and copy" shortcut (config key `closeAndCopy`, default Esc).
    /// AppDelegate sets it on creation and again on Reload Config.
    var closeAndCopyShortcut: Shortcut = .defaultCloseAndCopy
    /// Called when that shortcut is pressed in this window. AppDelegate copies this
    /// editor's image and closes every editor, any selection overlay, and auxiliary
    /// panels such as the colour picker.
    var onCloseAndCopy: ((EditorWindowController) -> Void)?
    private var keyMonitor: Any?

    init(image: CGImage, scale: CGFloat) {
        document = EditorDocument(image: image, scale: scale)

        let pointSize = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let visible = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
        let contentSize = CGSize(width: min(max(pointSize.width + 48, 760), visible.width * 0.9),
                                 height: min(max(pointSize.height + 110, 420), visible.height * 0.9))

        window = NSWindow(contentRect: CGRect(origin: .zero, size: contentSize),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()

        window.title = "Screenshot — \(image.width) × \(image.height)"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = CGSize(width: 640, height: 320)
        window.contentView = NSHostingView(rootView: EditorView(
            doc: document,
            onCopy: { [weak self] in self?.copy(nil) },
            onSave: { [weak self] in self?.saveDocument(nil) }
        ))
        window.center()
        installKeyMonitor()
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        onClose?()
    }

    /// The undo manager the responder chain (Edit › Undo, Cmd+Z) uses for this window.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        document.undoManager
    }

    // MARK: Responder-chain actions (window delegates receive unhandled actions)

    @objc func copy(_ sender: Any?) {
        copyToClipboard()
    }

    /// Flattens screenshot + annotations (exactly what Save writes) onto the clipboard
    /// as PNG + TIFF. Returns false (and beeps) if rendering failed.
    @discardableResult
    func copyToClipboard() -> Bool {
        guard let image = document.renderFinalImage() else { NSSound.beep(); return false }
        ImageExporter.copyToPasteboard(image, scale: document.scale)
        return true
    }

    @objc func saveDocument(_ sender: Any?) {
        guard let image = document.renderFinalImage() else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = ImageExporter.defaultFileName()
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                try ImageExporter.writePNG(image, scale: self.document.scale, to: url)
            } catch {
                NSAlert(error: error).beginSheetModal(for: self.window)
            }
        }
    }

    // MARK: Single-key shortcuts

    /// Delete/Backspace removes the selection; letter keys pick tools. Done with a local
    /// monitor (not a menu key equivalent) so typing in the text sheet is unaffected.
    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  event.window === self.window,
                  self.window.attachedSheet == nil,
                  !(self.window.firstResponder is NSText) // a text field is being edited
            else { return event }

            // Close-and-copy is checked first (before tool letters / Esc-deselect) and with
            // its own exact modifier match, so it also works with modified combos.
            // The guards above mean it never fires while the text sheet is open (Esc there
            // cancels the text), while a text field is being edited, or while another
            // window (the colour picker) is key. AppDelegate's auxiliary Esc monitor
            // closes only that panel in the last case; close-and-copy itself also
            // dismisses those panels when this window is key.
            if self.closeAndCopyShortcut.matches(event) {
                self.onCloseAndCopy?(self)
                return nil
            }

            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            guard mods.isEmpty else { return event }

            if event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete) {
                self.document.deleteSelected()
                return nil
            }
            if event.keyCode == UInt16(kVK_Escape) {
                self.document.selectedID = nil
                return nil
            }
            if let chars = event.charactersIgnoringModifiers?.lowercased(), let tool = Tool(rawValue: chars) {
                self.document.tool = tool
                return nil
            }
            return event
        }
    }
}
