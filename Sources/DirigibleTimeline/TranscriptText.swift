import DirigibleCore
import Foundation

/// The text of the transcript pane (run transcript-1, landing 2). Every range is in UTF-16 units
/// of `string`, so the pane reads it as an `NSRange`.
public struct TranscriptText: Equatable, Sendable {
    /// A paragraph header "<track name> · h:mm:ss".
    public struct Header: Equatable, Sendable {
        public let range: Range<Int>
    }

    /// A line "<track name> · h:mm:ss: <text>" for a short reply inside the speech of another track.
    public struct Backchannel: Equatable, Sendable {
        /// The track name and the time.
        public let label: Range<Int>
        /// The label and the words.
        public let line: Range<Int>
    }

    /// One shown word or cue, and its range in the text.
    public struct Unit: Equatable, Sendable {
        public let occurrence: WordOccurrence
        public let track: TrackID
        public let frames: Range<Frames>
        public let text: Range<Int>
    }

    public let string: String
    public let headers: [Header]
    public let backchannels: [Backchannel]
    /// In text order.
    public let units: [Unit]
    /// Indexes into `units` in start order, and the largest end among the units up to each one.
    private let startOrder: [Int]
    private let latestEnd: [Frames]
    /// The line of each unit, counted from 0: two units are on one line when the numbers are equal.
    let lines: [Int]
    /// The turn of each unit, counted from 0. All lines of one turn have one number.
    let speeches: [Int]

    public init(session: Session) {
        let names = Dictionary(uniqueKeysWithValues: session.tracks.map { ($0.id, $0.name) })
        var text = Builder()
        var headers: [Header] = []
        var backchannels: [Backchannel] = []
        var units: [Unit] = []
        var lines: [Int] = []
        var speeches: [Int] = []

        func label(_ word: SpokenWord) -> String {
            let seconds = max(0, word.range.lowerBound.count) / session.sampleRate
            let time = String(format: "%ld:%02ld:%02ld", seconds / 3600, seconds / 60 % 60, seconds % 60)
            return "\(names[word.track, default: word.track.rawValue]) · \(time)"
        }
        func add(_ line: Line) {
            let number = (lines.last ?? -1) + 1
            for (index, word) in line.words.enumerated() {
                lines.append(number)
                speeches.append(line.turn)
                if index > 0 { text.append(" ") }
                units.append(
                    Unit(
                        occurrence: word.occurrence, track: word.track, frames: word.range,
                        text: text.append(word.text)))
            }
        }

        for line in Self.lines(of: session.words(), rate: session.sampleRate) {
            switch line.form {
            case .header:
                headers.append(Header(range: text.append(label(line.words[0]))))
                text.append("\n")
                add(line)
            case .goesOn:
                add(line)
            case .reply:
                let range = text.append(label(line.words[0]))
                text.append(": ")
                add(line)
                backchannels.append(Backchannel(label: range, line: range.lowerBound..<text.offset))
            }
            text.append("\n")
        }

        let startOrder = units.indices.sorted { units[$0].frames.lowerBound < units[$1].frames.lowerBound }
        var latest = Frames.zero
        string = text.string
        self.headers = headers
        self.backchannels = backchannels
        self.units = units
        self.lines = lines
        self.speeches = speeches
        self.startOrder = startOrder
        latestEnd = startOrder.map {
            latest = max(latest, units[$0].frames.upperBound)
            return latest
        }
    }

    /// The units whose frames hold `frame`, in text order. The start frame is in a unit and the end
    /// frame is not.
    public func units(at frame: Frames) -> [Unit] {
        var (low, high) = (0, startOrder.count)
        while low < high {
            let middle = (low + high) / 2
            if units[startOrder[middle]].frames.lowerBound <= frame { low = middle + 1 } else { high = middle }
        }
        var found: [Int] = []
        var index = low - 1
        while index >= 0, latestEnd[index] > frame {
            if units[startOrder[index]].frames.upperBound > frame { found.append(startOrder[index]) }
            index -= 1
        }
        return found.sorted().map { units[$0] }
    }
}

extension TranscriptText {
    private struct Builder {
        var string = ""
        var offset = 0

        @discardableResult
        mutating func append(_ piece: String) -> Range<Int> {
            let range = offset..<offset + piece.utf16.count
            string += piece
            offset = range.upperBound
            return range
        }
    }

    /// The words of one track up to a sentence mark, a pause, or 300 characters.
    private struct Sentence {
        /// The speech of one track with no pause of 1.5 s, counted from 0.
        let turn: Int
        /// True after a pause, so the sentence does not join the one before it.
        let startsLine: Bool
        var words: [SpokenWord]
        /// The characters of the words and the spaces.
        var size: Int
    }

    private struct Line {
        enum Form { case header, goesOn, reply }

        let form: Form
        let turn: Int
        var words: [SpokenWord]
    }

    /// The sentences of all tracks in the order of their first words, and the end of each turn. A new turn starts after
    /// a pause of 1.5 s on the track, and after a turn of another track in a shorter pause. A new sentence also starts
    /// after a pause of 0.7 s in which a word of another track starts.
    private static func sentences(of words: [SpokenWord], rate: Int) -> (sentences: [Sentence], turnEnds: [Frames]) {
        var sentences: [Sentence] = []
        var turnEnds: [Frames] = []
        /// The place of the last sentence and of the last word of each track.
        var last: [TrackID: (sentence: Int, word: Int)] = [:]
        var latestEnd = Frames.zero
        for (index, word) in words.enumerated() {
            let start = word.range.lowerBound
            var (isNewTurn, startsLine, isNew) = (true, true, true)
            if let own = last[word.track] {
                let end = turnEnds[sentences[own.sentence].turn]
                let between = words[(own.word + 1)..<index]
                isNewTurn =
                    TextLimits.isPause(start - end, sampleRate: rate)
                    || (latestEnd <= start && between.first.map { $0.range.lowerBound >= end } == true
                        && holdsTurn(between, rate: rate))
                startsLine =
                    isNewTurn || (!between.isEmpty && TextLimits.isShortPause(start - end, sampleRate: rate))
                isNew =
                    startsLine
                    || TextLimits.sentence.stops(
                        after: words[own.word].text, size: sentences[own.sentence].size, gap: start - end,
                        sampleRate: rate)
            }
            if isNewTurn { turnEnds.append(word.range.upperBound) }
            var place = last[word.track]?.sentence ?? 0
            let turn = isNewTurn ? turnEnds.count - 1 : sentences[place].turn
            if isNew {
                place = sentences.count
                sentences.append(Sentence(turn: turn, startsLine: startsLine, words: [word], size: word.text.count))
            } else {
                sentences[place].words.append(word)
                sentences[place].size += 1 + word.text.count
            }
            last[word.track] = (place, index)
            turnEnds[turn] = max(turnEnds[turn], word.range.upperBound)
            latestEnd = max(latestEnd, word.range.upperBound)
        }
        return (sentences, turnEnds)
    }

    /// True when one track speaks for 1 s or more in `words` with no word of another track between.
    private static func holdsTurn(_ words: ArraySlice<SpokenWord>, rate: Int) -> Bool {
        var run: (track: TrackID, start: Frames, end: Frames)?
        for word in words {
            if let open = run, open.track == word.track {
                run = (open.track, open.start, max(open.end, word.range.upperBound))
            } else {
                run = (word.track, word.range.lowerBound, word.range.upperBound)
            }
            if let run, (run.end - run.start).count >= rate { return true }
        }
        return false
    }

    /// The sentences as lines. Neighbour sentences of one turn join. Under 1 s, they are a reply when they start
    /// inside a turn of another track that has a header. The turn of the last header goes on after a reply with no
    /// header, until its speech has the size of a paragraph.
    private static func lines(of words: [SpokenWord], rate: Int) -> [Line] {
        let (sentences, turnEnds) = Self.sentences(of: words, rate: rate)
        var lines: [Line] = []
        /// The end of the last turn with a header, for each track.
        var heard: [TrackID: Frames] = [:]
        /// The turn of the last header, its characters since that header, and its last word.
        var (speaker, size, lastText) = (-1, 0, "")
        var first = 0
        while first < sentences.count {
            let turn = sentences[first].turn
            let next =
                sentences[(first + 1)...].firstIndex { $0.turn != turn || $0.startsLine } ?? sentences.count
            let block = sentences[first..<next]
            first = next
            let spoken = block.flatMap(\.words)
            let (track, start) = (spoken[0].track, spoken[0].range.lowerBound)
            let end = spoken.reduce(start) { max($0, $1.range.upperBound) }
            if turn != speaker, (end - start).count < rate,
                heard.contains(where: { $0.key != track && $0.value > start })
            {
                lines.append(Line(form: .reply, turn: turn, words: spoken))
                continue
            }
            var form = turn == speaker ? Line.Form.goesOn : .header
            speaker = turn
            heard[track] = max(heard[track, default: .zero], turnEnds[turn])
            for (index, sentence) in block.enumerated() {
                if form == .goesOn,
                    TextLimits.paragraph.stops(after: lastText, size: size, gap: .zero, sampleRate: rate)
                {
                    form = .header
                }
                if form == .header || index == 0 {
                    lines.append(Line(form: form, turn: turn, words: sentence.words))
                } else {
                    lines[lines.count - 1].words += sentence.words
                }
                size = form == .header ? sentence.size : size + 1 + sentence.size
                lastText = sentence.words[sentence.words.count - 1].text
                form = .goesOn
            }
        }
        return lines
    }
}
