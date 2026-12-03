import CGdiPlus
import Foundation
import ScreenshotCore
import WinSDK

/// Thin Swift wrappers over the GDI+ flat API (see CGdiPlus.h). GDI+ objects are
/// short-lived and owned by these classes; colours are straight-alpha 0xAARRGGBB.
enum GdiPlus {
    private static var token: ULONG_PTR = 0

    @discardableResult
    static func startup() -> Bool {
        guard token == 0 else { return true }
        return CGdipStartup(&token) == 0
    }

    static func shutdown() {
        guard token != 0 else { return }
        GdiplusShutdown(token)
        token = 0
    }
}

/// A GDI+ bitmap. Either wraps a PixelBuffer's memory (premultiplied BGRA, no copy;
/// the buffer is kept alive) or owns a bitmap GDI+ allocated (e.g. a decoded file).
final class GpBitmap {
    let handle: OpaquePointer
    let width: Int
    let height: Int
    /// Keeps wrapped memory alive (a PixelBuffer or DIBSurface).
    private let owner: AnyObject?

    convenience init?(wrapping buffer: PixelBuffer) {
        self.init(bits: buffer.pixels, width: buffer.width, height: buffer.height, owner: buffer)
    }

    /// Wraps top-down premultiplied BGRA memory without copying.
    init?(bits: UnsafeMutablePointer<UInt32>, width: Int, height: Int, owner: AnyObject) {
        var h: OpaquePointer?
        let status = GdipCreateBitmapFromScan0(INT(width), INT(height), INT(width * 4), INT(CGP_PixelFormat32bppPARGB),
                                               UnsafeMutableRawPointer(bits).assumingMemoryBound(to: BYTE.self), &h)
        guard status == 0, let h else { return nil }
        handle = h
        self.width = width
        self.height = height
        self.owner = owner
    }

    /// Loads an image file (PNG, BMP, ...).
    init?(contentsOfFile path: String) {
        var h: OpaquePointer?
        let status = path.withCString(encodedAs: UTF16.self) { GdipCreateBitmapFromFile($0, &h) }
        guard status == 0, let h else { return nil }
        var w: UINT = 0, ht: UINT = 0
        GdipGetImageWidth(h, &w)
        GdipGetImageHeight(h, &ht)
        handle = h
        width = Int(w)
        height = Int(ht)
        owner = nil
    }

    deinit {
        GdipDisposeImage(handle)
    }

    /// Straight-alpha 0xAARRGGBB.
    func pixel(x: Int, y: Int) -> UInt32 {
        var argb: ARGB = 0
        GdipBitmapGetPixel(handle, INT(x), INT(y), &argb)
        return UInt32(argb)
    }

    /// PNG bytes. `opaque` drops the alpha channel (24-bit PNG, like the Mac export of
    /// an opaque screenshot); `dpi` is written into the file's pHYs chunk.
    func pngData(opaque: Bool, dpi: Double) -> Data? {
        var source = handle
        var clone: OpaquePointer?
        if opaque {
            guard GdipCloneBitmapAreaI(0, 0, INT(width), INT(height), INT(CGP_PixelFormat24bppRGB), handle, &clone) == 0,
                  let clone else { return nil }
            source = clone
        }
        defer { if let clone { GdipDisposeImage(clone) } }
        GdipBitmapSetResolution(source, REAL(dpi), REAL(dpi))

        var bytes: UnsafeMutablePointer<UInt8>?
        var length: UInt32 = 0
        guard CGdipEncodePNG(source, &bytes, &length) == 0, let bytes else { return nil }
        defer { CGdipFree(bytes) }
        return Data(bytes: bytes, count: Int(length))
    }

    /// Icon handle for the tray. The caller destroys it with DestroyIcon.
    func makeIcon() -> HICON? {
        var raw: UnsafeMutableRawPointer?
        guard GdipCreateHICONFromBitmap(handle, &raw) == 0, let raw else { return nil }
        return HICON(raw.assumingMemoryBound(to: HICON__.self))
    }
}

final class GpFont {
    let handle: OpaquePointer
    /// Em size in pixels.
    let size: CGFloat

    /// The first family in `families` that exists.
    init?(families: [String], size: CGFloat, bold: Bool) {
        self.size = size
        for (index, name) in families.enumerated() {
            var family: OpaquePointer?
            let found = name.withCString(encodedAs: UTF16.self) { GdipCreateFontFamilyFromName($0, nil, &family) } == 0
            guard found, let family else { continue }
            defer { GdipDeleteFontFamily(family) }
            // "Segoe UI Semibold" is its own family; the bold fallbacks emulate it.
            let style = bold && index > 0 ? INT(CGP_FontStyleBold) : INT(CGP_FontStyleRegular)
            var font: OpaquePointer?
            if GdipCreateFont(family, REAL(size), style, INT(CGP_UnitPixel), &font) == 0, let font {
                handle = font
                return
            }
        }
        return nil
    }

    deinit {
        GdipDeleteFont(handle)
    }

    /// The font annotations use (Mac: system font, semibold).
    static func annotation(size: CGFloat) -> GpFont? {
        GpFont(families: ["Segoe UI Semibold", "Segoe UI", "Arial"], size: size, bold: true)
    }

    /// UI text (toolbar labels, overlay size label).
    static func ui(size: CGFloat, semibold: Bool = false) -> GpFont? {
        semibold ? GpFont(families: ["Segoe UI Semibold", "Segoe UI", "Arial"], size: size, bold: true)
                 : GpFont(families: ["Segoe UI", "Arial"], size: size, bold: false)
    }
}

/// Typographic string format (no padding, trailing spaces measured, no wrapping or
/// clipping), so measured and drawn text line up exactly.
final class GpStringFormat {
    let handle: OpaquePointer

    init?(alignment: Int32 = Int32(CGP_StringAlignmentNear), lineAlignment: Int32 = Int32(CGP_StringAlignmentNear)) {
        var generic: OpaquePointer?
        guard GdipStringFormatGetGenericTypographic(&generic) == 0, let generic else { return nil }
        var clone: OpaquePointer?
        guard GdipCloneStringFormat(generic, &clone) == 0, let clone else { return nil }
        handle = clone
        var flags: INT = 0
        GdipGetStringFormatFlags(clone, &flags)
        flags |= INT(CGP_StringFormatFlagsNoWrap) | INT(CGP_StringFormatFlagsMeasureTrailingSpaces) | INT(CGP_StringFormatFlagsNoClip)
        GdipSetStringFormatFlags(clone, flags)
        GdipSetStringFormatAlign(clone, INT(alignment))
        GdipSetStringFormatLineAlign(clone, INT(lineAlignment))
    }

    deinit {
        GdipDeleteStringFormat(handle)
    }

    static let typographic = GpStringFormat()
    static let centred = GpStringFormat(alignment: Int32(CGP_StringAlignmentCenter), lineAlignment: Int32(CGP_StringAlignmentCenter))
}

/// A drawing surface: a GpBitmap or a device context.
final class GpGraphics {
    let handle: OpaquePointer
    private let target: AnyObject?

    init?(bitmap: GpBitmap) {
        var h: OpaquePointer?
        guard GdipGetImageGraphicsContext(bitmap.handle, &h) == 0, let h else { return nil }
        handle = h
        target = bitmap
        setDefaults()
    }

    init?(hdc: HDC) {
        var h: OpaquePointer?
        guard GdipCreateFromHDC(UnsafeMutableRawPointer(hdc), &h) == 0, let h else { return nil }
        handle = h
        target = nil
        setDefaults()
    }

    deinit {
        GdipDeleteGraphics(handle)
    }

    private func setDefaults() {
        GdipSetSmoothingMode(handle, INT(CGP_SmoothingModeAntiAlias))
        GdipSetPixelOffsetMode(handle, INT(CGP_PixelOffsetModeHalf))
        GdipSetTextRenderingHint(handle, INT(CGP_TextRenderingHintAntiAlias))
        GdipSetInterpolationMode(handle, INT(CGP_InterpolationModeHighQualityBicubic))
        GdipSetCompositingQuality(handle, INT(CGP_CompositingQualityHighQuality))
    }

    func setInterpolation(_ mode: Int32) { GdipSetInterpolationMode(handle, INT(mode)) }
    func setSmoothing(_ on: Bool) {
        GdipSetSmoothingMode(handle, INT(on ? CGP_SmoothingModeAntiAlias : CGP_SmoothingModeNone))
    }
    func setTextHint(_ hint: Int32) { GdipSetTextRenderingHint(handle, INT(hint)) }
    func setCompositingCopy(_ copy: Bool) {
        GdipSetCompositingMode(handle, INT(copy ? CGP_CompositingModeSourceCopy : CGP_CompositingModeSourceOver))
    }

    func clear(_ argb: UInt32) { GdipGraphicsClear(handle, ARGB(argb)) }
    func flush() { GdipFlush(handle, INT(CGP_FlushIntentionSync)) }

    func translate(_ dx: CGFloat, _ dy: CGFloat) {
        GdipTranslateWorldTransform(handle, REAL(dx), REAL(dy), INT(CGP_MatrixOrderPrepend))
    }
    func scale(_ sx: CGFloat, _ sy: CGFloat) {
        GdipScaleWorldTransform(handle, REAL(sx), REAL(sy), INT(CGP_MatrixOrderPrepend))
    }
    func resetTransform() { GdipResetWorldTransform(handle) }
    func clip(to r: CGRect) {
        GdipSetClipRect(handle, REAL(r.minX), REAL(r.minY), REAL(r.width), REAL(r.height), INT(CGP_CombineModeReplace))
    }
    func resetClip() { GdipResetClip(handle) }

    // MARK: Pens and brushes

    private func withPen(_ argb: UInt32, width: CGFloat, roundCaps: Bool = false, roundJoin: Bool = false,
                         dash: [CGFloat]? = nil, dashOffset: CGFloat = 0, _ body: (OpaquePointer) -> Void) {
        var pen: OpaquePointer?
        guard GdipCreatePen1(ARGB(argb), REAL(width), INT(CGP_UnitWorld), &pen) == 0, let pen else { return }
        defer { GdipDeletePen(pen) }
        if roundCaps {
            GdipSetPenLineCap197819(pen, INT(CGP_LineCapRound), INT(CGP_LineCapRound), INT(CGP_DashCapFlat))
        }
        if roundJoin { GdipSetPenLineJoin(pen, INT(CGP_LineJoinRound)) }
        if let dash, !dash.isEmpty {
            // GDI+ dash lengths and offset are in multiples of the pen width.
            let w = max(width, 0.0001)
            let units = dash.map { REAL($0 / w) }
            _ = units.withUnsafeBufferPointer { GdipSetPenDashArray(pen, $0.baseAddress, INT($0.count)) }
            GdipSetPenDashOffset(pen, REAL(dashOffset / w))
        }
        body(pen)
    }

    private func withBrush(_ argb: UInt32, _ body: (OpaquePointer) -> Void) {
        var brush: OpaquePointer?
        guard GdipCreateSolidFill(ARGB(argb), &brush) == 0, let brush else { return }
        defer { GdipDeleteBrush(brush) }
        body(brush)
    }

    // MARK: Shapes

    func fill(_ r: CGRect, _ argb: UInt32) {
        withBrush(argb) { GdipFillRectangle(handle, $0, REAL(r.minX), REAL(r.minY), REAL(r.width), REAL(r.height)) }
    }

    func stroke(_ r: CGRect, _ argb: UInt32, width: CGFloat, roundJoin: Bool = false, dash: [CGFloat]? = nil, dashOffset: CGFloat = 0) {
        withPen(argb, width: width, roundJoin: roundJoin, dash: dash, dashOffset: dashOffset) {
            GdipDrawRectangle(handle, $0, REAL(r.minX), REAL(r.minY), REAL(r.width), REAL(r.height))
        }
    }

    func line(_ a: CGPoint, _ b: CGPoint, _ argb: UInt32, width: CGFloat, roundCaps: Bool = true) {
        withPen(argb, width: width, roundCaps: roundCaps) {
            GdipDrawLine(handle, $0, REAL(a.x), REAL(a.y), REAL(b.x), REAL(b.y))
        }
    }

    func polyline(_ points: [CGPoint], _ argb: UInt32, width: CGFloat) {
        guard points.count >= 2 else { return }
        let pts = points.map { CGpPointF(X: REAL($0.x), Y: REAL($0.y)) }
        withPen(argb, width: width, roundCaps: true, roundJoin: true) { pen in
            pts.withUnsafeBufferPointer { _ = GdipDrawLines(handle, pen, $0.baseAddress, INT($0.count)) }
        }
    }

    func fillPolygon(_ points: [CGPoint], _ argb: UInt32) {
        let pts = points.map { CGpPointF(X: REAL($0.x), Y: REAL($0.y)) }
        withBrush(argb) { brush in
            pts.withUnsafeBufferPointer { _ = GdipFillPolygon2(handle, brush, $0.baseAddress, INT($0.count)) }
        }
    }

    func strokePolygon(_ points: [CGPoint], _ argb: UInt32, width: CGFloat) {
        let pts = points.map { CGpPointF(X: REAL($0.x), Y: REAL($0.y)) }
        withPen(argb, width: width, roundJoin: true) { pen in
            pts.withUnsafeBufferPointer { _ = GdipDrawPolygon(handle, pen, $0.baseAddress, INT($0.count)) }
        }
    }

    func fillEllipse(_ r: CGRect, _ argb: UInt32) {
        withBrush(argb) { GdipFillEllipse(handle, $0, REAL(r.minX), REAL(r.minY), REAL(r.width), REAL(r.height)) }
    }

    func strokeEllipse(_ r: CGRect, _ argb: UInt32, width: CGFloat) {
        withPen(argb, width: width) { GdipDrawEllipse(handle, $0, REAL(r.minX), REAL(r.minY), REAL(r.width), REAL(r.height)) }
    }

    /// Arc in degrees, 0 = 3 o'clock, clockwise (y down).
    func arc(in r: CGRect, start: CGFloat, sweep: CGFloat, _ argb: UInt32, width: CGFloat) {
        var path: OpaquePointer?
        guard GdipCreatePath(INT(CGP_FillModeAlternate), &path) == 0, let path else { return }
        defer { GdipDeletePath(path) }
        GdipAddPathArc(path, REAL(r.minX), REAL(r.minY), REAL(r.width), REAL(r.height), REAL(start), REAL(sweep))
        withPen(argb, width: width, roundCaps: true) { GdipDrawPath(handle, $0, path) }
    }

    private func withRoundedRect(_ r: CGRect, radius: CGFloat, _ body: (OpaquePointer) -> Void) {
        var path: OpaquePointer?
        guard GdipCreatePath(INT(CGP_FillModeAlternate), &path) == 0, let path else { return }
        defer { GdipDeletePath(path) }
        let d = REAL(min(radius * 2, r.width, r.height))
        let x = REAL(r.minX), y = REAL(r.minY), w = REAL(r.width), h = REAL(r.height)
        if d <= 0 {
            GdipAddPathLine(path, x, y, x + w, y)
            GdipAddPathLine(path, x + w, y, x + w, y + h)
            GdipAddPathLine(path, x + w, y + h, x, y + h)
        } else {
            GdipAddPathArc(path, x, y, d, d, 180, 90)
            GdipAddPathArc(path, x + w - d, y, d, d, 270, 90)
            GdipAddPathArc(path, x + w - d, y + h - d, d, d, 0, 90)
            GdipAddPathArc(path, x, y + h - d, d, d, 90, 90)
        }
        GdipClosePathFigure(path)
        body(path)
    }

    func fillRoundedRect(_ r: CGRect, radius: CGFloat, _ argb: UInt32) {
        withRoundedRect(r, radius: radius) { path in withBrush(argb) { GdipFillPath(handle, $0, path) } }
    }

    func strokeRoundedRect(_ r: CGRect, radius: CGFloat, _ argb: UInt32, width: CGFloat) {
        withRoundedRect(r, radius: radius) { path in withPen(argb, width: width) { GdipDrawPath(handle, $0, path) } }
    }

    // MARK: Images and text

    func draw(_ bitmap: GpBitmap, in r: CGRect) {
        GdipDrawImageRect(handle, bitmap.handle, REAL(r.minX), REAL(r.minY), REAL(r.width), REAL(r.height))
    }

    /// Draws `text` with its layout box's top-left at `origin`.
    func drawString(_ text: String, font: GpFont, at origin: CGPoint, _ argb: UInt32, format: GpStringFormat? = GpStringFormat.typographic) {
        var rect = CGpRectF(X: REAL(origin.x), Y: REAL(origin.y), Width: 0, Height: 0)
        let chars = Array(text.utf16)
        withBrush(argb) { brush in
            chars.withUnsafeBufferPointer {
                _ = GdipDrawString(handle, $0.baseAddress, INT($0.count), font.handle, &rect, format?.handle, brush)
            }
        }
    }

    /// Draws `text` centred in `r`.
    func drawString(_ text: String, font: GpFont, centredIn r: CGRect, _ argb: UInt32) {
        var rect = CGpRectF(X: REAL(r.minX), Y: REAL(r.minY), Width: REAL(r.width), Height: REAL(r.height))
        let chars = Array(text.utf16)
        withBrush(argb) { brush in
            chars.withUnsafeBufferPointer {
                _ = GdipDrawString(handle, $0.baseAddress, INT($0.count), font.handle, &rect, GpStringFormat.centred?.handle, brush)
            }
        }
    }

    func measure(_ text: String, font: GpFont, format: GpStringFormat? = GpStringFormat.typographic) -> CGSize {
        guard !text.isEmpty else {
            // Height of an empty line, so an empty annotation still has a sensible box.
            let probe = measure(" ", font: font, format: format)
            return CGSize(width: 0, height: probe.height)
        }
        var layout = CGpRectF(X: 0, Y: 0, Width: 1_000_000, Height: 1_000_000)
        var box = CGpRectF(X: 0, Y: 0, Width: 0, Height: 0)
        let chars = Array(text.utf16)
        chars.withUnsafeBufferPointer {
            _ = GdipMeasureString(handle, $0.baseAddress, INT($0.count), font.handle, &layout, format?.handle, &box, nil, nil)
        }
        return CGSize(width: CGFloat(box.Width), height: CGFloat(box.Height))
    }
}
