/// What `EditorModel` needs from an undo system. macOS backs it with Foundation's
/// `UndoManager` (so Edit › Undo and the responder chain keep working); other
/// platforms use `UndoStack`.
///
/// Contract (the same as `UndoManager`): a handler registered while an undo is
/// running becomes a redo step; one registered while a redo is running becomes an
/// undo step again; any other registration is a fresh undo step and clears redo.
public protocol UndoRegistrar: AnyObject {
    var canUndo: Bool { get }
    var canRedo: Bool { get }
    func registerUndo(named actionName: String, _ handler: @escaping () -> Void)
    func undo()
    func redo()
}

/// Minimal undo/redo stack with `UndoManager`'s registration semantics, for
/// platforms where Foundation's `UndoManager` isn't implemented.
public final class UndoStack: UndoRegistrar {
    public struct Step {
        public let actionName: String
        let handler: () -> Void
    }

    private enum Phase { case idle, undoing, redoing }

    public private(set) var undoSteps: [Step] = []
    public private(set) var redoSteps: [Step] = []
    private var phase = Phase.idle
    /// Called after every change to either stack (e.g. to refresh toolbar buttons).
    public var onChange: (() -> Void)?

    public init() {}

    public var canUndo: Bool { !undoSteps.isEmpty }
    public var canRedo: Bool { !redoSteps.isEmpty }
    public var undoActionName: String? { undoSteps.last?.actionName }
    public var redoActionName: String? { redoSteps.last?.actionName }

    public func registerUndo(named actionName: String, _ handler: @escaping () -> Void) {
        let step = Step(actionName: actionName, handler: handler)
        switch phase {
        case .undoing:
            redoSteps.append(step)
        case .redoing:
            undoSteps.append(step)
        case .idle:
            undoSteps.append(step)
            redoSteps.removeAll()
        }
        onChange?()
    }

    public func undo() {
        guard phase == .idle, let step = undoSteps.popLast() else { return }
        phase = .undoing
        step.handler()
        phase = .idle
        onChange?()
    }

    public func redo() {
        guard phase == .idle, let step = redoSteps.popLast() else { return }
        phase = .redoing
        step.handler()
        phase = .idle
        onChange?()
    }

    public func removeAll() {
        undoSteps.removeAll()
        redoSteps.removeAll()
        onChange?()
    }
}
