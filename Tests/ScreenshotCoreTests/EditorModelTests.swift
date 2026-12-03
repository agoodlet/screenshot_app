#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
import ScreenshotCore

final class EditorModelTests: XCTestCase {
    func testDrawArrowAndUndoRedo() {
        let (model, undo) = makeModel()
        model.tool = .arrow
        model.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 100, y: 100))
        XCTAssertEqual(model.annotations.count, 1)
        XCTAssertNil(model.draft)
        XCTAssertEqual(undo.undoActionName, "Arrow")
        model.undo()
        XCTAssertEqual(model.annotations.count, 0)
        XCTAssertTrue(model.canRedo)
        model.redo()
        XCTAssertEqual(model.annotations.count, 1)
        XCTAssertTrue(model.canUndo)
        XCTAssertFalse(model.canRedo)
    }

    func testDraftIsLiveDuringDrag() {
        let (model, _) = makeModel()
        model.tool = .rectangle
        model.dragBegan(at: CGPoint(x: 10, y: 10), viewScale: 1, clickCount: 1)
        model.dragChanged(to: CGPoint(x: 50, y: 60))
        XCTAssertEqual(model.draft?.shape, .rectangle(CGRect(x: 10, y: 10, width: 40, height: 50)))
        XCTAssertTrue(model.annotations.isEmpty)
        model.dragEnded(at: CGPoint(x: 50, y: 60))
        XCTAssertEqual(model.annotations.first?.shape, .rectangle(CGRect(x: 10, y: 10, width: 40, height: 50)))
    }

    func testStrokeWidthIsScaledToPixels() {
        let (model, _) = makeModel(scale: 2)
        model.strokeWidth = 5
        model.tool = .pen
        model.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 40, y: 40))
        XCTAssertEqual(model.annotations.first?.lineWidth, 10)
    }

    func testDegenerateShapesAreDropped() {
        let (model, undo) = makeModel()
        model.tool = .rectangle
        model.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 11, y: 50))
        XCTAssertTrue(model.annotations.isEmpty)
        XCTAssertFalse(undo.canUndo)
    }

    func testPenClickLeavesADot() {
        let (model, _) = makeModel()
        model.tool = .pen
        model.click(at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(model.annotations.first?.shape, .pen([CGPoint(x: 10, y: 10)]))
    }

    func testClickSelectsInAnyToolThenMoveIsOneUndoStep() {
        let (model, undo) = makeModel()
        model.tool = .rectangle
        model.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 200))
        let id = model.annotations[0].id

        // Click on the outline with the rectangle tool: selects instead of drawing.
        model.click(at: CGPoint(x: 100, y: 150))
        XCTAssertEqual(model.selectedID, id)
        XCTAssertEqual(model.annotations.count, 1)

        // Drag the selection by its middle (inside its frame) -> move.
        model.drag(from: CGPoint(x: 150, y: 150), to: CGPoint(x: 160, y: 170))
        XCTAssertEqual(model.annotations[0].shape, .rectangle(CGRect(x: 110, y: 120, width: 100, height: 100)))
        XCTAssertEqual(undo.undoActionName, "Move")
        model.undo()
        XCTAssertEqual(model.annotations[0].shape, .rectangle(CGRect(x: 100, y: 100, width: 100, height: 100)))
        XCTAssertEqual(model.selectedID, id, "undoing a move keeps the selection")
    }

    func testResizeViaHandle() {
        let (model, undo) = makeModel()
        model.tool = .select
        model.tool = .rectangle
        model.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 200))
        model.click(at: CGPoint(x: 100, y: 150))
        model.drag(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 300, y: 250))
        XCTAssertEqual(model.annotations[0].shape, .rectangle(CGRect(x: 100, y: 100, width: 200, height: 150)))
        XCTAssertEqual(undo.undoActionName, "Resize")
    }

    func testClickOnEmptyCanvasFirstDeselects() {
        let (model, _) = makeModel()
        model.tool = .text
        model.tool = .rectangle
        model.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 200))
        model.click(at: CGPoint(x: 100, y: 150))
        XCTAssertNotNil(model.selectedID)
        model.tool = .text
        model.click(at: CGPoint(x: 500, y: 500))
        XCTAssertNil(model.selectedID)
        XCTAssertNil(model.pendingTextLocation, "the first click only deselects")
        model.click(at: CGPoint(x: 500, y: 500))
        XCTAssertEqual(model.pendingTextLocation, CGPoint(x: 500, y: 500))
    }

    func testSelectToolDeselectsOnEmptyCanvas() {
        let (model, _) = makeModel()
        model.tool = .arrow
        model.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 100, y: 10))
        model.tool = .select
        model.click(at: CGPoint(x: 50, y: 10))
        XCTAssertNotNil(model.selectedID)
        model.click(at: CGPoint(x: 400, y: 400))
        XCTAssertNil(model.selectedID)
    }

    func testAddAndEditText() {
        let (model, undo) = makeModel(scale: 2)
        model.tool = .text
        model.fontSize = 20
        model.click(at: CGPoint(x: 100, y: 100))
        XCTAssertEqual(model.pendingTextLocation, CGPoint(x: 100, y: 100))
        model.addText("  Hello  ")
        XCTAssertNil(model.pendingTextLocation)
        guard case let .text(string, origin, size) = model.annotations.first?.shape else { return XCTFail("no text") }
        XCTAssertEqual(string, "Hello")
        XCTAssertEqual(size, 40)
        XCTAssertEqual(origin, CGPoint(x: 100, y: 100 - 40 * 0.6))

        // Double-click (any tool) reopens it prefilled, then saving edits in place.
        model.tool = .arrow
        let inside = CGPoint(x: origin.x + 5, y: origin.y + 5)
        model.dragBegan(at: inside, viewScale: 1, clickCount: 2)
        model.dragEnded(at: inside)
        XCTAssertEqual(model.textInput, "Hello")
        XCTAssertEqual(model.editingTextID, model.annotations[0].id)
        XCTAssertNotNil(model.pendingTextLocation)
        model.addText("Bye")
        XCTAssertEqual(model.annotations.count, 1)
        guard case let .text(edited, editedOrigin, _) = model.annotations[0].shape else { return XCTFail("no text") }
        XCTAssertEqual(edited, "Bye")
        XCTAssertEqual(editedOrigin, origin)
        XCTAssertEqual(undo.undoActionName, "Edit Text")
        XCTAssertNil(model.editingTextID)
    }

    func testCancellingTextLeavesNothing() {
        let (model, undo) = makeModel()
        model.tool = .text
        model.click(at: CGPoint(x: 100, y: 100))
        model.textInput = ""
        model.pendingTextLocation = nil
        XCTAssertTrue(model.annotations.isEmpty)
        XCTAssertFalse(undo.canUndo)
        model.click(at: CGPoint(x: 100, y: 100))
        model.addText("   ")
        XCTAssertTrue(model.annotations.isEmpty)
    }

    func testSelectingSyncsToolbar() {
        let (model, _) = makeModel(scale: 2)
        model.strokeWidth = 8
        model.color = RGBAColor.swatches[4]
        model.tool = .arrow
        model.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 200, y: 10))
        model.strokeWidth = 2
        model.color = .black
        model.tool = .select
        model.click(at: CGPoint(x: 100, y: 10))
        XCTAssertEqual(model.strokeWidth, 8)
        XCTAssertEqual(model.color, RGBAColor.swatches[4])
    }

    func testRestyleBurstIsOneUndoStep() {
        let clock = TestClock()
        let (model, undo) = makeModel(clock: clock)
        model.tool = .arrow
        model.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 200, y: 10))
        model.tool = .select
        model.click(at: CGPoint(x: 100, y: 10))
        let stepsBefore = undo.undoSteps.count

        // Dragging the width slider: many changes, each within 1 s of the last.
        for w in stride(from: 5.0, through: 12.0, by: 1.0) {
            model.strokeWidth = CGFloat(w)
            clock.advance(0.2)
        }
        XCTAssertEqual(undo.undoSteps.count, stepsBefore + 1)
        XCTAssertEqual(undo.undoActionName, "Line Width")
        XCTAssertEqual(model.annotations[0].lineWidth, 12)

        // After a pause, a new change is a new step.
        clock.advance(2)
        model.strokeWidth = 3
        XCTAssertEqual(undo.undoSteps.count, stepsBefore + 2)

        // A different property starts its own step even within the window.
        model.color = .black
        XCTAssertEqual(undo.undoSteps.count, stepsBefore + 3)
        XCTAssertEqual(undo.undoActionName, "Colour")

        model.undo() // colour
        model.undo() // width 3
        XCTAssertEqual(model.annotations[0].lineWidth, 12)
        model.undo() // whole burst
        XCTAssertEqual(model.annotations[0].lineWidth, 4)
    }

    func testPixellateIgnoresColourAndWidth() {
        let (model, undo) = makeModel()
        model.tool = .blur
        model.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 100, y: 100))
        model.tool = .select
        model.click(at: CGPoint(x: 50, y: 50))
        let steps = undo.undoSteps.count
        model.color = .black
        model.strokeWidth = 15
        XCTAssertEqual(undo.undoSteps.count, steps)
    }

    func testDeleteSelectedAndUndoClearsStaleSelection() {
        let (model, _) = makeModel()
        model.tool = .arrow
        model.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 200, y: 10))
        model.tool = .select
        model.click(at: CGPoint(x: 100, y: 10))
        model.deleteSelected()
        XCTAssertTrue(model.annotations.isEmpty)
        XCTAssertNil(model.selectedID)
        model.undo()
        XCTAssertEqual(model.annotations.count, 1)
        // Select it, then undo its creation: the selection must not dangle.
        model.click(at: CGPoint(x: 100, y: 10))
        XCTAssertNotNil(model.selectedID)
        model.undo() // undoes the arrow's creation
        XCTAssertTrue(model.annotations.isEmpty)
        XCTAssertNil(model.selectedID)
    }

    func testHighlightIsNotGrabbedByDrawingTools() {
        let (model, _) = makeModel()
        model.tool = .highlight
        model.drag(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 300, y: 300))
        model.tool = .arrow
        model.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 200))
        XCTAssertEqual(model.annotations.count, 2, "an arrow can be drawn on top of a highlight")
    }

    func testWillChangeFiresBeforeChanges() {
        let (model, _) = makeModel()
        var seen: [Int] = []
        model.onWillChange = { seen.append(model.annotations.count) }
        model.tool = .arrow
        model.drag(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 200, y: 10))
        XCTAssertFalse(seen.isEmpty)
        XCTAssertEqual(seen.last, 1, "the last notification comes before the draft is cleared")
        XCTAssertTrue(seen.contains(0))
    }
}

final class UndoStackTests: XCTestCase {
    func testRegistrationSemantics() {
        let stack = UndoStack()
        var value = 0
        func set(_ v: Int) {
            let old = value
            value = v
            stack.registerUndo(named: "Set") { set(old) }
        }
        set(1); set(2)
        XCTAssertEqual(stack.undoSteps.count, 2)
        stack.undo()
        XCTAssertEqual(value, 1)
        XCTAssertEqual(stack.redoSteps.count, 1)
        stack.redo()
        XCTAssertEqual(value, 2)
        XCTAssertEqual(stack.undoSteps.count, 2)
        stack.undo(); stack.undo()
        XCTAssertEqual(value, 0)
        XCTAssertFalse(stack.canUndo)
        set(5)
        XCTAssertFalse(stack.canRedo, "a new action clears redo")
    }
}
