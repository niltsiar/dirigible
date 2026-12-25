import AVFoundation
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The speed and memory of one debleed run (decision 0087, C8 of the bleed run) in an optimized
/// build (`make bench FILTER=DebleedBenchmark`): the analysis of a debleed level (the lag, the drift
/// passes, and both directions of the canceller) and its output at Strength 10, on a take with a
/// 60 min mono pair at 48 kHz. The pair loops the 180 s `BleedFixture` set, and the reference runs
/// 20 ppm fast, so the drift passes have a drift to find. The time of a run is the median of 3, at
/// 0.1 x real time or less. The peak footprint of the 60 min runs is at most 16 MiB over the peak of
/// a 10 min run that comes first. A debug build runs 1 min and 3 min once and prints these two.
struct DebleedBenchmark {
    #if DEBUG
        static let (short, long, runs) = (60, 180, 1)
    #else
        static let (short, long, runs) = (600, 3600, 3)
    #endif

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func anHourRunFitsTheBounds() throws {
        let fixture = BleedFixture()
        let (first, take) = (try Take(fixture, seconds: Self.short), try Take(fixture, seconds: Self.long))
        defer { for take in [first, take] { try? FileManager.default.removeItem(at: take.package) } }
        let base = try first.run().peak
        var (times, peak) = ([Duration](), UInt64(0))
        for _ in 0..<Self.runs {
            let run = try take.run()
            #expect(run.directions == 2, "the run has \(run.directions) directions")
            (times, peak) = (times + [run.time], max(peak, run.peak))
        }
        let seconds = { (time: Duration) in time / .seconds(1) }
        let median = times.sorted()[times.count / 2]
        let (ratio, growth) = (seconds(median) / Double(Self.long), Int64(peak) - Int64(base))
        print(
            "DebleedBenchmark: debleed of a \(Self.long / 60) min run in \(String(format: "%.3f", seconds(median))) "
                + "seconds: median of [\(times.map { String(format: "%.3f", seconds($0)) }.joined(separator: ", "))], "
                + "peak footprint \(peak >> 20) MiB")
        print(
            "DebleedBenchmark: \(String(format: "%.4f", ratio)) x real time; "
                + "footprint growth \(growth >> 20) MiB over the \(Self.short / 60) min run "
                + "(peaks \(base >> 20) and \(peak >> 20) MiB)")
        #if !DEBUG
            #expect(ratio <= 0.1, "\(ratio) x real time")
            #expect(growth <= 16 << 20, "footprint growth \(growth >> 20) MiB")
        #endif
    }

    /// A package with a mic clip and the take files of the mic and of the call.
    private struct Take {
        let session: Session
        let package: URL
        let frames: Int

        init(_ bleed: BleedFixture, seconds: Int) throws {
            frames = seconds * BleedFixture.rate
            var fixture = try DebleedRequestTests.Fixture()
            try fixture.add(take: 1, arm: 1, frames: frames, uid: "usb", on: "mic")
            try fixture.add(take: 1, arm: 2, frames: frames, uid: DebleedRequestTests.Fixture.tap, on: "call")
            session = fixture.session
            package = try fixture.package([:])
            try fixture.writeAnchors(in: package)
            let clips = package.appending(path: clipsFolderName)
            for (name, table, drift) in [
                ("take1-1-1.wav", bleed.mic, 0.0), ("take1-2-1.wav", bleed.reference, 20e-6),
            ] {
                try writeWAV(clips.appending(path: name), length: frames) { looped(table, $0, drift: drift) }
            }
        }

        /// The analysis and the output of the mic clip. Returns the time, the largest footprint that
        /// the cancel reads saw, and the count of canceller directions.
        func run() throws -> (time: Duration, peak: UInt64, directions: Int) {
            let resolved = try DebleedLevelTests.request().resolved(["take1-1-1"], in: session, package: package)
            let debleed = try #require(resolved.treatment.debleed)
            let scratch = try makeDebleedScratch(in: package)
            defer { try? FileManager.default.removeItem(at: scratch) }
            let meter = FootprintMeter()
            let clock = ContinuousClock()
            let start = clock.now
            let analysis = try debleedAnalysis(
                ["take1-1-1"], debleed, of: session, in: package, scratch: scratch, progress: { _ in },
                isCancelled: { meter.read() })
            let outputs = try analysis.outputs(decibels: 10, isCancelled: { meter.read() })
            let time = clock.now - start
            let output = try #require(outputs["take1-1-1"], "no output, skipped: \(analysis.skipped)")
            let written = try AVAudioFile(forReading: output.url).length
            #expect(written == Int64(frames), "the run wrote \(written) of \(frames) frames")
            return (time, meter.peak, analysis.runs[0].channels[0].count)
        }
    }
}

/// The largest physical footprint that its samples saw.
private final class FootprintMeter: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (reads: 0, peak: UInt64(0)))

    var peak: UInt64 { state.withLock { $0.peak } }

    /// The cancel read of a run, which it never cancels. Samples the footprint at every 16th call.
    func read() -> Bool {
        state.withLock { state in
            state.reads += 1
            guard state.reads % 16 == 0 else { return }
            var info = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
                }
            }
            if status == 0 { state.peak = max(state.peak, info.ri_phys_footprint) }
        }
        return false
    }
}

/// The frames `range` of a loop of `table`, read at frame k x (1 + drift) with a linear interpolation.
private func looped(_ table: [Float], _ range: Range<Int>, drift: Double) -> [Float] {
    range.map { frame in
        let position = Double(frame) * (1 + drift)
        let whole = Int(position)
        let (this, next) = (table[whole % table.count], table[(whole + 1) % table.count])
        return this + Float(position - Double(whole)) * (next - this)
    }
}
