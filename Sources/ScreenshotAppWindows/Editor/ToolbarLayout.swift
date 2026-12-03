import Foundation
import ScreenshotCore

/// Everything clickable in the editor toolbar.
enum ToolbarItem: Hashable {
    case tool(Tool)
    case swatch(Int)
    case colorWell
    case widthSlider
    case fontSizeDown
    case fontSizeUp
    case undo
    case redo
    case delete
    case copy
    case save

    var tooltip: String? {
        switch self {
        case let .tool(tool): return "\(tool.title) (\(tool.rawValue.uppercased()))"
        case .swatch: return nil
        case .colorWell: return "Colour"
        case .widthSlider: return "Stroke width"
        case .fontSizeDown: return "Smaller text"
        case .fontSizeUp: return "Larger text"
        case .undo: return "Undo (Ctrl+Z)"
        case .redo: return "Redo (Ctrl+Y)"
        case .delete: return "Delete selected (Del)"
        case .copy: return "Copy to clipboard (Ctrl+C)"
        case .save: return "Save as PNG (Ctrl+S)"
        }
    }
}

/// Toolbar geometry in DIPs (1/96 inch), laid out like the Mac toolbar: tools,
/// colours, stroke width or text size, then (right-aligned) undo/redo/delete and
/// copy/save.
struct ToolbarLayout {
    static let height: CGFloat = 44
    static let toolSegmentWidth: CGFloat = 28
    static let swatchSize: CGFloat = 16
    static let swatchSpacing: CGFloat = 4
    static let groupGap: CGFloat = 12
    static let sliderWidth: CGFloat = 96

    private(set) var frames: [(item: ToolbarItem, rect: CGRect)] = []
    /// The segmented tool picker's outline.
    private(set) var segmentFrame = CGRect.zero
    /// Stroke-width icon (slider mode) or "Size N" label (text mode).
    private(set) var widthLabelFrame = CGRect.zero
    /// x positions of the thin vertical dividers.
    private(set) var dividers: [CGFloat] = []
    let showsFontSize: Bool
    /// Width at which nothing overlaps.
    private(set) var naturalWidth: CGFloat = 0

    init(width: CGFloat, showsFontSize: Bool) {
        self.showsFontSize = showsFontSize
        let midY = Self.height / 2
        func centred(_ x: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: x, y: (midY - h / 2).rounded(), width: w, height: h)
        }

        var x = Self.groupGap
        let segmentHeight: CGFloat = 26
        segmentFrame = centred(x, Self.toolSegmentWidth * CGFloat(Tool.allCases.count), segmentHeight)
        for tool in Tool.allCases {
            frames.append((.tool(tool), centred(x, Self.toolSegmentWidth, segmentHeight)))
            x += Self.toolSegmentWidth
        }

        x += Self.groupGap
        dividers.append(x)
        x += 1 + Self.groupGap

        for index in RGBAColor.swatches.indices {
            frames.append((.swatch(index), centred(x, Self.swatchSize, Self.swatchSize)))
            x += Self.swatchSize + Self.swatchSpacing
        }
        x += 4
        frames.append((.colorWell, centred(x, 28, 20)))
        x += 28 + Self.groupGap

        if showsFontSize {
            widthLabelFrame = centred(x, 58, 20)
            x += 58 + 4
            frames.append((.fontSizeDown, centred(x, 24, 22)))
            frames.append((.fontSizeUp, centred(x + 24, 24, 22)))
            x += 48
        } else {
            widthLabelFrame = centred(x, 16, 16)
            x += 16 + 6
            frames.append((.widthSlider, centred(x, Self.sliderWidth, 22)))
            x += Self.sliderWidth
        }
        // Both variants take the same room so the right-hand group doesn't jump.
        let leftWidth = max(x, Self.groupGap + segmentFrame.width + 2 * Self.groupGap + 1
            + CGFloat(RGBAColor.swatches.count) * (Self.swatchSize + Self.swatchSpacing) + 4 + 28 + Self.groupGap + 16 + 6 + Self.sliderWidth)

        // Right-hand group, laid out from the right edge.
        let buttonWidth: CGFloat = 28, labelledWidth: CGFloat = 68, buttonHeight: CGFloat = 26
        let rightWidth = 3 * buttonWidth + 2 * 4 + 2 * Self.groupGap + 1 + 2 * labelledWidth + 8 + Self.groupGap
        naturalWidth = leftWidth + Self.groupGap + rightWidth
        var r = max(width, naturalWidth) - Self.groupGap
        r -= labelledWidth
        frames.append((.save, centred(r, labelledWidth, buttonHeight)))
        r -= 8 + labelledWidth
        frames.append((.copy, centred(r, labelledWidth, buttonHeight)))
        r -= Self.groupGap + 1
        dividers.append(r)
        r -= Self.groupGap + buttonWidth
        frames.append((.delete, centred(r, buttonWidth, buttonHeight)))
        r -= 4 + buttonWidth
        frames.append((.redo, centred(r, buttonWidth, buttonHeight)))
        r -= 4 + buttonWidth
        frames.append((.undo, centred(r, buttonWidth, buttonHeight)))
    }

    func frame(of item: ToolbarItem) -> CGRect? {
        frames.first { $0.item == item }?.rect
    }

    func item(at p: CGPoint) -> ToolbarItem? {
        // Slightly generous hit areas for the small swatches.
        frames.first { $0.rect.insetBy(dx: -2, dy: -4).contains(p) }?.item
    }

    /// Slider value for a pointer x position.
    static func sliderValue(at x: CGFloat, in rect: CGRect, range: ClosedRange<CGFloat>) -> CGFloat {
        let inset: CGFloat = 8
        let t = min(max((x - rect.minX - inset) / max(rect.width - 2 * inset, 1), 0), 1)
        return range.lowerBound + t * (range.upperBound - range.lowerBound)
    }

    /// Thumb centre x for a slider value.
    static func sliderThumbX(value: CGFloat, in rect: CGRect, range: ClosedRange<CGFloat>) -> CGFloat {
        let inset: CGFloat = 8
        let t = (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound)
        return rect.minX + inset + t * (rect.width - 2 * inset)
    }
}
