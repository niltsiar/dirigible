import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C27 of run record-selection: a take over a range has the seconds of its pre-roll before T, also when the session
/// has less audio before T. The Player reads the host clock at `hostNow` (R).
extension StudioPreRollTests {
    /// The time in nanoseconds from R to the start of the node, and to H_T less the output term.
    private func lead(_ studio: Studio, at playhead: Frames, preRoll: Int) async throws -> (node: UInt64, take: UInt64)
    {
        _ = try await studio.startRecording(
            armed: ["t1"], playhead: playhead, for: .fixed(until: playhead + 48_000), preRoll: preRoll)
        let anchor = try #require(studio.session.recording?.takeStartHostTimeNanos)
        let reading = try await reading(studio)
        let node = try #require(reading.realStart)
        try await studio.stopRecording()
        return (node - Self.hostNow, anchor - Self.hostNow - OutputTerm.builtIn.nanos(sessionRate: 48_000))
    }

    /// The node starts at least 100 ms after R, so a pre-roll with all its audio has 100 ms more.
    @Test func aRangeAtTheStartHasTheFullLead() async throws {
        let rows: [(playhead: Frames, preRoll: Int, node: UInt64, take: UInt64)] = [
            (0, 3, 3_000_000_000, 3_000_000_000),
            (0, 10, 10_000_000_000, 10_000_000_000),
            (48_000, 3, 2_000_000_000, 3_000_000_000),
            (144_000, 3, 100_000_000, 3_100_000_000),
            (480_000, 3, 100_000_000, 3_100_000_000),
            // An agent take at 1 s: its pre-roll has only the whole seconds before T.
            (48_000, 1, 100_000_000, 1_100_000_000),
            (0, 0, 500_000_000, 500_000_000),
        ]
        let studio = try await studio()
        for row in rows {
            let lead = try await lead(studio, at: row.playhead, preRoll: row.preRoll)
            #expect(lead.node == row.node, "the node at \(row.playhead) with \(row.preRoll) s")
            #expect(lead.take == row.take, "T at \(row.playhead) with \(row.preRoll) s")
        }
    }

    /// T = 1 s and 3 s of pre-roll: 2 s of silence, then the audio from frame 0. Input from H_T - 2.5 s to
    /// H_T + 0.5 s.
    @Test func aTakeAfterTheSilenceStartsItsClipAtT() async throws {
        let studio = try await studio()
        _ = try await studio.startRecording(armed: ["t1"], playhead: 48_000, for: .fixed(until: 96_000), preRoll: 3)
        await input(from: -2_500_000_000, seconds: 3)
        let anchor = try #require(studio.session.recording?.takeStartHostTimeNanos)
        studio.environment.hostNanos = { anchor + 500_000_000 }
        try await studio.stopRecording()

        let clip = try #require(takeClip(studio))
        #expect(clip.start == 48_000 && clip.offset == 120_000 && clip.length == 24_000, "\(clip)")
    }

    /// A stop in the silence before frame 0 is a cancel.
    @Test func aStopInTheSilenceIsACancel() async throws {
        let studio = try await studio()
        _ = try await studio.startRecording(armed: ["t1"], playhead: 0, for: .fixed(until: 48_000), preRoll: 3)
        await input(from: -2_500_000_000, seconds: 0.5)
        try await studio.stopRecording()

        #expect(studio.lastTake?.isCancelled == true && !studio.canUndo)
        #expect(studio.session.track("t1")?.clips.map(\.id) == ["c1"])
        #expect(studio.playhead == 0 && studio.pendingTake == nil)
    }
}
