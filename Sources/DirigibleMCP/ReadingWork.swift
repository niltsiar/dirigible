import DirigibleAudio
import DirigibleCore

/// The list and the swap of `dirigible reading` and its tools (decision 0090): the one owner of their texts.
package enum ReadingWork {
    package typealias Edit = @Sendable (inout Session) throws(SessionError) -> [String]

    /// The words of the help and of the tools.
    package static let words =
        "A passage is a part of a track that was recorded more than once. A reading is a recording of the same words "
        + "that the session keeps. One reading of each passage plays."

    /// Plays the reading `number`. Gives the lines that say what plays and what moved.
    package static func use(_ number: Int, of passage: String, keepingTime: Bool) -> Edit {
        { session throws(SessionError) in
            let use = try session.useReading(number, of: PassageID(passage), keepingTime: keepingTime)
            let rate = session.sampleRate
            var lines = ["Reading \(number) of passage \"\(passage)\" plays now."]
            if use.moved == .zero {
                lines.append("No other audio moved.")
            } else {
                let side = use.moved > .zero ? "right" : "left"
                lines.append("The later audio of all tracks moved \(time(use.moved, rate)) to the \(side).")
            }
            if use.coveredAtStart > .zero {
                lines.append(
                    "At the start, \(time(use.coveredAtStart, rate)) of the reading do not play: the clip before it, or "
                        + "the start of the session, covers them.")
            }
            if use.coveredAtEnd > .zero {
                lines.append(
                    "At the end, \(time(use.coveredAtEnd, rate)) of the reading do not play: the next clip covers them."
                )
            }
            return lines
        }
    }

    /// A use ripples when it moves the later audio, so a split take refuses only that use (decision 0037). A use
    /// that the session refuses gives its own error.
    package static func moves(_ number: Int, of passage: String, keepingTime: Bool) -> RippleNeed {
        RippleNeed { session in
            var copy = session
            let use = try? copy.useReading(number, of: PassageID(passage), keepingTime: keepingTime)
            return use.map { $0.moved != .zero } ?? false
        }
    }

    package static func remove(_ number: Int, of passage: String) -> Edit {
        { session throws(SessionError) in
            try session.removeReading(number, of: PassageID(passage))
            return []
        }
    }

    /// The text of `reading list`: a `passage` line with each track that has a clip of it, then a `reading` line
    /// for each of its readings; `No readings.` with no passage.
    package static func list(_ session: Session) -> String {
        guard !session.passages.isEmpty else { return "No readings." }
        return session.passages.flatMap { passage -> [String] in
            let parts = session.passageParts(passage.id)
            let places = parts.map { "track \($0.track) from \($0.range.lowerBound) to \($0.range.upperBound)" }
            let readings = passage.readings.map { reading -> String in
                let plays = reading.number == passage.playing
                // An edit can change the length of the reading that plays, and the list keeps the old one.
                let length = plays && parts.count == 1 ? parts[0].length : reading.length
                return "reading \(reading.number) length \(length)\(plays ? " plays" : "")"
            }
            return ["passage \(passage.id) \(places.joined(separator: " "))"] + readings
        }.joined(separator: "\n")
    }

    /// `frames` of either sign as a time.
    private static func time(_ frames: Frames, _ sampleRate: Int) -> String {
        let milliseconds = TakeWork.milliseconds(abs(frames.count), sampleRate)
        return milliseconds == 0 ? "less than 1 ms" : "\(milliseconds) ms"
    }
}
