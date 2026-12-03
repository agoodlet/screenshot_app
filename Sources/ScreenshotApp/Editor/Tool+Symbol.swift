import ScreenshotCore

extension Tool {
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
