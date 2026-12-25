import AppKit

extension NSColor {
    /// The quiet text on the popover material. The system secondary color has under 4.5:1 there in both
    /// modes. In Dark Mode only the label color has more.
    static let popoverQuietText = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .labelColor : NSColor(white: 0, alpha: 0.62)
    }

    /// The quiet text on a header row. The system secondary color has under 4.5:1 on a light row and
    /// on a selected dark row.
    static let headerQuietText = NSColor(name: nil) { appearance in
        NSColor(white: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 1 : 0, alpha: 0.62)
    }
}
