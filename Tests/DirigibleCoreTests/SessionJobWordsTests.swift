import Foundation
import Testing

@testable import DirigibleCore

/// The words of one track of a job beside the other transcripts (decision 0065 D4; run transcribe-all, criterion C18).
struct SessionJobWordsTests {
    /// Adds `list` as the words of a track of `job`, which read `read` of `file`.
    @discardableResult
    func add(
        _ list: [(Range<Frames>, String)], read: [Range<Frames>], file: FileID = "h", replace: Bool = false,
        to session: inout Session, job: inout JobTranscripts
    ) throws -> (id: TranscriptID?, kept: Int, skipped: Int, dropped: [String]) {
        let words = try list.map { try #require(FileWords.Word(file: file, range: $0.0, text: $0.1)) }
        return try session.addTranscript(
            FileWords(words, read: [file: read]), name: "job", derived: [], replace: replace, job: &job)
    }

    /// A transcript file with one word, in seconds.
    func cue(_ start: Double, _ end: Double) throws -> TranscriptFile {
        try TranscriptFile(data: Data(#"{"words":[{"word":"cue","start":\#(start),"end":\#(end)}]}"#.utf8))
    }

    /// The cue goes from 288 000 to 412 800. Its midpoint is on `t2`, after the cut at 340 000, and it holds the
    /// midpoint of the new word on `t1`.
    @Test func aCueAcrossACutStaysWithTheNewWords() throws {
        var fixture = try TakeSession(tracks: 2)
        let file = try fixture.addTakeFile(take: 1, arm: 1, origin: 0, length: 500_000)
        try fixture.session.place(Clip(id: "A", file: file, start: 200_000, offset: 200_000, length: 140_000), on: "t1")
        try fixture.session.place(Clip(id: "B", file: file, start: 340_000, offset: 340_000, length: 160_000), on: "t2")
        let map = fixture.map
        var session = fixture.session
        let old = try session.importTranscript(try cue(6, 8.6), name: "old", track: "t2", at: 0, time: .take(1, map))
        let before = session.transcripts[old.id]
        #expect(before?.words?[file]?.all.map(\.range) == [288_000..<412_800])

        var job = JobTranscripts()
        let read: [Range<Frames>] = [200_000..<340_000]
        #expect(!session.hasOtherWords(in: [file: read], job: job))
        try add([(320_000..<330_000, "new")], read: read, file: file, to: &session, job: &job)

        #expect(session.transcripts[old.id] == before)
        #expect(session.words(on: ["t1"]).map(\.text) == ["new"])
    }

    @Test func aHiddenWordOfAnotherTranscriptStays() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "A", file: "h", start: 0, offset: 0, length: 200_000), on: "host")
        try session.place(Clip(id: "B", file: "h", start: 200_000, offset: 200_000, length: 100_000), on: "host")
        session.addWords([(1, 150_000..<160_000, "hidden")], file: "h")
        try session.trim("A", to: 0..<100_000)
        let before = session.transcripts[TranscriptID(1)]

        var job = JobTranscripts()
        try add([(50_000..<60_000, "new")], read: [0..<100_000, 200_000..<300_000], to: &session, job: &job)
        #expect(session.transcripts[TranscriptID(1)] == before)
        try session.trim("A", to: 0..<200_000)
        #expect(session.words().map(\.text) == ["new", "hidden"])
    }

    /// The host clip is trimmed after its track ended, and the guest plays the audio before and after it.
    @Test(arguments: [false, true])
    func aTrimmedTrackOfTheJobKeepsItsHiddenWords(replace: Bool) throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "A", file: "h", start: 100_000, offset: 100_000, length: 100_000), on: "host")
        try session.place(Clip(id: "B", file: "h", start: 0, offset: 0, length: 100_000), on: "guest")
        try session.place(Clip(id: "C", file: "h", start: 200_000, offset: 200_000, length: 100_000), on: "guest")
        var job = JobTranscripts()
        try add(
            [(105_000..<115_000, "one"), (150_000..<160_000, "two")], read: [100_000..<200_000], replace: replace,
            to: &session, job: &job)
        try session.trim("A", to: 100_000..<120_000)
        try add(
            [(50_000..<60_000, "three")], read: [0..<100_000, 200_000..<300_000], replace: replace, to: &session,
            job: &job)

        try session.trim("A", to: 100_000..<200_000)
        #expect(session.words(on: ["host"]).map(\.text) == ["one", "two"])
    }

    /// Both tracks play 0 ..< 100 000 of the file. The transcript of the host loses "one", so it has a new file name.
    @Test func theSecondReadOfOneClipReplacesTheWordsOfTheJob() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "A", file: "h", start: 0, offset: 0, length: 100_000), on: "host")
        try session.place(Clip(id: "B", file: "h", start: 500_000, offset: 500_000, length: 100_000), on: "host")
        try session.place(Clip(id: "C", file: "h", start: 0, offset: 0, length: 100_000), on: "guest")
        var job = JobTranscripts()
        try add(
            [(40_000..<48_000, "one"), (540_000..<548_000, "far")], read: [0..<100_000, 500_000..<600_000],
            to: &session, job: &job)
        try add([(42_000..<50_000, "again")], read: [0..<100_000], to: &session, job: &job)

        #expect(session.words(on: ["host"]).map(\.text) == ["again", "far"])
        #expect(session.words(on: ["guest"]).map(\.text) == ["again"])
        #expect(session.transcripts.count == 2 && job.files == session.transcriptFiles)
        #expect(!session.hasOtherWords(in: ["h": [0..<1_000_000]], job: job))
    }

    @Test func aTranscriptThatDidNotLoadStays() throws {
        var session = try transcriptSession()
        session.addWords([(1, 10_000..<20_000, "old")], file: "h")
        session.transcripts[TranscriptID(1)]?.words = nil
        var job = JobTranscripts()
        let report = try add([(50_000..<60_000, "new")], read: [0..<100_000], to: &session, job: &job)

        #expect(report.id == TranscriptID(2) && report.dropped.isEmpty)
        #expect(session.transcriptsNotLoaded.map(\.id) == [TranscriptID(1)])
    }

    /// A revert removes the transcript of the job, and an import takes its ID.
    @Test func anImportWithAFreedIDIsNotOfTheJob() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "A", file: "h", start: 0, offset: 0, length: 480_000), on: "host")
        let backup = session
        var job = JobTranscripts()
        let read: [Range<Frames>] = [0..<480_000]
        let written = try add([(50_000..<60_000, "new")], read: read, to: &session, job: &job)
        #expect(!session.hasOtherWords(in: ["h": read], job: job))

        session = backup
        let imported = try session.importTranscript(try cue(1, 1.5), name: "i", track: "host", at: 0)
        #expect(imported.id == written.id)
        #expect(session.hasOtherWords(in: ["h": read], job: job))
    }

    /// The mono file plays 200 000 ..< 800 000 of the source, so the job read 0 ..< 300 000 of it. The cue at 2 s has
    /// its midpoint at 100 800, and the cue at 7 s at 340 800.
    @Test(arguments: [(2.0, true), (7.0, false)])
    func wordsOnADerivedFileCount(start: Double, counts: Bool) throws {
        var session = try transcriptSession()
        try session.addFile(AudioFile(id: "d", path: "d.wav", layout: .mono, length: 600_000))
        try session.place(Clip(id: "D", file: "d", start: 0, offset: 0, length: 600_000), on: "guest")
        try session.importTranscript(try cue(start, start + 0.2), name: "i", track: "guest", at: 0)

        let found = session.hasOtherWords(
            in: ["h": [0..<500_000]], derived: [("h", "d", 200_000..<800_000)], job: JobTranscripts())
        #expect(found == counts)
    }
}
