import Foundation
import Testing

@testable import DirigibleCore

/// `session` saved in a new package, with `old` replaced by `new` once in the file of transcript
/// `id`, then opened.
func openEdited(_ session: Session, replacing old: String, with new: String, in id: Int = 1) throws -> Session {
    let package = TestTemp.root.appending(path: "Transcript-\(UUID())/E.dirigible")
    defer { try? FileManager.default.removeItem(at: package.deletingLastPathComponent()) }
    try session.write(to: package)
    let name = try #require(session.transcripts[TranscriptID(id)]?.file)
    let url = package.appending(path: "Transcripts/\(name).xml")
    let text = try String(contentsOf: url, encoding: .utf8)
    #expect(text.contains(old), "the fixture holds \(old)")
    try Data(text.replacing(old, with: new, maxReplacements: 1).utf8).write(to: url)
    return try Session(contentsOf: package)
}

/// A 48 kHz session with the mono tracks "host" and "guest" and the files "h" and "g" of 1 000 000
/// frames each, and no clip.
func transcriptSession() throws -> Session {
    var session = Session(sampleRate: 48_000)
    for (track, file) in [("host", "h"), ("guest", "g")] {
        try session.addTrack(TrackID(track), name: track, layout: .mono)
        try session.addFile(AudioFile(id: FileID(file), path: "\(file).wav", layout: .mono, length: 1_000_000))
    }
    return session
}

/// True when `check` holds, and false when it does not, when it throws, or when the task is cancelled first, as at a time
/// limit. A regex does not stop at a cancel, so `check` runs on a thread of its own, which the test leaves.
func holdsBeforeCancel(_ check: @escaping @Sendable () throws -> Bool) async -> Bool {
    let (results, continuation) = AsyncStream.makeStream(of: Bool.self)
    Thread.detachNewThread { continuation.yield((try? check()) ?? false) }
    return await results.first { _ in true } ?? false
}

extension Session {
    /// Adds the anchors `words` (number, file frames, text) in `file` to transcript `transcript`,
    /// with no check: the store as an import leaves it.
    mutating func addWords(_ words: [(Int, Range<Frames>, String)], file: FileID, transcript: Int = 1) {
        let id = TranscriptID(transcript)
        var stored = transcripts[id] ?? Transcript(id: id, name: "t\(transcript)", words: [:])
        let added = words.map { Anchor(number: $0.0, range: $0.1, text: $0.2) }
        var all = stored.words ?? [:]
        all[file] = Anchors((all[file]?.all ?? []) + added)
        stored.words = all
        transcripts[id] = stored
    }

    /// The session after a save to a new package and an open (decision 0055: the words go in
    /// `Transcripts/`).
    func reopened() throws -> Session {
        let package = TestTemp.root.appending(path: "Transcript-\(UUID())/E.dirigible")
        defer { try? FileManager.default.removeItem(at: package.deletingLastPathComponent()) }
        try write(to: package)
        return try Session(contentsOf: package)
    }

    /// The word numbers under `clip`, in timeline order.
    func numbers(under clip: ClipID) -> [Int] {
        words().filter { $0.occurrence.clip == clip }.map(\.occurrence.word.number)
    }

    /// The shown occurrences of the word numbers `numbers` of transcript `transcript` on `track`.
    func occurrences(_ numbers: [Int], on track: TrackID = "host", transcript: Int = 1) -> [WordOccurrence] {
        words(on: [track]).map(\.occurrence).filter {
            $0.word.transcript.number == transcript && numbers.contains($0.word.number)
        }
    }
}
