import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// The time grid (snap to grid run, criteria C1 and C2): the step of the ruler labels in whole
/// milliseconds, and the line frames in integer math.
struct TimeGridTests {
    static func grid(_ framesPerPoint: Double, rate: Int = 48_000) -> TimeGrid {
        TimeGrid(scale: TimelineScale(framesPerPoint: framesPerPoint), rate: rate)
    }

    @Test func linesAreWholeFramesOfTheStep() {
        let at441 = Self.grid(1, rate: 44_100)
        #expect(at441.step == 100)
        #expect(at441.lines(in: 26_461...45_000) == [30_870, 35_280, 39_690, 44_100])
        #expect(at441.lines(in: 30_870...30_870) == [30_870], "both ends are included")
        // 100 ms of 11,025 Hz is 1,102.5 frames: a half rounds up.
        #expect(Self.grid(1, rate: 11_025).lines(in: 0...4_000) == [0, 1_103, 2_205, 3_308])
        // A fit zoom with a frames per point that is not whole.
        #expect(Self.grid(517.3).step == 1_000)
        #expect(Self.grid(517.3).lines(in: 0...480_000) == (0...10).map { Frames($0 * 48_000) })
        #expect(Self.grid(517.3).lines(in: -500...50_000) == [0, 48_000], "nothing below frame 0")
        #expect(Self.grid(517.3).lines(in: 48_001...95_999) == [])
    }
}
