import AppKit
import DirigibleCore
import DirigibleTimeline

/// The build queue of the Transcript pane (P13). At most one build runs, and the last build is of
/// the newest revision: a revision that arrives during a build waits and replaces an older
/// waiting one.
struct TranscriptBuilds {
    /// The input of one build.
    struct Request {
        let session: Session
        let notices: [String]
        let revision: Int
    }

    private var running = false
    private var waiting: Request?

    /// The revision that waits for the running build, if any.
    var waitingRevision: Int? { waiting?.revision }

    /// A new `request`. Returns it when the pane must start it now. Else it waits.
    mutating func submit(_ request: Request) -> Request? {
        guard running else {
            running = true
            return request
        }
        waiting = request
        return nil
    }

    /// The running build of `revision` ended. Returns the waiting request when its revision is
    /// newer, so the pane drops the result and builds it. Returns nil when the pane applies the
    /// result.
    mutating func finish(revision: Int) -> Request? {
        running = false
        defer { waiting = nil }
        guard let next = waiting, next.revision != revision else { return nil }
        running = true
        return next
    }
}

extension TranscriptTextView {
    /// A value built off the main actor for the session revision `revision`.
    struct Built {
        let revision: Int
        let shown: Shown
        let attributed: NSAttributedString
        /// The part that differs from the shown value of `revision`, or nil for the whole text.
        let change: (revision: Int, change: Change)?
        /// True with words on two tracks or more.
        let hasOthers: Bool
    }

    /// The part of a new text that differs from the old one, from the start of a line. All before it and after it has
    /// the same characters and the same attributes.
    struct Change: Sendable {
        /// The ranges in the old and in the new storage.
        let old: NSRange
        let new: NSRange
        /// The longest new part, in UTF-16 units.
        static let limit = 5_000

        /// Nil with other notices, and for a new part over the limit.
        init?(from old: Shown, to new: Shown) {
            guard old.notices == new.notices else { return nil }
            let (before, after) = (Array(old.text.string.utf16), Array(new.text.string.utf16))
            var start = zip(before, after).prefix { $0 == $1 }.count
            var end = zip(before.reversed(), after.reversed()).prefix { $0 == $1 }.count
            // The attributes come from the headers, the reply labels, and the reply lines, which have an indent.
            for ranges in [\TranscriptText.headers.ranges, \.backchannels.labels, \.backchannels.lines] {
                let (left, right) = (old.text[keyPath: ranges], new.text[keyPath: ranges])
                let same = zip(left, right).prefix { $0 == $1 }.count
                for range in [left.dropFirst(same).first, right.dropFirst(same).first].compactMap({ $0 }) {
                    start = min(start, range.lowerBound)
                }
                let fromEnd = { (range: Range<Int>, count: Int) in count - range.upperBound..<count - range.lowerBound }
                let sameAtEnd = zip(left.reversed(), right.reversed()).prefix {
                    fromEnd($0, before.count) == fromEnd($1, after.count)
                }.count
                if let range = left.dropLast(sameAtEnd).last { end = min(end, before.count - range.upperBound) }
                if let range = right.dropLast(sameAtEnd).last { end = min(end, after.count - range.upperBound) }
            }
            let lineBreak = UInt16(UInt8(ascii: "\n"))
            while start > 0, after[start - 1] != lineBreak { start -= 1 }
            end = min(end, min(before.count, after.count) - start)
            while end > 0, end < after.count, after[after.count - end - 1] != lineBreak { end -= 1 }
            guard after.count - start - end <= Self.limit else { return nil }
            let first = new.noticeLength + start
            self.old = NSRange(location: first, length: before.count - start - end)
            self.new = NSRange(location: first, length: after.count - start - end)
        }
    }
}

extension [TranscriptText.Header] {
    fileprivate var ranges: [Range<Int>] { map(\.range) }
}

extension [TranscriptText.Backchannel] {
    fileprivate var labels: [Range<Int>] { map(\.label) }
    fileprivate var lines: [Range<Int>] { map(\.line) }
}
