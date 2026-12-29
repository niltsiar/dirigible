import Foundation

/// The words of one transcription in the frames of their audio files, in the order of the
/// concatenated file spans of the job (decision 0065 D4). The list position gives the number, so
/// a word has no number field.
public struct FileWords: Hashable, Sendable {
    /// One word: its file, its file frame range, and its text.
    public struct Word: Hashable, Sendable {
        public let file: FileID
        public let range: Range<Frames>
        public let text: String

        /// Nil for an empty range: a word of no frame drops out of a cut (decision 0055).
        public init?(file: FileID, range: Range<Frames>, text: String) {
            guard !range.isEmpty else { return nil }
            self.file = file
            self.range = range
            self.text = text
        }
    }

    public let words: [Word]
    /// The file ranges that the job read. The words replace the old words there (decision 0065 D4).
    public let read: [FileID: [Range<Frames>]]

    public init(_ words: [Word], read: [FileID: [Range<Frames>]]) {
        self.words = words
        self.read = read
    }
}

/// The transcripts that one job wrote. A transcript gets a new file name with each change of its words
/// (decision 0055), so a transcript that changed since, or that took a freed ID, is not one of them.
public struct JobTranscripts: Hashable, Sendable {
    var files: Set<TranscriptFileName> = []

    public init() {}
}

extension Session {
    /// True when a transcript that is not of `job` has a word with its midpoint in `read`, or in the part of
    /// `read` that a file of `derived` plays. A transcript that did not load has no known word.
    package func hasOtherWords(
        in read: [FileID: [Range<Frames>]],
        derived: [(source: FileID, derived: FileID, span: Range<Frames>)] = [], job: JobTranscripts
    ) -> Bool {
        let ranges = rootRanges(of: read, derived: derived)
        for transcript in transcripts.values where !job.files.contains(transcript.file) {
            for (file, words) in transcript.words ?? [:] {
                for range in ranges[file] ?? [] where !words.anchors(midpointIn: range).isEmpty { return true }
            }
        }
        return false
    }

    /// `addTranscript(_:name:derived:replace:job:)` with `replace` on, for a transcription that is no part of a
    /// longer job.
    @discardableResult
    public mutating func addTranscript(
        _ words: FileWords, name: String, derived: [(source: FileID, derived: FileID, span: Range<Frames>)]
    ) throws(SessionError) -> (id: TranscriptID?, kept: Int, skipped: Int, dropped: [String]) {
        var job = JobTranscripts()
        return try addTranscript(words, name: name, derived: derived, replace: true, job: &job)
    }

    /// Adds the transcript `name` of `words` (decision 0065 D4). Word n of the list gets number n.
    /// A word of a file that is not in the pool is skipped and uses up its number. A word of a
    /// rendered file goes to the root of its chain, in root frames (decision 0057 D11). Each entry
    /// of `derived` whose derived file is in the pool and has no origin, in list order, gives that
    /// file the new words of `span` of the source with the numbers of their source words, as
    /// `addDerivedFile` copies words. The words replace the old words of the audio that the job read
    /// (`storeTranscript`): in the transcripts of `job`, and with `replace` in the others too. `job` gets
    /// the new transcript, and the new file names of its transcripts that lost words. No kept word changes
    /// nothing and gives no ID. A word that breaks a rule of the import (`checkWords`) throws and changes
    /// nothing.
    @discardableResult
    public mutating func addTranscript(
        _ words: FileWords, name: String,
        derived: [(source: FileID, derived: FileID, span: Range<Frames>)], replace: Bool,
        job: inout JobTranscripts
    ) throws(SessionError) -> (id: TranscriptID?, kept: Int, skipped: Int, dropped: [String]) {
        try Self.checkText(name)
        var added: [FileID: [Anchor]] = [:]
        var skipped = 0
        for (index, word) in words.words.enumerated() {
            guard files[word.file] != nil else {
                skipped += 1
                continue
            }
            let root = self.root(of: word.file)
            let range = (word.range.lowerBound + root.offset)..<(word.range.upperBound + root.offset)
            added[root.file, default: []].append(Anchor(number: index + 1, range: range, text: word.text))
        }
        guard !added.isEmpty else { return (nil, 0, skipped, []) }
        try checkWords(added.mapValues(Anchors.init))
        let read = rootRanges(of: words.read, derived: derived)
        // The IDs come before the edit, because a transcript that loses words gets a new file name.
        let written = Set(transcripts.values.filter { job.files.contains($0.file) }.map(\.id))
        let (id, dropped) = try storeTranscript(
            added, name: name, replacing: read, derived: derived, replace: replace, job: written)
        job.files = Set(written.union([id]).compactMap { transcripts[$0]?.file })
        return (id, words.words.count - skipped, skipped, dropped)
    }

    /// The ranges of `read` in the frames of their root files, and for each file of `derived` the part of
    /// them that it plays, in its own frames. Each list is sorted, with no overlap and no empty range.
    private func rootRanges(
        of read: [FileID: [Range<Frames>]],
        derived: [(source: FileID, derived: FileID, span: Range<Frames>)]
    ) -> [FileID: [Range<Frames>]] {
        var ranges: [FileID: [Range<Frames>]] = [:]
        for (file, parts) in read where files[file] != nil {
            let root = self.root(of: file)
            for part in parts {
                ranges[root.file, default: []].append((part.lowerBound + root.offset)..<(part.upperBound + root.offset))
            }
        }
        for entry in derived {
            let root = self.root(of: entry.source)
            let span = (entry.span.lowerBound + root.offset)..<(entry.span.upperBound + root.offset)
            for range in ranges[root.file] ?? [] {
                let part = range.clamped(to: span)
                ranges[entry.derived, default: []].append(
                    (part.lowerBound - span.lowerBound)..<(part.upperBound - span.lowerBound))
            }
        }
        return ranges.mapValues { Self.merged($0) }
    }

    /// The ranges of each root file that the clips of the tracks play, in root frames, sorted and with no
    /// overlap.
    func playedRanges() -> [FileID: [Range<Frames>]] {
        var ranges: [FileID: [Range<Frames>]] = [:]
        for track in tracks {
            for clip in track.clips {
                let root = self.root(of: clip.file)
                let start = clip.offset + root.offset
                ranges[root.file, default: []].append(start..<(start + clip.length))
            }
        }
        return ranges.mapValues { Self.merged($0) }
    }

    /// True when one of `ranges`, sorted and with no overlap, holds `frame`.
    static func holds(_ ranges: [Range<Frames>], _ frame: Frames) -> Bool {
        var (low, high) = (0, ranges.count)
        while low < high {
            let middle = (low + high) / 2
            if ranges[middle].upperBound <= frame { low = middle + 1 } else { high = middle }
        }
        return low < ranges.count && ranges[low].contains(frame)
    }
}
