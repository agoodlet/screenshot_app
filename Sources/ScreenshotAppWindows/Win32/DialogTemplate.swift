/// Builds an in-memory DLGTEMPLATE (the classic, non-EX format) so modal dialogs
/// get Windows' own dialog manager: Tab / Enter / Esc handling, default buttons,
/// and DPI scaling of dialog units, without a resource compiler.
struct DialogTemplate {
    enum ControlClass: UInt16 {
        case button = 0x0080
        case edit = 0x0081
        case staticText = 0x0082
    }

    private var words: [UInt16] = []
    private var count = 0
    private var countIndex = 0

    /// - Parameters: dialog style bits (must include DS_SETFONT for `font`), and the
    ///   frame in dialog units.
    init(style: UInt32, exStyle: UInt32 = 0, x: Int16, y: Int16, width: Int16, height: Int16,
         title: String, fontPointSize: UInt16, fontName: String) {
        appendDWord(style)
        appendDWord(exStyle)
        countIndex = words.count
        words.append(0) // cdit, patched as controls are added
        appendShorts(x, y, width, height)
        words.append(0) // no menu
        words.append(0) // default dialog class
        appendString(title)
        words.append(fontPointSize)
        appendString(fontName)
    }

    mutating func addControl(_ cls: ControlClass, id: UInt16, style: UInt32, exStyle: UInt32 = 0,
                             x: Int16, y: Int16, width: Int16, height: Int16, text: String = "") {
        // Each DLGITEMTEMPLATE starts on a DWORD boundary.
        if words.count % 2 != 0 { words.append(0) }
        appendDWord(style)
        appendDWord(exStyle)
        appendShorts(x, y, width, height)
        words.append(id)
        words.append(0xFFFF)
        words.append(cls.rawValue)
        appendString(text)
        words.append(0) // no creation data
        count += 1
        words[countIndex] = UInt16(count)
    }

    /// Calls `body` with a DWORD-aligned pointer to the template.
    func withTemplate<R>(_ body: (UnsafeRawPointer) throws -> R) rethrows -> R {
        // [UInt32] storage is 4-byte aligned; copy the words into it.
        var aligned = [UInt32](repeating: 0, count: (words.count + 1) / 2)
        aligned.withUnsafeMutableBytes { raw in
            words.withUnsafeBytes { src in raw.copyMemory(from: src) }
        }
        return try aligned.withUnsafeBytes { try body($0.baseAddress!) }
    }

    private mutating func appendDWord(_ value: UInt32) {
        words.append(UInt16(truncatingIfNeeded: value))
        words.append(UInt16(truncatingIfNeeded: value >> 16))
    }

    private mutating func appendShorts(_ values: Int16...) {
        for v in values { words.append(UInt16(bitPattern: v)) }
    }

    private mutating func appendString(_ s: String) {
        words.append(contentsOf: s.utf16)
        words.append(0)
    }
}
