import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ExportError: LocalizedError {
    case encodingFailed
    var errorDescription: String? { "Couldn't encode the screenshot as PNG." }
}

enum ImageExporter {
    /// PNG bytes with DPI metadata (72 × scale), so Preview and friends show a
    /// Retina capture at its on-screen size instead of double size.
    static func pngData(_ image: CGImage, scale: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let dpi = 72.0 * Double(scale)
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    static func writePNG(_ image: CGImage, scale: CGFloat, to url: URL) throws {
        guard let data = pngData(image, scale: scale) else { throw ExportError.encodingFailed }
        try data.write(to: url, options: .atomic)
    }

    /// Puts PNG *and* TIFF on the general pasteboard as one item: modern apps take
    /// PNG, older Cocoa apps only look for TIFF.
    static func copyToPasteboard(_ image: CGImage, scale: CGFloat) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents() // required before writing; also bumps changeCount

        let item = NSPasteboardItem()
        if let png = pngData(image, scale: scale) {
            item.setData(png, forType: .png)
        }
        let pointSize = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        if let tiff = NSImage(cgImage: image, size: pointSize).tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        pasteboard.writeObjects([item])
    }

    /// "Screenshot 2026-12-01 at 08.42.10.png", like macOS's own naming.
    static func defaultFileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Screenshot \(formatter.string(from: date)).png"
    }
}
