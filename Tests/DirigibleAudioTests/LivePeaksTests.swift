import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The bins of a take in progress (live take view, criteria C4 to C8): `LivePeaks` places each
/// written span by host time, subtracts the latency at the frame conversion, and keeps the
/// largest peak and RMS of each 50 ms bin.
struct LivePeaksTests {
    /// The host time of the take start: 1000 s after boot.
    let start: UInt64 = 1_000_000_000_000
    /// A `now` far after every span of these tests.
    var later: UInt64 { start + 14_400_000_000_000 }

    func live(start: UInt64? = nil, rate: Int = 48_000) -> LivePeaks {
        LivePeaks(origin: 0, startHostNanos: start ?? self.start, rate: rate)
    }

    /// The host span from `from` to `to` milliseconds after the take start. A negative value is
    /// before the take start.
    func span(_ from: Double, _ to: Double) -> Range<UInt64> {
        func host(_ ms: Double) -> UInt64 {
            ms < 0 ? start - UInt64(-ms * 1_000_000) : start + UInt64(ms * 1_000_000)
        }
        return host(from)..<host(to)
    }

    func column(_ peak: UInt32, _ rms: UInt32) -> PeakColumn { PeakColumn(peak: peak, rms: rms) }

    // MARK: C4

    /// Six spans of 30 ms, the last after a gap. At 48 kHz a bin is 2400 frames and 1 ms is 48
    /// frames. Each value is exact in `Float`, so the quantized value is a literal.
    @Test func theOrderOfTheSpansDoesNotMatter() {
        let spans: [(Float, Float, Range<UInt64>)] = [
            (0.125, 0.0625, span(0, 30)), (0.5, 0.25, span(30, 60)), (0.375, 0.3125, span(60, 90)),
            (0.25, 0.125, span(90, 120)), (0.875, 0.25, span(120, 150)), (0.625, 0.5, span(200, 250)),
        ]
        func add(_ order: [Int]) -> LivePeaks {
            var peaks = live()
            for index in order {
                let (peak, rms, span) = spans[index]
                peaks.add(peak: peak, rms: rms, span: span, latencyNanos: 0, now: later)
            }
            return peaks
        }
        let first = add(Array(0..<6))

        #expect(
            first.bins == [
                column(2_147_483_648, 1_073_741_824), column(2_147_483_648, 1_342_177_280),
                column(3_758_096_383, 1_073_741_824), .zero, column(2_684_354_559, 2_147_483_648),
            ],
            "a bin does not hold the largest peak and RMS of its spans")
        #expect(first.covered == [Frames(0)..<Frames(7200), Frames(9600)..<Frames(12000)])
        var differ = 0
        for order in permutations(Array(0..<6)) {
            let peaks = add(order)
            if peaks.bins != first.bins || peaks.covered != first.covered { differ += 1 }
        }
        #expect(differ == 0, "the order of the spans changed the bins in \(differ) of 720 orders")
    }

    func permutations(_ items: [Int]) -> [[Int]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { index in
            var rest = items
            let item = rest.remove(at: index)
            return permutations(rest).map { [item] + $0 }
        }
    }

    // MARK: C5

    @Test func aSpanBeforeTheStartWritesOnlyItsLaterPart() {
        var peaks = live()
        let added = peaks.add(peak: 0.5, rms: 0.25, span: span(-100, 100), latencyNanos: 0, now: later)
        #expect(added)
        #expect(peaks.covered == [Frames(0)..<Frames(4800)], "the span before the start: \(peaks.covered)")
        #expect(peaks.bins == [column(2_147_483_648, 1_073_741_824), column(2_147_483_648, 1_073_741_824)])

        var before = live()
        let wholly = before.add(peak: 0.5, rms: 0.25, span: span(-200, -100), latencyNanos: 0, now: later)
        #expect(!wholly)
        #expect(before.covered.isEmpty, "a span wholly before the start wrote \(before.covered)")
        #expect(before.bins.isEmpty)
        #expect(before.addedFrom == nil)

        var far = live()
        let farAdded = far.add(peak: 0.5, rms: 0.25, span: span(0, 6_000), latencyNanos: 0, now: start)
        #expect(!farAdded)

        // The host time 0 is 50 ms before a take start 50 ms after boot: the difference wraps.
        var early = live(start: 50_000_000)
        let wrapped = early.add(peak: 0.5, rms: 0.25, span: 0..<100_000_000, latencyNanos: 0, now: 200_000_000)
        #expect(wrapped)
        #expect(early.covered == [Frames(0)..<Frames(2400)], "the wrapped span: \(early.covered)")
    }

    // MARK: C5c

    @Test func theLatencyMovesTheSpanEarlier() {
        let latency = Int64((512.0 * 1e9 / 48_000).rounded())
        var peaks = live()
        let added = peaks.add(peak: 0.5, rms: 0.25, span: span(1000, 1100), latencyNanos: latency, now: later)
        #expect(added)
        let lower = peaks.covered.first?.lowerBound.count ?? -1
        #expect(abs(lower - (48_000 - 512)) <= 1, "the span starts at frame \(lower), not 47488 ± 1")
        #expect(peaks.covered.first?.upperBound.count == 52_800 - 512)

        // 5 ms after the take start is less than the latency: frame -272 goes to 0.
        var near = live()
        let nearAdded = near.add(peak: 0.5, rms: 0.25, span: span(5, 50), latencyNanos: latency, now: later)
        #expect(nearAdded)
        #expect(near.covered == [Frames(0)..<Frames(2400 - 512)], "the span near the start: \(near.covered)")
    }

    // MARK: C6

    @Test func aGapStaysAGap() {
        var gap = live()
        gap.add(peak: 0.5, rms: 0.25, span: span(0, 1000), latencyNanos: 0, now: later)
        gap.add(peak: 0.5, rms: 0.25, span: span(2000, 3000), latencyNanos: 0, now: later)
        #expect(gap.covered == [Frames(0)..<Frames(48_000), Frames(96_000)..<Frames(144_000)])

        var touching = live()
        touching.add(peak: 0.5, rms: 0.25, span: span(0, 1000), latencyNanos: 0, now: later)
        touching.add(peak: 0.5, rms: 0.25, span: span(1000, 2000), latencyNanos: 0, now: later)
        #expect(touching.covered == [Frames(0)..<Frames(96_000)], "touching spans did not merge: \(touching.covered)")

        // A gap under one bin (2400 frames) is a rounding of the drain ends, so it merges.
        // 1_000_020_833 ns is frame 48000.99998, so frame 48001: a gap of one frame.
        var oneFrame = live()
        oneFrame.add(peak: 0.5, rms: 0.25, span: span(0, 1000), latencyNanos: 0, now: later)
        oneFrame.add(
            peak: 0.5, rms: 0.25, span: (start + 1_000_020_833)..<(start + 2_000_000_000), latencyNanos: 0, now: later)
        #expect(oneFrame.covered == [Frames(0)..<Frames(96_000)], "a gap of one frame stayed: \(oneFrame.covered)")

        // 1_049_979_167 ns is frame 50399.00002: a gap of 2399 frames merges.
        var underOneBin = live()
        underOneBin.add(peak: 0.5, rms: 0.25, span: span(0, 1000), latencyNanos: 0, now: later)
        underOneBin.add(
            peak: 0.5, rms: 0.25, span: (start + 1_049_979_167)..<(start + 2_000_000_000), latencyNanos: 0, now: later)
        #expect(
            underOneBin.covered == [Frames(0)..<Frames(96_000)], "a gap under one bin stayed: \(underOneBin.covered)")

        var oneBin = live()
        oneBin.add(peak: 0.5, rms: 0.25, span: span(0, 1000), latencyNanos: 0, now: later)
        oneBin.add(peak: 0.5, rms: 0.25, span: span(1050, 2000), latencyNanos: 0, now: later)
        #expect(
            oneBin.covered == [Frames(0)..<Frames(48_000), Frames(50_400)..<Frames(96_000)],
            "a gap of one bin merged: \(oneBin.covered)")
    }

    // MARK: The dirty start of slice 3 (F1)

    /// `addedFrom` is the lowest frame whose draw an add changed since the last clear: the start
    /// of the lowest bin that it touched, or the end of the covered range before its span (V1).
    @Test func addedFromIsTheLowestFrameWhoseDrawChanged() {
        var peaks = live()
        #expect(peaks.addedFrom == nil)
        peaks.add(peak: 0.5, rms: 0.25, span: span(1010, 1060), latencyNanos: 0, now: later)
        #expect(peaks.addedFrom == .zero, "no covered range before the first span: the take start")

        peaks.addedFrom = nil
        peaks.add(peak: 0.5, rms: 0.25, span: span(1060, 1110), latencyNanos: 0, now: later)
        #expect(peaks.addedFrom == Frames(50_400), "a span with no gap: the start of its lowest bin")
        peaks.add(peak: 0.5, rms: 0.25, span: span(500, 550), latencyNanos: 0, now: later)
        #expect(peaks.addedFrom == .zero, "a late span with no covered range before it")

        peaks.addedFrom = nil
        peaks.add(peak: 0.5, rms: 0.25, span: span(2000, 2050), latencyNanos: 0, now: later)
        #expect(peaks.addedFrom == Frames(53_280), "a span after a gap: the end of the range before it")
    }
}
