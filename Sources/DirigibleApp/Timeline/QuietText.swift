import AppKit

extension NSColor {
    /// The quiet text on the popover material. The system secondary color has under 4.5:1 there in both
    /// modes. In Dark Mode only the label color has more.
    static let popoverQuietText = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .labelColor : NSColor(white: 0, alpha: 0.62)
    }
}
