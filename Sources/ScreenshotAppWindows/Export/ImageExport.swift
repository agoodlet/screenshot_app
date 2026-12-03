import Foundation
import ScreenshotCore
import WinSDK

/// PNG files and the clipboard. Windows counterpart of the Mac's ImageExporter.
enum ImageExport {
    /// PNG of an opaque screenshot, tagged with the capture's DPI (96 × scale).
    static func pngData(_ image: PixelBuffer, scale: CGFloat) -> Data? {
        GpBitmap(wrapping: image)?.pngData(opaque: true, dpi: 96 * Double(max(scale, 1)))
    }

    static func writePNG(_ image: PixelBuffer, scale: CGFloat, to path: String) throws {
        guard let data = pngData(image, scale: scale) else { throw ExportError.encodingFailed }
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    /// The bytes of a CF_DIB: BITMAPINFOHEADER + bottom-up 32-bit BI_RGB pixels.
    /// Alpha is forced to 255: most apps ignore it, a few treat 0 as transparent.
    static func dibData(_ image: PixelBuffer) -> [UInt8] {
        let headerSize = MemoryLayout<BITMAPINFOHEADER>.size
        var bytes = [UInt8](repeating: 0, count: headerSize + image.count * 4)
        var header = BITMAPINFOHEADER()
        header.biSize = DWORD(headerSize)
        header.biWidth = LONG(image.width)
        header.biHeight = LONG(image.height) // positive = bottom-up
        header.biPlanes = 1
        header.biBitCount = 32
        header.biCompression = DWORD(BI_RGB)
        header.biSizeImage = DWORD(image.count * 4)
        bytes.withUnsafeMutableBytes { raw in
            withUnsafeBytes(of: &header) { raw.copyMemory(from: $0) }
            let pixels = (raw.baseAddress! + headerSize).bindMemory(to: UInt32.self, capacity: image.count)
            for y in 0..<image.height {
                let src = image.pixels + (image.height - 1 - y) * image.width
                let dst = pixels + y * image.width
                for x in 0..<image.width { dst[x] = src[x] | 0xFF00_0000 }
            }
        }
        return bytes
    }

    /// Puts the image on the clipboard as PNG (registered "PNG" format, which keeps
    /// full quality for apps that read it) and CF_DIB (what everything else reads).
    @discardableResult
    static func copyToClipboard(_ image: PixelBuffer, scale: CGFloat, owner: HWND?) -> Bool {
        guard let png = pngData(image, scale: scale) else { return false }
        let dib = dibData(image)

        // Another app may hold the clipboard for a moment.
        var opened = false
        for _ in 0..<10 {
            if OpenClipboard(owner) { opened = true; break }
            Sleep(20)
        }
        guard opened else { return false }
        defer { CloseClipboard() }
        EmptyClipboard()

        var ok = setClipboard(UINT(CF_DIB), bytes: dib)
        let pngFormat = RegisterClipboardFormatW("PNG".wide)
        if pngFormat != 0 {
            ok = png.withUnsafeBytes { setClipboard(pngFormat, raw: $0) } && ok
        }
        return ok
    }

    private static func setClipboard(_ format: UINT, bytes: [UInt8]) -> Bool {
        bytes.withUnsafeBytes { setClipboard(format, raw: $0) }
    }

    private static func setClipboard(_ format: UINT, raw: UnsafeRawBufferPointer) -> Bool {
        guard let global = GlobalAlloc(UINT(GMEM_MOVEABLE), SIZE_T(raw.count)) else { return false }
        guard let dest = GlobalLock(global) else { GlobalFree(global); return false }
        dest.copyMemory(from: raw.baseAddress!, byteCount: raw.count)
        GlobalUnlock(global)
        // On success the clipboard owns the memory.
        if SetClipboardData(format, global) == nil {
            GlobalFree(global)
            return false
        }
        return true
    }

    /// Standard Save As dialog for a PNG. Returns the chosen path, nil if cancelled.
    static func askForSavePath(owner: HWND?, defaultName: String) -> String? {
        var file = [WCHAR](repeating: 0, count: 32_768)
        let name = Array(defaultName.utf16.prefix(file.count - 1))
        for (i, u) in name.enumerated() { file[i] = u }
        // Filter: pairs of NUL-terminated strings, ending with an extra NUL.
        let filter = Array("PNG image (*.png)".utf16) + [0] + Array("*.png".utf16) + [0, 0]
        let ext = "png".wide
        let title = "Save Screenshot".wide

        var ofn = OPENFILENAMEW()
        ofn.lStructSize = DWORD(MemoryLayout<OPENFILENAMEW>.size)
        ofn.hwndOwner = owner
        ofn.nMaxFile = DWORD(file.count)
        ofn.Flags = DWORD(OFN_OVERWRITEPROMPT) | DWORD(OFN_PATHMUSTEXIST) | DWORD(OFN_EXPLORER) | DWORD(OFN_NOCHANGEDIR)
            | DWORD(OFN_HIDEREADONLY)
        let accepted: Bool = file.withUnsafeMutableBufferPointer { fileBuffer in
            filter.withUnsafeBufferPointer { filterBuffer in
                ext.withUnsafeBufferPointer { extBuffer in
                    title.withUnsafeBufferPointer { titleBuffer in
                        ofn.lpstrFile = fileBuffer.baseAddress
                        ofn.lpstrFilter = filterBuffer.baseAddress
                        ofn.nFilterIndex = 1
                        ofn.lpstrDefExt = extBuffer.baseAddress
                        ofn.lpstrTitle = titleBuffer.baseAddress
                        return GetSaveFileNameW(&ofn)
                    }
                }
            }
        }
        guard accepted else { return nil }
        let path = file.withUnsafeBufferPointer { String(wide: $0.baseAddress!) }
        return path.isEmpty ? nil : path
    }
}

enum ExportError: LocalizedError {
    case encodingFailed
    case renderingFailed

    var errorDescription: String? {
        switch self {
        case .encodingFailed: return "The image couldn't be encoded as PNG."
        case .renderingFailed: return "The annotated image couldn't be rendered."
        }
    }
}
