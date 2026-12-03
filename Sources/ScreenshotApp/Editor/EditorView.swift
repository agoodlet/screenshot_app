import AppKit
import SwiftUI

/// Toolbar + zoom-to-fit canvas. All drawing is delegated to AnnotationRenderer.
struct EditorView: View {
    @ObservedObject var doc: EditorDocument
    var onCopy: () -> Void
    var onSave: () -> Void

    private let swatches: [Color] = [.red, .orange, .yellow, .green, .blue, .purple, .black, .white]

    var body: some View {
        VStack(spacing: 0) {
            toolbar
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            Divider()
            GeometryReader { geo in
                let fit = fitScale(for: geo.size)
                let canvasSize = CGSize(width: doc.pixelSize.width * fit, height: doc.pixelSize.height * fit)
                ScrollView([.horizontal, .vertical]) {
                    canvas(fit: fit)
                        .frame(width: canvasSize.width, height: canvasSize.height)
                        .shadow(radius: 4)
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                }
            }
            .background(Color(nsColor: .underPageBackgroundColor))
        }
        .sheet(isPresented: Binding(get: { doc.pendingTextLocation != nil },
                                    set: { if !$0 { doc.pendingTextLocation = nil } })) {
            textSheet
        }
    }

    // MARK: Canvas

    private func canvas(fit: CGFloat) -> some View {
        Canvas { context, _ in
            // Drop down to Core Graphics so the exact same renderer serves screen and export.
            context.withCGContext { cg in
                cg.scaleBy(x: fit, y: fit) // image pixels -> view points
                var all = doc.annotations
                if let draft = doc.draft { all.append(draft) }
                doc.renderer.draw(in: cg, annotations: all, selectedID: doc.selectedID, viewScale: fit)
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    if !doc.isPointerDown {
                        doc.isPointerDown = true
                        doc.dragBegan(at: toImage(value.startLocation, fit: fit), viewScale: fit, clickCount: Self.currentClickCount())
                    }
                    doc.dragChanged(to: toImage(value.location, fit: fit))
                }
                .onEnded { value in
                    doc.dragEnded(at: toImage(value.location, fit: fit))
                    doc.isPointerDown = false
                }
        )
    }

    /// SwiftUI's DragGesture doesn't report click counts, so read them from the AppKit
    /// event being handled (the mouse-down that started the gesture).
    private static func currentClickCount() -> Int {
        guard let event = NSApp.currentEvent,
              [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type) else { return 1 }
        return event.clickCount
    }

    private func toImage(_ p: CGPoint, fit: CGFloat) -> CGPoint {
        CGPoint(x: p.x / fit, y: p.y / fit)
    }

    /// View points per image pixel. Never larger than the image's natural size
    /// (1 / scale, i.e. 1:1 with the screen it came from); smaller if the window is smaller.
    private func fitScale(for container: CGSize) -> CGFloat {
        let natural = 1 / max(doc.scale, 1)
        let margin: CGFloat = 32
        let w = max(container.width - margin, 50) / doc.pixelSize.width
        let h = max(container.height - margin, 50) / doc.pixelSize.height
        return max(min(natural, w, h), 0.01)
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 12) {
            Picker("Tool", selection: $doc.tool) {
                ForEach(Tool.allCases) { tool in
                    Image(systemName: tool.symbol)
                        .help("\(tool.title) (\(tool.rawValue.uppercased()))")
                        .tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Divider().frame(height: 20)

            HStack(spacing: 4) {
                ForEach(Array(swatches.enumerated()), id: \.offset) { _, swatch in
                    Circle()
                        .fill(swatch)
                        .overlay(Circle().stroke(Color.primary.opacity(0.3), lineWidth: 1))
                        .frame(width: 16, height: 16)
                        .onTapGesture { doc.color = swatch }
                }
                ColorPicker("Colour", selection: $doc.color, supportsOpacity: false)
                    .labelsHidden()
            }

            if doc.tool == .text || doc.selectedIsText {
                Stepper("Size \(Int(doc.fontSize))", value: $doc.fontSize, in: 8...96, step: 2)
                    .fixedSize()
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "lineweight")
                    Slider(value: $doc.strokeWidth, in: 1...20)
                        .frame(width: 90)
                }
                .help("Stroke width")
            }

            Spacer(minLength: 8)

            Button { doc.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!doc.canUndo)
                .help("Undo (⌘Z)")
            Button { doc.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!doc.canRedo)
                .help("Redo (⇧⌘Z)")
            Button { doc.deleteSelected() } label: { Image(systemName: "trash") }
                .disabled(doc.selectedID == nil)
                .help("Delete selected (⌫)")

            Divider().frame(height: 20)

            Button(action: onCopy) { Label("Copy", systemImage: "doc.on.doc") }
                .help("Copy to clipboard (⌘C)")
            Button(action: onSave) { Label("Save", systemImage: "square.and.arrow.down") }
                .help("Save as PNG (⌘S)")
        }
    }

    // MARK: Text entry

    private var textSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(doc.editingTextID == nil ? "Add text" : "Edit text").font(.headline)
            TextField("Text", text: $doc.textInput)
                .frame(width: 320)
                .onSubmit(commitText)
            HStack {
                Spacer()
                Button("Cancel") {
                    doc.textInput = ""
                    doc.pendingTextLocation = nil
                }
                .keyboardShortcut(.cancelAction)
                Button(doc.editingTextID == nil ? "Add" : "Save", action: commitText)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }

    private func commitText() {
        doc.addText(doc.textInput)
        doc.textInput = ""
    }
}
