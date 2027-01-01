import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The warnings of a take over a range (C12): a pending take on `t1` over the second from frame 48,000 to
/// 96,000, with old audio before, in, and after it. A sine of 1 kHz at p dBFS reads p - 3 LUFS, and the audio of a mono
/// track is speech from -34 LUFS on.
struct RangeWarningTests {
    /// The two commands that put a segment into the range of its take.
    enum Command: String, CaseIterable, CustomTestStringConvertible {
        case finalize, place
        var testDescription: String { rawValue }
    }

    let package: TemporaryPackage

    init() throws { package = try TemporaryPackage(Self.session()) }

    private static func session() throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "old", path: "old.wav", layout: .mono, length: 200_000))
        for (id, clip) in [("t1", "old"), ("t2", "other")] as [(TrackID, ClipID)] {
            try session.addTrack(id, name: id.rawValue, layout: .mono)
            try session.place(Clip(id: clip, file: "old", start: 0, offset: 0, length: 200_000), on: id)
        }
        try session.setRecording(
            Recording(
                take: 1, playheadFrame: 48_000, takeStartHostTimeNanos: takeStart, armedTracks: ["t1"],
                range: Recording.Range(end: 96_000, length: .fixed)))
        return session
    }

    /// Writes the segment of the take: `seconds` of speech from `delay` ms after the take start, then `rest` seconds at
    /// `after` dBFS.
    private func segment(
        delay: UInt64 = 0, speech seconds: Double = 1, rest: Double = 2, after: Double = -60
    ) throws {
        let samples = [(seconds, -20.0), (rest, after)].flatMap { part -> [Float] in
            let peak = pow(10, part.1 / 20)
            return (0..<Int(part.0 * 48_000)).map { Float(peak * sin(2 * .pi * 1000 * Double($0) / 48_000)) }
        }
        try package.writeSegment(arm: 1, firstHost: takeStart + delay * 1_000_000, samples: samples)
    }

    /// Runs `command` on the segment. Before a placement, the take is in its anchor only, as after an Undo of the take.
    private func run(_ command: Command) async throws -> CLIResult {
        guard command == .place else { return try await package.run("take", "finalize", "PKG") }
        _ = try finalizeTake(of: package.read(), in: package.url)
        try package.edit { try $0.setRecording(nil) }
        return try await package.run("capture", "place", "PKG", "take1-1-1")
    }

    @Test(arguments: Command.allCases) func aLateStartGivesAWarning(command: Command) async throws {
        try segment(delay: 200, speech: 0.8)

        let text =
            "Warning: track \"t1\" started 200 ms after the playhead, so its first words can be missing. Listen to the "
            + "start of the take. To get the words, record again, and wait a moment before the first word.\n"
        #expect(try await run(command) == CLIResult(status: 0, stdout: "take1-1-1\n", stderr: text))
    }

    @Test(arguments: Command.allCases) func speechAfterTheRangeGivesAWarning(command: Command) async throws {
        try segment(after: -20)

        let text =
            "Warning: the speech goes on after clip \"take1-1-1\", which ends at frame 96000, so its last words can be "
            + "missing. Listen to the end of the clip. To get the words, record again with a later --until.\n"
        #expect(try await run(command) == CLIResult(status: 0, stdout: "take1-1-1\n", stderr: text))
    }

    /// The take stops 250 ms before the end of the range.
    @Test(arguments: Command.allCases) func oldAudioAfterTheTakeGivesAWarning(command: Command) async throws {
        try segment(speech: 0.75, rest: 0)

        let text =
            "Warning: old audio is left on track \"t1\" after the new reading, between frame 84000 and frame 96000. Play "
            + "that place, and delete what you do not want.\n"
        #expect(try await run(command) == CLIResult(status: 0, stdout: "take1-1-1\n", stderr: text))
    }

    /// The take is on time, and its file has room sound after the range.
    @Test(arguments: Command.allCases) func aGoodTakeGivesNoWarning(command: Command) async throws {
        try segment()

        #expect(try await run(command) == CLIResult(status: 0, stdout: "take1-1-1\n", stderr: ""))
    }

    /// The first frame of the segment is the first frame after the range.
    @Test func aTakeWithNoAudioInTheRangeNamesItsFile() async throws {
        try segment(delay: 1000)

        let text =
            "Warning: file \"take1-1-1\" is not on the timeline: it has no audio between the playhead and frame 96000.\n"
            + "Warning: track \"t1\" has no clip from take 1.\n"
        #expect(try await run(.finalize) == CLIResult(status: 5, stdout: "", stderr: text))
    }

    /// The passage in the range has the highest number of the file format, so it cannot get one more reading.
    @Test(arguments: Command.allCases) func aReadingThatTheSessionDoesNotKeepGivesAWarning(
        command: Command
    ) async throws {
        try package.edit { session in
            var clip = Clip(id: "p", file: "old", start: 48_000, offset: 48_000, length: 48_000)
            clip.link = PassageLink(passage: "p", position: 0)
            try session.place(clip, on: "t1")
            (clip.start, clip.link) = (0, nil)
            let readings = [1, Reading.numbers.upperBound].map { Reading(number: $0, length: 48_000, clips: [clip]) }
            session.passages = [
                try Passage(
                    id: "p", layout: .mono, playing: Reading.numbers.upperBound, readings: readings,
                    files: session.files)
            ]
        }
        try segment()

        let text =
            "Warning: the session does not keep the old reading of track \"t1\". A backup has it: see "
            + "`dirigible backup list` and `dirigible backup revert`.\n"
        #expect(try await run(command) == CLIResult(status: 0, stdout: "take1-1-1\n", stderr: text))
    }
}
