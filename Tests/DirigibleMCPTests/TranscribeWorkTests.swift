import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore
@testable import DirigibleMCP

/// `dirigible transcribe` and the tool `transcribe` on the files (decision 0065), with a scripted
/// `TranscribeOne` in place of the model check and the engine.
struct TranscribeWorkTests {
    let package: LivePackage

    /// `t1`, `t2`, and `t3` each play 1 s of a file of their own: `f1`, `f2`, and `f3`.
    init() throws {
        package = try LivePackage()
        try edit { session in
            try session.addTrack("t3", name: "Guest", layout: .mono)
            for n in 1...3 {
                let file = FileID("f\(n)")
                try session.addFile(AudioFile(id: file, path: "f\(n).wav", layout: .mono, length: 48_000))
                try session.place(
                    Clip(id: ClipID("c\(n)"), file: file, start: 0, offset: 0, length: 48_000), on: TrackID("t\(n)"))
            }
        }
    }

    func edit(_ body: (inout Session) throws -> Void) throws {
        var session = try Session(contentsOf: package.url)
        try body(&session)
        try session.write(to: package.url)
    }

    /// Imports the word "cue" onto `track`, as a user or an agent does.
    func importCue(on track: TrackID) throws {
        let cue = try TranscriptFile(data: Data(#"{"words":[{"word":"cue","start":0.5,"end":0.6}]}"#.utf8))
        try edit { _ = try $0.importTranscript(cue, name: "import", track: track, at: 0) }
    }

    /// The words of `track` in the package on the disk.
    func words(on track: TrackID) throws -> [String] {
        try Session(contentsOf: package.url).words(on: [track]).map(\.text)
    }

    /// What the engine part does before it gives its word: the track, the package, and the passed record.
    typealias Script = (TrackID, URL, inout PassedModelFile?) throws(TranscribeFailure) -> Void

    /// A `TranscribeOne` that runs `script`, reports half of the track, and gives the word "hola" at 0.1 s of
    /// the file of the track.
    static func one(_ script: @escaping Script) -> TranscribeOne {
        { track, _, package, passed, progress, _ throws(TranscribeFailure) in
            try script(track.id, package, &passed)
            progress(0.5)
            let file = track.clips[0].file
            let word = FileWords.Word(file: file, range: 4_800..<9_600, text: "hola")
            return TranscribedWords(
                words: FileWords([word].compactMap { $0 }, read: [file: [0..<48_000]]), untimed: 0, language: "es")
        }
    }

    /// Runs the command, with `script` at the start of each track. `after` runs when a track has its result.
    /// Gives the output lines, and whether a track failed.
    func run(
        track: String? = nil, replace: Bool = false, script: @escaping Script, after: (TrackID) -> Void = { _ in }
    ) throws -> (stdout: [String], stderr: [String], hasFailed: Bool) {
        let work = try TranscribeWork(
            track: track, replace: replace, language: "es", model: nil, modelFile: nil, name: nil, spelling: .cli)
        var (stdout, stderr): ([String], [String]) = ([], [])
        let hasFailed = try work.run(
            package.url, log: { .disabled }, one: Self.one(script),
            each: { track, result in
                let output = work.output(track, result)
                (stdout, stderr) = (stdout + output.stdout, stderr + output.stderr)
                after(track)
            })
        return (stdout, stderr, hasFailed)
    }

    static let unreadable = TranscribeFailure.engine(.audioRead(file: "f.wav", errno: ENOENT))

    /// C12: when a track starts, the package on the disk has the words of each track before it.
    @Test func noTrackTranscribesEachTrackAndSavesAfterEach() throws {
        var saved: [[String]] = []
        let output = try run { _, package, _ in
            let words = (try? Session(contentsOf: package))?.words() ?? []
            saved.append(words.map { "\($0.track) \($0.text)" }.sorted())
        }

        #expect(saved == [[], ["t1 hola"], ["t1 hola", "t2 hola"]])
        #expect(
            output.stdout == [
                "t1: 1", "t1: Imported 1 word.", "t2: 2", "t2: Imported 1 word.", "t3: 3", "t3: Imported 1 word.",
            ])
        #expect(output.stderr.isEmpty && !output.hasFailed, "\(output)")
        let names = try Session(contentsOf: package.url).transcripts.values.map(\.name).sorted()
        #expect(names == ["Guest", "Host", "Music"])
    }

    /// C12: the audio file of track 2 cannot be read. The command then exits 1.
    @Test func aFailedTrackGivesItsLineAndTheOthersRun() throws {
        let output = try run { track, _, _ throws(TranscribeFailure) in if track == "t2" { throw Self.unreadable } }

        #expect(output.stdout == ["t1: 1", "t1: Imported 1 word.", "t3: 2", "t3: Imported 1 word."])
        #expect(output.stderr.count == 1 && output.hasFailed)
        #expect(output.stderr.first?.hasPrefix("t2: Error: f.wav: cannot read the audio files: ") == true, "\(output)")
    }

    /// `--replace`, and `--track` alone, replace the word that track 2 has on the disk.
    @Test(arguments: [nil, "t2"]) func aTrackWithWordsGetsNewWords(track: String?) throws {
        try importCue(on: "t2")

        let output = try run(track: track, replace: track == nil) { _, _, _ in }

        #expect(output.stderr.isEmpty, "\(output)")
        #expect(try words(on: "t2") == ["hola"])
    }

    /// C18: tracks 1 and 2 play the same audio. The words of track 1 do not stop track 2.
    @Test func wordsOfTheJobDoNotStopATrackWithTheSameAudio() throws {
        try edit { session in
            try session.removeClips(["c2"])
            try session.place(Clip(id: "c2", file: "f1", start: 0, offset: 0, length: 48_000), on: "t2")
        }

        let output = try run { _, _, _ in }

        #expect(output.stderr.isEmpty, "\(output)")
        #expect(try words(on: "t1") == ["hola"] && words(on: "t2") == ["hola"])
    }

    /// C12: a fault of the engine on track 2 ends the job, and track 1 keeps its words.
    @Test func anEngineFaultEndsTheJob() throws {
        var runs: [TrackID] = []
        let error = #expect(throws: EditFailure<TranscribeFailure>.self) {
            try run { track, _, _ throws(TranscribeFailure) in
                runs.append(track)
                if track == "t2" { throw .engine(.engine(code: -6)) }
            }
        }

        #expect(error?.message(package: package.path) == "whisper.cpp failed with code -6.")
        #expect(runs == ["t1", "t2"])
        #expect(try words(on: "t1") == ["hola"])
    }

    /// C12: each skipped track gives its reason, and a track with words also names new audio and the options.
    @Test func skippedTracksGiveTheirReason() throws {
        try importCue(on: "t2")
        try edit { session in
            try session.addTrack("t4", name: "Empty", layout: .mono)
            try session.setMuted(true, tracks: ["t1"])
        }

        let output = try run { _, _, _ in }

        #expect(output.stdout == ["t3: 2", "t3: Imported 1 word."])
        #expect(
            output.stderr == [
                "t1: Skipped: the track is muted or not soloed.",
                "t2: Skipped: the track has words. To transcribe it again, also for new audio, give --replace or "
                    + "--track t2.",
                "t4: Skipped: the track has no clip.",
            ])
    }

    /// C12, C18: an import onto track 2 after the save of track 1 stays, also with `--replace`: track 2 had no
    /// words at the start. The engine does not run on track 2.
    @Test(arguments: [false, true]) func wordsThatCameBetweenTwoTracksStay(replace: Bool) throws {
        var runs: [TrackID] = []
        let output = try run(
            replace: replace,
            script: { track, _, _ in runs.append(track) },
            after: { track in
                if track == "t1" { #expect(throws: Never.self) { try importCue(on: "t2") } }
            })

        #expect(runs == ["t1", "t3"])
        #expect(output.stderr.count == 1 && output.stderr[0].hasPrefix("t2: Skipped: the track has words."))
        #expect(try words(on: "t2") == ["cue"])
        #expect(try words(on: "t3") == ["hola"])
    }

    /// C9: track 1 passes the check of the model file and then fails on its audio. Track 2 gets its record.
    @Test func thePassedRecordGoesToTheNextTrack() throws {
        let record = PassedModelFile(
            sha256: "ab", facts: WhisperModelFacts(audioLayers: 4, textLayers: 4, melCount: 80, isMultilingual: true))
        var given: [PassedModelFile?] = []
        _ = try run { track, _, passed throws(TranscribeFailure) in
            given.append(passed)
            guard track == "t1" else { return }
            passed = record
            throw Self.unreadable
        }
        #expect(given == [nil, record, record])
    }

    /// C13: the tool on the files gives the lines of the command, with the skipped track last and the options
    /// of the tool in its line. A bad audio file makes the result an error. The progress is that of the job.
    @Test func theToolGivesTheLinesOfTheCommand() throws {
        try importCue(on: "t1")
        let work = try TranscribeWork(track: nil, language: "es", model: nil, modelFile: nil, name: nil)
        let sent = Sent()
        let control = CallControl(token: 1, interval: .zero, send: sent.send, poll: { _ in false }, step: {})
        let one = Self.one { track, _, _ throws(TranscribeFailure) in if track == "t3" { throw Self.unreadable } }

        let error = #expect(throws: ToolError.self) {
            try work.run(package.url, path: package.path, control: control, one: one)
        }

        let lines = try #require(error).message.split(separator: "\n").map(String.init)
        #expect(lines.count == 4, "\(lines)")
        #expect(lines.prefix(2) == ["t2: 2", "t2: Imported 1 word."])
        #expect(lines.dropFirst(2).first?.hasPrefix("t3: Error: f.wav: cannot read the audio files: ") == true)
        #expect(
            lines.last == "t1: Skipped: the track has words. To transcribe it again, also for new audio, give replace "
                + "or track t1.")
        #expect(sent.progress(token: 1) == [25])
    }
}
