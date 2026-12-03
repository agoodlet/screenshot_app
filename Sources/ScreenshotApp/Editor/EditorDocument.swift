import AppKit
import Combine
import SwiftUI

/// The editor's state: the screenshot, the committed annotations, the in-progress
/// draft, tool settings, and undo. One instance per editor window.
@MainActor
final class EditorDocument: ObservableObject {
    let image: CGImage
    /// Pixels per point of the display the image came from.
    let scale: CGFloat
    let renderer: AnnotationRenderer
    let undoManager = UndoManager()

    /// Committed annotations, bottom to top. Only `commit` changes this in an undoable way.
    @Published private(set) var annotations: [Annotation] = []
    /// The shape being dragged out right now (not yet in `annotations`, not undoable).
    @Published var draft: Annotation?
    /// The selected annotation (outline + handles on screen). Kept across tool changes.
    /// Selecting copies its colour / width / font size into the toolbar.
    @Published var selectedID: UUID? {
        didSet {
            guard selectedID != oldValue else { return }
            styleBurst = nil
            syncToolbarToSelection()
        }
    }

    @Published var tool: Tool = .arrow
    /// Toolbar settings. Changing one while something is selected also restyles the selection.
    @Published var color: Color = .red { didSet { applyStyleToSelection(.color) } }
    /// Stroke width in POINTS; converted to pixels when a shape is created.
    @Published var strokeWidth: CGFloat = 4 { didSet { applyStyleToSelection(.lineWidth) } }
    /// Font size in POINTS.
    @Published var fontSize: CGFloat = 20 { didSet { applyStyleToSelection(.fontSize) } }
    /// Set when the text tool is clicked (or a text annotation double-clicked); the view
    /// shows a sheet asking for the text. Clearing it also ends an in-place edit.
    @Published var pendingTextLocation: CGPoint? { didSet { if pendingTextLocation == nil { editingTextID = nil } } }
    /// Non-nil while the sheet is editing an existing text annotation instead of adding one.
    @Published private(set) var editingTextID: UUID?
    /// Text typed into the "Add text" sheet. Lives here rather than in a SwiftUI @State
    /// because the Command Line Tools toolchain lacks the SwiftUI macro plugin @State needs.
    @Published var textInput = ""
    /// True between the first onChanged and onEnded of the canvas drag gesture.
    var isPointerDown = false

    /// What the current mouse drag is doing.
    private enum DragMode {
        case idle
        case draw                                              // dragging out a new shape (draft)
        case move(UUID)                                        // moving an existing annotation
        case resize(UUID, Annotation.Handle, original: Annotation)
        case ignore                                            // double-click that opened the text sheet
    }
    private var dragMode: DragMode = .idle
    private var dragStart: CGPoint?
    /// Snapshot at mouse-down for move/resize: the live preview is computed from it, and
    /// it becomes the undo target when the drag ends.
    private var annotationsBeforeMove: [Annotation]?
    /// On-screen points per image pixel at mouse-down (the view's zoom-to-fit), so click
    /// tolerances can be expressed in screen points.
    private var dragViewScale: CGFloat = 1

    private enum StyleProperty: String { case color = "Colour", lineWidth = "Line Width", fontSize = "Font Size" }
    /// Coalesces a burst of toolbar changes (dragging the width slider, scrubbing the
    /// colour wheel) on one annotation into ONE undo step.
    private var styleBurst: (id: UUID, property: StyleProperty, until: Date)?
    private var isSyncingToolbar = false
    private var undoObservers: [NSObjectProtocol] = []

    var pixelSize: CGSize { CGSize(width: image.width, height: image.height) }
    var canUndo: Bool { undoManager.canUndo }
    var canRedo: Bool { undoManager.canRedo }

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
        self.renderer = AnnotationRenderer(baseImage: image, scale: scale)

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

    // MARK: Undo

    /// Replace the annotation list and register the inverse with the undo manager.
    /// Because the inverse is *also* a commit, undoing registers a redo automatically.
    func commit(_ newValue: [Annotation], previous: [Annotation]? = nil, actionName: String) {
        let old = previous ?? annotations
        styleBurst = nil
        annotations = newValue
        undoManager.registerUndo(withTarget: self) { doc in
            MainActor.assumeIsolated {
                doc.commit(old, actionName: actionName)
                if let id = doc.selectedID, !doc.annotations.contains(where: { $0.id == id }) { doc.selectedID = nil }
            }
        }
        undoManager.setActionName(actionName)
    }

    func undo() { if undoManager.canUndo { undoManager.undo() } }
    func redo() { if undoManager.canRedo { undoManager.redo() } }

    // MARK: Pointer input (all points in IMAGE PIXELS, top-left origin)

    private var currentColor: CGColor { NSColor(color).usingColorSpace(.sRGB)?.cgColor ?? NSColor.red.cgColor }
    private var lineWidthPixels: CGFloat { strokeWidth * scale }
    /// Screen points -> image pixels at the current zoom.
    private func pixels(_ points: CGFloat) -> CGFloat { points / max(dragViewScale, 0.01) }

    var selectedAnnotation: Annotation? {
        guard let id = selectedID else { return nil }
        return annotations.first { $0.id == id }
    }
    var selectedIsText: Bool {
        if case .text = selectedAnnotation?.shape { return true }
        return false
    }

    /// Topmost annotation under `p` (the last one drawn wins, so you grab what you see).
    private func topmostAnnotation(at p: CGPoint) -> Annotation? {
        annotations.last { $0.hitTest(p, tolerance: pixels(6), fillsAreSolid: tool == .select) }
    }

    private func grabsSelectionFrame(_ selected: Annotation, at p: CGPoint) -> Bool {
        selected.bounds.insetBy(dx: -pixels(4), dy: -pixels(4)).contains(p)
    }

    /// - viewScale: on-screen points per image pixel (for tolerances).
    /// - clickCount: from the mouse-down NSEvent; 2 = double-click.
    func dragBegan(at p: CGPoint, viewScale: CGFloat, clickCount: Int) {
        dragStart = p
        dragViewScale = viewScale
        draft = nil
        annotationsBeforeMove = nil
        dragMode = .idle

        let hit = topmostAnnotation(at: p)

        // Double-click a text annotation (any tool): reopen the sheet prefilled.
        if clickCount >= 2, let hit, case let .text(string, _, _) = hit.shape {
            selectedID = hit.id
            editingTextID = hit.id
            textInput = string
            pendingTextLocation = p
            dragMode = .ignore
            return
        }

        let selected = selectedAnnotation

        // 1. A handle of the current selection -> resize.
        if let selected, let handle = selected.handle(at: p, radius: pixels(7)) {
            annotationsBeforeMove = annotations
            dragMode = .resize(selected.id, handle, original: selected)
            return
        }
        // 2. The selection itself -> move.
        if let selected, hit?.id == selected.id {
            annotationsBeforeMove = annotations
            dragMode = .move(selected.id)
            return
        }
        // 3. Select tool: grab whatever is under the pointer; inside the selection's frame
        //    also grabs it (so an empty rectangle can be dragged by its middle); empty
        //    canvas deselects.
        if tool == .select {
            if let hit {
                selectedID = hit.id
                annotationsBeforeMove = annotations
                dragMode = .move(hit.id)
            } else if let selected, grabsSelectionFrame(selected, at: p) {
                annotationsBeforeMove = annotations
                dragMode = .move(selected.id)
            } else {
                selectedID = nil
            }
            return
        }
        // 4. Drawing tools: nothing hit but inside the selection's frame -> move it.
        if hit == nil, let selected, grabsSelectionFrame(selected, at: p) {
            annotationsBeforeMove = annotations
            dragMode = .move(selected.id)
            return
        }
        // 5. Otherwise start a new shape. A plain click (no drag) is resolved in dragEnded:
        //    on an annotation it selects it, on empty canvas it deselects.
        dragMode = .draw
        switch tool {
        case .arrow:
            draft = Annotation(shape: .arrow(start: p, end: p), color: currentColor, lineWidth: lineWidthPixels)
        case .rectangle:
            draft = Annotation(shape: .rectangle(CGRect(origin: p, size: .zero)), color: currentColor, lineWidth: lineWidthPixels)
        case .highlight:
            draft = Annotation(shape: .highlight(CGRect(origin: p, size: .zero)), color: currentColor, lineWidth: lineWidthPixels)
        case .blur:
            draft = Annotation(shape: .blur(CGRect(origin: p, size: .zero)), color: currentColor, lineWidth: lineWidthPixels)
        case .pen:
            draft = Annotation(shape: .pen([p]), color: currentColor, lineWidth: lineWidthPixels)
        case .text, .select:
            break // text is placed on mouse up
        }
    }

    func dragChanged(to p: CGPoint) {
        guard let start = dragStart else { return }
        switch dragMode {
        case .idle, .ignore:
            return
        case let .move(id):
            guard let before = annotationsBeforeMove else { return }
            // Live, non-undoable preview; the undo step is registered once in dragEnded.
            annotations = before.map { $0.id == id ? $0.offsetBy(dx: p.x - start.x, dy: p.y - start.y) : $0 }
        case let .resize(id, handle, original):
            guard let before = annotationsBeforeMove else { return }
            let resized = original.resized(handle, to: p)
            annotations = before.map { $0.id == id ? resized : $0 }
        case .draw:
            switch tool {
            case .arrow:
                draft?.shape = .arrow(start: start, end: p)
            case .rectangle:
                draft?.shape = .rectangle(CGRect(corner: start, p))
            case .highlight:
                draft?.shape = .highlight(CGRect(corner: start, p))
            case .blur:
                draft?.shape = .blur(CGRect(corner: start, p))
            case .pen:
                if case var .pen(points) = draft?.shape, let last = points.last, last.distance(to: p) >= 1 {
                    points.append(p)
                    draft?.shape = .pen(points)
                }
            case .text, .select:
                break
            }
        }
    }

    func dragEnded(at p: CGPoint) {
        dragChanged(to: p)
        let mode = dragMode
        let before = annotationsBeforeMove
        let moved = dragStart.map { $0.distance(to: p) } ?? 0
        let isClick = moved < pixels(3)
        defer { dragStart = nil; draft = nil; annotationsBeforeMove = nil; dragMode = .idle }

        switch mode {
        case .idle, .ignore:
            return

        case .move, .resize:
            guard let before else { return }
            var isResize = false
            if case .resize = mode { isResize = true }
            if moved > 0.5 {
                commit(annotations, previous: before, actionName: isResize ? "Resize" : "Move")
                return
            }
            // A click, not a drag: drop the (tiny) preview, then let the click re-target:
            // another annotation on top -> select it; the selection's empty interior -> deselect.
            annotations = before
            if isResize { return }
            if let hit = topmostAnnotation(at: p), hit.id != selectedID {
                selectedID = hit.id
            } else if let selected = selectedAnnotation,
                      !selected.hitTest(p, tolerance: pixels(6), fillsAreSolid: tool == .select) {
                selectedID = nil
            }

        case .draw:
            if isClick {
                if let hit = topmostAnnotation(at: p) { selectedID = hit.id; return }
                if selectedID != nil { selectedID = nil; return } // first click on empty canvas only deselects
                if tool == .text { pendingTextLocation = p; return }
                if tool != .pen { return } // a click with the pen still leaves a dot
            }
            selectedID = nil
            if tool == .text { pendingTextLocation = p; return }
            guard let draft, !isDegenerate(draft) else { return }
            commit(annotations + [draft], actionName: tool.title)
        }
    }

    func addText(_ string: String) {
        let editingID = editingTextID
        defer { pendingTextLocation = nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Editing an existing annotation: same id, origin, size and colour; new string.
        if let editingID {
            guard let index = annotations.firstIndex(where: { $0.id == editingID }),
                  case let .text(old, origin, size) = annotations[index].shape, old != trimmed
            else { return }
            var updated = annotations
            updated[index].shape = .text(trimmed, origin: origin, fontSize: size)
            commit(updated, actionName: "Edit Text")
            return
        }

        guard let location = pendingTextLocation else { return }
        let size = fontSize * scale
        // Click point = vertical centre of the first line, which feels natural.
        let origin = CGPoint(x: location.x, y: location.y - size * 0.6)
        let annotation = Annotation(shape: .text(trimmed, origin: origin, fontSize: size), color: currentColor, lineWidth: lineWidthPixels)
        commit(annotations + [annotation], actionName: "Text")
    }

    // MARK: Toolbar <-> selection

    /// Show the selected annotation's own colour / width / size in the toolbar.
    private func syncToolbarToSelection() {
        guard let a = selectedAnnotation else { return }
        isSyncingToolbar = true
        defer { isSyncingToolbar = false }
        if case .blur = a.shape {} else { color = Color(cgColor: a.color) }
        switch a.shape {
        case .arrow, .rectangle, .pen: strokeWidth = min(max(a.lineWidth / scale, 1), 20)
        case let .text(_, _, size): fontSize = min(max(size / scale, 8), 96)
        case .highlight, .blur: break
        }
    }

    /// Apply a toolbar change to the selection, as an undoable edit. Continuous changes
    /// to the same property of the same annotation within 1 s share one undo step: the
    /// first registers undo (back to the state before the burst), the rest just update.
    private func applyStyleToSelection(_ property: StyleProperty) {
        guard !isSyncingToolbar, let id = selectedID,
              let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        var a = annotations[index]
        switch property {
        case .color:
            if case .blur = a.shape { return } // pixellate has no colour
            let c = currentColor
            guard a.color != c else { return }
            a.color = c
        case .lineWidth:
            switch a.shape {
            case .arrow, .rectangle, .pen: break
            case .text, .highlight, .blur: return // width doesn't affect these
            }
            let w = lineWidthPixels
            guard abs(a.lineWidth - w) > 0.01 else { return }
            a.lineWidth = w
        case .fontSize:
            guard case let .text(string, origin, size) = a.shape else { return }
            let n = fontSize * scale
            guard abs(n - size) > 0.01 else { return }
            a.shape = .text(string, origin: origin, fontSize: n)
        }
        var updated = annotations
        updated[index] = a
        let now = Date()
        if let burst = styleBurst, burst.id == id, burst.property == property, now < burst.until {
            annotations = updated
        } else {
            commit(updated, actionName: property.rawValue)
        }
        styleBurst = (id, property, now.addingTimeInterval(1))
    }

    func deleteSelected() {
        guard let id = selectedID else { return }
        selectedID = nil
        commit(annotations.filter { $0.id != id }, actionName: "Delete")
    }

    private func isDegenerate(_ annotation: Annotation) -> Bool {
        switch annotation.shape {
        case let .arrow(start, end): return start.distance(to: end) < 3
        case let .rectangle(r), let .highlight(r), let .blur(r): return r.width < 3 || r.height < 3
        case .pen, .text: return false
        }
    }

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
        renderer.draw(in: ctx, annotations: annotations, selectedID: nil, viewScale: 1)
        return ctx.makeImage()
    }
}
