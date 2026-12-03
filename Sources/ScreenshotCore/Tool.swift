/// Editor tools. The raw value doubles as the single-key shortcut.
public enum Tool: String, CaseIterable, Identifiable {
    case select = "v"
    case arrow = "a"
    case rectangle = "r"
    case pen = "p"
    case text = "t"
    case highlight = "h"
    case blur = "b"

    public var id: String { rawValue }

    public var title: String {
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
}
