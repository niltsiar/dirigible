import DirigibleCore
import Foundation

/// The words of a `TranscriptText` for the search of the pane (decision 0023). Case, accents, and marks at the
/// word edges do not count, as in `transcript words --match`.
public struct TranscriptSearch: Sendable {
    /// The UTF-8 bytes of the folded words, with a space between two words and a line break between two lines of
    /// the pane. A fold can change the length of a word, so an offset here is no offset in the pane.
    private let folded: [UInt8]
    /// The start in `folded` and the unit of each unit with a word, in text order.
    private let starts: [(offset: Int, unit: Int)]

    public init(_ text: TranscriptText) {
        let pane = text.string as NSString
        var folded: [UInt8] = []
        var starts: [(offset: Int, unit: Int)] = []
        for (index, unit) in text.units.enumerated() {
            let words = Session.searchWords(pane.substring(with: NSRange(unit.text)))
            guard !words.isEmpty else { continue }
            if let last = starts.last {
                folded.append(text.lines[last.unit] == text.lines[index] ? UInt8(ascii: " ") : UInt8(ascii: "\n"))
            }
            starts.append((folded.count, index))
            folded += words.joined(separator: " ").utf8
        }
        self.folded = folded
        self.starts = starts
    }

    /// The ranges of units that hold `query`, in text order. A match is a part of one word or of several words of one
    /// line, and a word is in one match only. A query with no word matches nothing.
    public func matches(_ query: String) -> [Range<Int>] {
        let needle = Array(Session.searchWords(query).joined(separator: " ").utf8)
        guard !needle.isEmpty else { return [] }
        var matches: [Range<Int>] = []
        // The hits come in order, so each place only moves on.
        var (first, last) = (0, 0)
        func unit(at offset: Int, from place: inout Int) -> Int {
            while place + 1 < starts.count, starts[place + 1].offset <= offset { place += 1 }
            return starts[place].unit
        }
        folded.withUnsafeBufferPointer { text in
            needle.withUnsafeBufferPointer { needle in
                var from = 0
                while let base = text.baseAddress,
                    let hit = memmem(base + from, text.count - from, needle.baseAddress, needle.count)
                {
                    let offset = base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
                    let start = unit(at: offset, from: &first)
                    let range = start..<(unit(at: offset + needle.count - 1, from: &last) + 1)
                    if (matches.last?.upperBound ?? 0) <= start { matches.append(range) }
                    from = offset + 1
                }
            }
        }
        return matches
    }
}
