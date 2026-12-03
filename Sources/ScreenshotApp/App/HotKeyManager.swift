import AppKit
import Carbon.HIToolbox
import ScreenshotCore

/// Registers one system-wide hotkey with the Carbon Event Manager, and can swap it
/// for another at runtime (Reload Config).
///
/// `RegisterEventHotKey` is still the only public API that gives a *global*
/// shortcut without the Accessibility/Input Monitoring permission that
/// `NSEvent.addGlobalMonitorForEvents` would need, and it swallows the key press
/// so the frontmost app never sees it.
final class HotKeyManager {
    /// Four-char code identifying our hotkeys ('SCAP').
    fileprivate static let signature: OSType = 0x5343_4150

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    fileprivate var action: (@MainActor () -> Void)?

    /// The shortcut currently registered, if any.
    private(set) var current: Shortcut?

    /// Registers `shortcut`, replacing any previously registered one.
    /// - Returns: `noErr` on success, otherwise the Carbon OSStatus, e.g.
    ///   `eventHotKeyExistsErr` (-9878) when another app already owns the combination.
    ///   On failure nothing is registered; the caller decides what to fall back to.
    @discardableResult
    func register(_ shortcut: Shortcut, action: @escaping @MainActor () -> Void) -> OSStatus {
        unregister()
        self.action = action

        let installStatus = installHandlerIfNeeded()
        guard installStatus == noErr else { return installStatus }

        // Carbon matches the combo system-wide and posts kEventHotKeyPressed to our target.
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        if status == noErr {
            hotKeyRef = ref
            current = shortcut
        }
        return status
    }

    /// Releases the current hotkey (if any) so the combination is free again.
    /// The Carbon event handler stays installed for the next `register`.
    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        hotKeyRef = nil
        current = nil
    }

    /// Installs the "hot key pressed" handler once per manager.
    private func installHandlerIfNeeded() -> OSStatus {
        guard handlerRef == nil else { return noErr }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        // C callbacks can't capture Swift context, so pass `self` through userData.
        let userData = Unmanaged.passUnretained(self).toOpaque()
        return InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler,
                                   1, &eventType, userData, &handlerRef)
    }

    deinit {
        unregister()
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}

/// Plain C-convention function: Carbon calls this on the main thread's event loop.
private func hotKeyHandler(_ nextHandler: EventHandlerCallRef?, _ event: EventRef?,
                           _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }

    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(event,
                                   EventParamName(kEventParamDirectObject),
                                   EventParamType(typeEventHotKeyID),
                                   nil,
                                   MemoryLayout<EventHotKeyID>.size,
                                   nil,
                                   &hotKeyID)
    guard status == noErr, hotKeyID.signature == HotKeyManager.signature else {
        return OSStatus(eventNotHandledErr)
    }

    let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
    DispatchQueue.main.async {
        MainActor.assumeIsolated { manager.action?() }
    }
    return noErr
}
