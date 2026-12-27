import DirigibleCore
import Foundation
import Testing

/// The window rules of the reads and the duck (decision 0062, criteria C1 and C4), on series of
/// 50 ms windows at 48 kHz (2400 frames) with no audio.
struct LevelSeriesTests {
    /// A series from `start` (a window index) with one window for each RMS level in dBFS.
    static func series(_ dB: [Double], start: Int = 0) throws -> LevelSeries {
        let levels = dB.map { WindowLevel(meanSquare: Float(pow(10, $0 / 10)), peak: Float(pow(10, $0 / 20))) }
        return try #require(
            LevelSeries(
                range: Frames(start * 2400)..<Frames((start + dB.count) * 2400), window: 2400, levels: levels))
    }

    /// `count` windows at `dB`.
    static func part(_ count: Int, _ dB: Double) -> [Double] { Array(repeating: dB, count: count) }

    static let threshold = Gain(dB: -40)!

    /// The frames of windows `first ..< end`.
    static func windows(_ first: Int, _ end: Int) -> Range<Frames> { Frames(first * 2400)..<Frames(end * 2400) }

    /// The scan and the step count check of `meter` take the window and the grid from here.
    @Test func theGridOfAReadIsWholeWindowsCutToTheEnd() {
        #expect(LevelSeries.window(rate: 48_000) == 2400 && LevelSeries.window(rate: 10) == 1)
        #expect(LevelSeries.grid(of: 1000..<5000, rate: 48_000, end: 100_000) == 0..<7200)
        #expect(LevelSeries.grid(of: 1000..<5000, rate: 48_000, end: 6000) == 0..<6000)
        #expect(LevelSeries.grid(of: 4800..<9600, rate: 48_000, end: 100_000) == 4800..<9600)
    }

    /// The default window is 2 s (96 000 frames) and the minimum 200 ms (9600 frames).
    @Test func theNearestPauseWins() throws {
        func pause(_ levels: LevelSeries, at: Int) -> Pause {
            levels.nearestPause(at: Frames(at), window: 96_000, threshold: Self.threshold, minLength: 9_600)
        }
        // `at` inside a 1 s silence that starts far before it, and a silence that starts 5400
        // frames after it: the silence that holds `at` wins.
        let inside = try Self.series(Self.part(20, -60) + Self.part(1, -20) + Self.part(10, -60) + Self.part(40, -20))
        #expect(pause(inside, at: 45_000) == .pause(Self.windows(0, 20), cut: 24_000), "inside")
        // `at` 12 000 frames from the end of one silence and from the start of the next.
        let tie = try Self.series(Self.part(10, -60) + Self.part(10, -20) + Self.part(10, -60) + Self.part(40, -20))
        #expect(pause(tie, at: 36_000) == .pause(Self.windows(0, 10), cut: 12_000), "tie")
        // A 200 ms gap is a pause, a 150 ms gap is not.
        let short = try Self.series(Self.part(40, -20) + Self.part(4, -60) + Self.part(40, -20))
        #expect(pause(short, at: 96_000) == .pause(Self.windows(40, 44), cut: 100_800), "200 ms")
        let shorter = try Self.series(Self.part(40, -20) + Self.part(3, -60) + Self.part(40, -20))
        guard case .noPause = pause(shorter, at: 96_000) else {
            Issue.record("150 ms: \(pause(shorter, at: 96_000))")
            return
        }
        let quietest = WindowLevel(meanSquare: Float(pow(10, -6.0)), peak: Float(pow(10, -3.0)))
        #expect(pause(shorter, at: 96_000) == .noPause(cut: 97_200, level: quietest))
        // A silence across the edge of the asked range 0 ..< 168 000 is whole; its middle, 189 600,
        // is past that edge, so the cut is the last frame of the asked range.
        let edge = try Self.series(Self.part(69, -20) + Self.part(20, -60) + Self.part(11, -20))
        #expect(pause(edge, at: 72_000) == .pause(Self.windows(69, 89), cut: 167_999), "edge")
        // A silence that starts before the asked range 96 000 ..< 288 000: the cut is its first frame.
        let before = try Self.series(Self.part(10, -20) + Self.part(40, -60) + Self.part(80, -20))
        #expect(pause(before, at: 192_000) == .pause(Self.windows(10, 50), cut: 96_000), "before")
        let touched = before.silences(threshold: Self.threshold, minLength: 24_000, in: Self.windows(48, 90))
        #expect(touched == [Self.windows(10, 50)], "\(touched)")
    }
}
