import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The `raw` lines of `info` and the `rawKept` entries of `info --json` and `session_info`
/// (decision 0071, C13): each CAF that a placed segment keeps, and why.
extension InfoCommandTests {
    /// A package with take 1 finalized and placed, with no sweep: one 2.0 s mono segment on track
    /// `t<arm>` for each bow, made with the real writer. A bow adds that many seconds to the host
    /// time of the middle checkpoint, so 1.07 ms keeps the CAF for its alignment and 0 passes the gate.
    /// With `finalized` false, take 1 stays the pending take. `samples` replaces the audio of each
    /// segment.
    static func rawPackage(
        bows: [Double], finalized: Bool = true, samples: [Float]? = nil
    ) async throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        let tracks = bows.indices.map { TrackID("t\($0 + 1)") }
        for track in tracks { try session.addTrack(track, name: track.rawValue, layout: .mono) }
        try session.setRecording(
            Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: takeStart, armedTracks: tracks))
        let package = try TemporaryPackage(session)
        for (index, bow) in bows.enumerated() {
            let late = UInt64((bow * 1e9).rounded())
            try package.writeSegment(
                arm: index + 1, checkpoints: [(0, 0), (48_000, late), (95_999, 0)], samples: samples)
        }
        guard finalized else { return package }
        let outcome = await completeTake(of: try package.read(), lock: try PackageLock(package.url))
        try #require(outcome.error == nil, "finalize: \(String(describing: outcome.error))")
        return package
    }

    static func rawLines(_ text: String) -> [Substring] { text.split(separator: "\n").filter { $0.hasPrefix("raw ") } }

    /// C13: one `raw` line for each CAF that a placed segment keeps: the clause of the gate, or
    /// `not removed yet` for a segment that passes it. After the sweep of `take finalize`, the
    /// passing segment has no CAF and no line.
    @Test func aKeptCAFHasARawLine() async throws {
        let package = try await Self.rawPackage(bows: [1.07e-3, 0])

        let before = try await package.run("info", "PKG")

        #expect(before.status == 0, "\(before)")
        #expect(
            Self.rawLines(before.stdout) == [
                "raw take1-1-1 kept: alignment 1.07 ms", "raw take1-2-1 kept: not removed yet",
            ],
            "\(before.stdout)")
        #expect(try await package.run("take", "finalize", "PKG") == CLIResult(status: 0, stdout: "", stderr: ""))
        let after = try await package.run("info", "PKG")
        #expect(Self.rawLines(after.stdout) == ["raw take1-1-1 kept: alignment 1.07 ms"], "\(after.stdout)")
        #expect(!FileManager.default.fileExists(atPath: package.url.appending(path: "Capture/take1-2-1.caf").path))
    }
}
