import DirigibleCore
import Testing

@testable import DirigibleApp

/// The live clip of a take over a range (run record-selection, C9), with the lanes of `TimelineLiveTests`.
@Suite(.serialized) @MainActor struct LiveRangeTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    /// The range is 1 s long, and the head is 1 s after it. First the audio has come only for 0.5 s, so the box goes
    /// on without a waveform. With no range, the live clip goes to the head.
    @Test(arguments: [true, false]) func theLiveClipEndsWithTheRange(ranged: Bool) async throws {
        let lanes = try await TimelineLiveTests.take(
            in: folder, app: app, range: ranged ? Recording.Range(end: 48_000, length: .fixed) : nil)
        let rows = try #require(lanes.view.lanes.surfaces.shown).laneRows
        let empty = try lanes.runs(at: 1.5, lane: 0)
        let box = [TimelineLiveTests.Run(lanes.palette.clip, rows)]
        try #require(empty != box)

        lanes.report(0, 0.5)
        lanes.tick(2)
        #expect(try lanes.runs(at: 0.8, lane: 0) == box)
        #expect(try lanes.runs(at: 1.5, lane: 0) == (ranged ? empty : box), "the box")

        lanes.report(0.5, 1.8)
        lanes.tick(2.1)
        let waveform = try lanes.waveform()
        #expect(TimelineLiveTests.near(try lanes.runs(at: 0.8, lane: 0), waveform))
        #expect(TimelineLiveTests.near(try lanes.runs(at: 1.5, lane: 0), ranged ? empty : waveform), "the waveform")
        await lanes.close()
    }
}
