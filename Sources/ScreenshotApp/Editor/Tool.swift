/// Editor tools. The raw value doubles as the single-key shortcut.
enum Tool: String, CaseIterable, Identifiable {
    case select = "v"
    case arrow = "a"
    case rectangle = "r"
    case pen = "p"
    case text = "t"
    case highlight = "h"
    case blur = "b"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Select"
        case .arrow: return "Arrow"
        case .rectangle: return "Rectangle"
        case .pen: return "Pen"
        case .text: return "Text"
        case .highlight: return "Highlight"
        case .blur: return "Pixellate"
        }
    }

    /// SF Symbol name.
    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .pen: return "scribble"
        case .text: return "textformat"
        case .highlight: return "highlighter"
        case .blur: return "square.grid.3x3.fill"
        }
    }
}
