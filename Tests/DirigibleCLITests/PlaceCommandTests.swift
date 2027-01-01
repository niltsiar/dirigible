import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCLI

/// `dirigible capture place` (decision 0021, criteria 17, 18, 20, and the CLI part of 29).
///
/// Fixture: tracks `t1` and `t2`, take 1 at playhead 96,000 with a 2.0 s segment on each arm (the
/// first frame 10 ms after the take start, latency 0), made with the real writer. `take finalize`
/// ends the take and writes its anchor; then `clip clear` and `file remove` take the clip and
/// the pool file of `take1-1-1` away. Its recorded start is 96,000 + 480 = 96,480.
struct PlaceCommandTests {
    let package: TemporaryPackage
    var capture: URL { package.url.appending(path: "Capture") }
    var clips: URL { package.url.appending(path: "Clips") }

    init() async throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.addTrack("t2", name: "Guest", layout: .mono)
        try session.setRecording(
            Recording(
                take: 1, playheadFrame: 96_000, takeStartHostTimeNanos: takeStart, armedTracks: ["t1", "t2"]))
        package = try TemporaryPackage(session)
        for arm in [1, 2] { try package.writeSegment(arm: arm, firstHost: takeStart + 10_000_000) }
        try #require(try await package.run("take", "finalize", "PKG").status == 0)
        try #require(
            try await package.run("clip", "clear", "PKG", "--track", "t1", "--from", "0", "--to", "1000000").status == 0
        )
        try #require(try await package.run("file", "remove", "PKG", "take1-1-1").status == 0)
    }

    /// The start of each clip of `track`, by clip ID, as `info --json` shows them.
    func starts(_ track: String) async throws -> [String: Int] {
        struct View: Decodable {
            struct Track: Decodable {
                struct Clip: Decodable {
                    let id: String
                    let start: Int
                }
                let id: String
                let clips: [Clip]
            }
            let tracks: [Track]
        }
        let result = try await package.run("info", "PKG", "--json")
        try #require(result.status == 0)
        let view = try JSONDecoder().decode(View.self, from: Data(result.stdout.utf8))
        let clips = view.tracks.first { $0.id == track }?.clips ?? []
        return Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0.start) })
    }

    // MARK: Criterion 17

    @Test func aPlacementAtTheRecordedTimeWritesTheClipID() async throws {
        #expect(
            try await package.run("capture", "place", "PKG", "take1-1-1")
                == CLIResult(status: 0, stdout: "take1-1-1\n", stderr: ""))

        #expect(try await starts("t1") == ["take1-1-1": 96_480])
    }

    /// Frame 0 is the lowest start (the control of the `--at` check).
    @Test(arguments: [0, 1_000])
    func anExplicitTrackAndStartReplaceTheAnchor(at: Int) async throws {
        #expect(
            try await package.run("capture", "place", "PKG", "take1-1-1", "--track", "t2", "--at", "\(at)")
                == CLIResult(status: 0, stdout: "take1-1-1\n", stderr: ""))

        // The placed clip goes on top, so it can trim take1-2-1 (decision 0021 Q5).
        #expect(try await starts("t2")["take1-1-1"] == at)
        #expect(try await starts("t1") == [:])
    }

    // MARK: Criterion 18

    enum Refusal: String, CaseIterable, CustomTestStringConvertible {
        case placed, noCAF, missingSidecar, emptyCAF, noAnchor, noAnchorWithTrack, wavInUse
        case layoutMismatch, newerSidecar, newerAnchor
        var testDescription: String { rawValue }
    }

    /// Changes the package for `refusal` and returns the arguments after the package and the
    /// error line.
    func prepare(_ refusal: Refusal) throws -> (arguments: [String], stderr: String) {
        let anchor = capture.appending(path: "take1.anchor")
        let notUnplaced = { (stem: String) in
            "Error: \(stem) is on the timeline, is in a pending take, or has no audio in Capture/.\n"
        }
        let noAlignment = "Error: no take anchor gives the track and the start of take1-1-1. Give --track and --at.\n"
        switch refusal {
        case .placed:
            return (["take1-2-1"], notUnplaced("take1-2-1"))
        case .noCAF:
            return (["take1-1-9"], notUnplaced("take1-1-9"))
        case .missingSidecar:
            try FileManager.default.removeItem(at: capture.appending(path: "take1-1-1.sidecar"))
            return (
                ["take1-1-1"],
                "Error: Capture/take1-1-1.sidecar is missing or damaged, so the timing of take1-1-1 is not known.\n"
            )
        case .emptyCAF:
            try Data().write(to: capture.appending(path: "take1-1-1.caf"))
            return (["take1-1-1"], "Error: Capture/take1-1-1.caf is not audio that Dirigible can convert.\n")
        case .noAnchor:
            try FileManager.default.removeItem(at: anchor)
            return (["take1-1-1"], noAlignment)
        case .noAnchorWithTrack:
            try FileManager.default.removeItem(at: anchor)
            return (["take1-1-1", "--track", "t1"], noAlignment)
        case .wavInUse:
            try package.edit { try $0.addFile(AudioFile(id: "user", path: "take1-1-1.wav", layout: .mono, length: 1)) }
            return (["take1-1-1"], "Error: file \"user\" has the path of Clips/take1-1-1.wav.\n")
        case .layoutMismatch:
            try package.writeSegment(arm: 1, channels: 2, firstHost: takeStart + 10_000_000)
            return (["take1-1-1"], "Error: file \"take1-1-1\" does not have the layout of track \"t1\".\n")
        case .newerSidecar:
            try setMagicDigit(capture.appending(path: "take1-1-1.sidecar"), "2")
            return (
                ["take1-1-1", "--track", "t1", "--at", "0"],
                "Error: Capture/take1-1-1.sidecar was made by a newer version of Dirigible (version 2), so this build "
                    + "cannot place take1-1-1.\n"
            )
        case .newerAnchor:
            try setMagicDigit(anchor, "4")
            return (
                ["take1-1-1"],
                "Error: Capture/take1.anchor was made by a newer version of Dirigible (version 4). Give --track and "
                    + "--at to place take1-1-1.\n"
            )
        }
    }
}
