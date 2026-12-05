import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// The time grid (snap to grid run, criteria C1 and C2): the step of the ruler labels in whole
/// milliseconds, and the line frames in integer math.
struct TimeGridTests {
    static func grid(_ framesPerPoint: Double, rate: Int = 48_000) -> TimeGrid {
        TimeGrid(scale: TimelineScale(framesPerPoint: framesPerPoint), rate: rate)
    }

    /// At 48 kHz a step of `ms` is `ms * 48` frames, so `ms * 0.6` frames per point is exactly 80 pt
    /// between two lines. Half a frame per point more is under 80 pt, so the next step in the list.
    @Test func theStepIsTheFirstWithEightyPoints() {
        let steps = [
            100, 500, 1_000, 2_000, 5_000, 10_000, 15_000, 30_000, 60_000, 120_000, 300_000, 600_000, 900_000,
            1_800_000, 3_600_000, 7_200_000,
        ]
        for (index, step) in steps.enumerated() {
            let exact = Double(step) * 0.6
            #expect(Self.grid(exact).step == step, "\(step) ms meets 80 pt")
            #expect(Self.grid(exact + 0.5).step == steps[min(index + 1, steps.count - 1)], "\(step) ms is under")
        }
        #expect(Self.grid(1).step == 100, "the closest zoom")
        #expect(Self.grid(300).step == 500 && Self.grid(301).step == 1_000)
        #expect(Self.grid(2_160_001).step == 7_200_000, "past the list")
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

    @Test func theNearestLineIsTheClosest() {
        let grid = Self.grid(480)
        #expect(grid.nearest(to: 23_999) == 0 && grid.nearest(to: 24_001) == 48_000)
        #expect(grid.nearest(to: 24_000) == 0, "an equal distance gives the earlier line")
        #expect(grid.nearest(to: 96_000) == 96_000)
        #expect(grid.nearest(to: -5_000) == 0)
        #expect(Self.grid(1, rate: 11_025).nearest(to: 1_100) == 1_103)
    }
}
