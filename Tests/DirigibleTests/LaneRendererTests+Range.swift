import CoreGraphics
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleTimeline

/// The waveform range on the lane pixels: the column heights, the fade lines, the gain line, and the
/// live take at each range. 100 pt lanes, 256 frames per point.
extension LaneRendererTests {
    /// The rows of a 0 dBFS signal at `dB` in a lane of `rows` rows at `range`.
    static func height(dB: Double, range: WaveformRange, rows: Double = 100) -> Int {
        Int((range.fraction(dB: dB) * rows).rounded())
    }

    /// The inputs of `session` at `range`.
    static func inputs(
        _ session: Session, peaks: [PeakColumn], range: WaveformRange
    ) -> LaneInputs {
        var inputs = Self.inputs(session, peaks: peaks)
        inputs.range = range
        return inputs
    }

    /// The rows of lane 0 in `column` of a draw at scale 2 that hold the peak color.
    static func peakRows(_ pixels: OwnedPixels, column: Int = 0, count rows: Int = 200) -> Int {
        (0..<rows).filter { pixels.pixel(column, $0) == LanePalette.light.peak }.count
    }

    /// The rows that one column of `value` draws at each range at scale 2 (200 rows).
    static func drawn(_ value: UInt16, at range: WaveformRange) throws -> Int {
        let bins = [PeakColumn(peak16: value, rms16: 0)]
        let inputs = Self.inputs(try Self.session(), peaks: bins, range: range)
        return Self.peakRows(try Self.render(inputs, width: 4, scale: 2))
    }

    /// A column at -24.0 dBFS (4135 of 65535) draws (R - 24) / R of the 200 rows, a column at
    /// -1.0 dBFS (58409) draws (R - 1) / R of them, and a column at 0 dBFS draws all of them, at
    /// each range: the range reads a level and never adds a gain.
    @Test func theRangeSetsTheWaveformHeight() throws {
        let expected: [WaveformRange: Int] = [
            .db24: 0, .db36: 67, .db48: 100, .db60: 120, .db72: 133, .db84: 143, .db96: 150, .db120: 160,
            .db145: 167,
        ]
        let loud: [WaveformRange: Int] = [
            .db24: 192, .db36: 194, .db48: 196, .db60: 197, .db72: 197, .db84: 198, .db96: 198, .db120: 198,
            .db145: 199,
        ]
        for range in WaveformRange.allCases {
            #expect(try Self.drawn(4135, at: range) == expected[range], "-24 dBFS at \(range.rawValue) dB")
            #expect(try Self.drawn(58409, at: range) == loud[range], "-1 dBFS at \(range.rawValue) dB")
            #expect(try Self.drawn(65535, at: range) == 200, "0 dBFS at \(range.rawValue) dB")
        }
    }

    /// The line of a crossfade half over the box of its neighbor is at the top of its waveform at each
    /// range: A over B at the column 220, 20 pt after the join, at scale 2 (200 rows).
    @Test func theCrossfadeLineFollowsTheRange() throws {
        let dB = 20 * log10(CrossfadeRendererTests.a(220 * 128))
        for range in WaveformRange.allCases {
            var inputs = try CrossfadeRendererTests.inputs()
            inputs.range = range
            let pixels = try CrossfadeRendererTests.render(inputs)

            let row = 200 - Self.height(dB: dB, range: range, rows: 200)
            let rows = CrossfadeRendererTests.labelRows(pixels, 220)
            #expect(rows.contains { abs($0 - row) <= 1 }, "A over B: row \(row) in \(rows) at \(range.rawValue) dB")
        }
    }
}
