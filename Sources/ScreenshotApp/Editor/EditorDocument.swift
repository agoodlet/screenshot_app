import AppKit
import Combine
import ScreenshotCore
import SwiftUI

/// SwiftUI-facing wrapper around the shared `EditorModel` (ScreenshotCore), which
/// holds the annotations, selection, tool settings and pointer logic. This class adds
/// what is Mac-specific: the screenshot as a CGImage, the Core Graphics renderer,
/// Foundation's UndoManager (so Edit › Undo works) and SwiftUI bindings.
/// One instance per editor window.
@MainActor
final class EditorDocument: ObservableObject {
    let image: CGImage
    /// Pixels per point of the display the image came from.
    let scale: CGFloat
    let renderer: AnnotationRenderer
    let undoManager: UndoManager
    let model: EditorModel

    let objectWillChange = ObservableObjectPublisher()
    private var undoObservers: [NSObjectProtocol] = []

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
        self.renderer = AnnotationRenderer(baseImage: image, scale: scale)
        let undoManager = UndoManager()
        self.undoManager = undoManager
        self.model = EditorModel(pixelSize: CGSize(width: image.width, height: image.height),
                                 scale: scale,
                                 undo: FoundationUndoRegistrar(undoManager),
                                 color: RGBAColor(Color.red),
                                 measure: AnnotationRenderer.textSize)
        // The model announces changes the way @Published does (before they happen).
        model.onWillChange = { [weak self] in
            MainActor.assumeIsolated { self?.objectWillChange.send() }
        }

        // Undo/redo can be triggered from the Edit menu (responder chain) as well as
        // the toolbar. Refresh the toolbar buttons whenever the undo stack changes.
        let names: [Notification.Name] = [.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange, .NSUndoManagerDidCloseUndoGroup]
        for name in names {
            let token = NotificationCenter.default.addObserver(forName: name, object: undoManager, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.objectWillChange.send() }
            }
            undoObservers.append(token)
        }
    }

    deinit {
        undoObservers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: State (forwarded to the shared model)

    var pixelSize: CGSize { model.pixelSize }
    var annotations: [Annotation] { model.annotations }
    var draft: Annotation? { model.draft }
    var selectedID: UUID? {
        get { model.selectedID }
        set { model.selectedID = newValue }
    }
    var tool: Tool {
        get { model.tool }
        set { model.tool = newValue }
    }
    /// Toolbar colour. Changing it while something is selected also restyles the selection.
    var color: Color {
        get { Color(cgColor: model.color.cgColor) }
        set { model.color = RGBAColor(newValue) }
    }
    /// Stroke width in POINTS; converted to pixels when a shape is created.
    var strokeWidth: CGFloat {
        get { model.strokeWidth }
        set { model.strokeWidth = newValue }
    }
    /// Font size in POINTS.
    var fontSize: CGFloat {
        get { model.fontSize }
        set { model.fontSize = newValue }
    }
    /// Set when the text tool is clicked (or a text annotation double-clicked); the view
    /// shows a sheet asking for the text. Clearing it also ends an in-place edit.
    var pendingTextLocation: CGPoint? {
        get { model.pendingTextLocation }
        set { model.pendingTextLocation = newValue }
    }
    /// Non-nil while the sheet is editing an existing text annotation instead of adding one.
    var editingTextID: UUID? { model.editingTextID }
    /// Text typed into the "Add text" sheet. Lives here rather than in a SwiftUI @State
    /// because the Command Line Tools toolchain lacks the SwiftUI macro plugin @State needs.
    var textInput: String {
        get { model.textInput }
        set { model.textInput = newValue }
    }
    /// True between the first onChanged and onEnded of the canvas drag gesture.
    var isPointerDown: Bool {
        get { model.isPointerDown }
        set { model.isPointerDown = newValue }
    }

    var canUndo: Bool { undoManager.canUndo }
    var canRedo: Bool { undoManager.canRedo }
    var selectedAnnotation: Annotation? { model.selectedAnnotation }
    var selectedIsText: Bool { model.selectedIsText }

    // MARK: Actions

    func undo() { model.undo() }
    func redo() { model.redo() }

    /// - viewScale: on-screen points per image pixel (for tolerances).
    /// - clickCount: from the mouse-down NSEvent; 2 = double-click.
    func dragBegan(at p: CGPoint, viewScale: CGFloat, clickCount: Int) {
        model.dragBegan(at: p, viewScale: viewScale, clickCount: clickCount)
    }
    func dragChanged(to p: CGPoint) { model.dragChanged(to: p) }
    func dragEnded(at p: CGPoint) { model.dragEnded(at: p) }
    func addText(_ string: String) { model.addText(string) }
    func deleteSelected() { model.deleteSelected() }

    // MARK: Export

    /// Flatten screenshot + annotations into a new CGImage at full pixel resolution.
    func renderFinalImage() -> CGImage? {
        let width = image.width, height = image.height
        let preferred = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: preferred, bitmapInfo: bitmapInfo)
            ?? CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: bitmapInfo)
        else { return nil }

        // Bitmap contexts are y-up; flip to the renderer's y-down convention.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        renderer.draw(in: ctx, annotations: model.annotations, selectedID: nil, viewScale: 1)
        return ctx.makeImage()
    }
}

/// Adapts Foundation's UndoManager to the core's UndoRegistrar, so undo steps land
/// on the same manager the window hands to the responder chain.
final class FoundationUndoRegistrar: UndoRegistrar {
    private let manager: UndoManager

    init(_ manager: UndoManager) {
        self.manager = manager
    }

    var canUndo: Bool { MainActor.assumeIsolated { manager.canUndo } }
    var canRedo: Bool { MainActor.assumeIsolated { manager.canRedo } }

    func registerUndo(named actionName: String, _ handler: @escaping () -> Void) {
        let step = UndoStep(run: handler)
        MainActor.assumeIsolated {
            manager.registerUndo(withTarget: self) { _ in step.run() }
            manager.setActionName(actionName)
        }
    }

    func undo() { MainActor.assumeIsolated { manager.undo() } }
    func redo() { MainActor.assumeIsolated { manager.redo() } }
}

/// The model's undo closure. Only ever created and run on the main thread (editor
/// windows), which UndoManager's Sendable-typed handler can't know.
private struct UndoStep: @unchecked Sendable {
    let run: () -> Void
}

extension RGBAColor {
    /// sRGB components of a SwiftUI colour, resolved for the current appearance.
    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        self.init(red: Double(ns.redComponent), green: Double(ns.greenComponent),
                  blue: Double(ns.blueComponent), alpha: Double(ns.alphaComponent))
    }

    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }
}
