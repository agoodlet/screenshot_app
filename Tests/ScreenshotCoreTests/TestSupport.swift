import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import ScreenshotCore

/// Deterministic stand-in for a platform text measurer: 0.6 em per character, 1.2 em line.
func fakeMeasure(_ string: String, _ fontSize: CGFloat) -> CGSize {
    CGSize(width: CGFloat(string.count) * fontSize * 0.6, height: fontSize * 1.2)
}

final class TestClock {
    var date = Date(timeIntervalSince1970: 1_000_000)
    func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
}

func makeModel(scale: CGFloat = 1, clock: TestClock = TestClock()) -> (EditorModel, UndoStack) {
    let undo = UndoStack()
    let model = EditorModel(pixelSize: CGSize(width: 800, height: 600), scale: scale, undo: undo, measure: fakeMeasure)
    model.now = { clock.date }
    return (model, undo)
}

extension EditorModel {
    /// A full press-drag-release at zoom 1.
    func drag(from a: CGPoint, to b: CGPoint, clickCount: Int = 1) {
        dragBegan(at: a, viewScale: 1, clickCount: clickCount)
        dragChanged(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2))
        dragEnded(at: b)
    }

    func click(at p: CGPoint, clickCount: Int = 1) {
        dragBegan(at: p, viewScale: 1, clickCount: clickCount)
        dragEnded(at: p)
    }
}
