import Accelerate
import Foundation
import Testing

@testable import DirigibleAudio

/// The speed and memory of one debleed run (decision 0087, C8 of the bleed run) in an optimized
/// build (`make bench FILTER=DebleedBenchmark`): the drift passes, both directions of the canceller
/// with the scratch in files, and the suppressor at Strength 10, on a 60 min mono pair at 48 kHz.
/// The pair loops the 180 s `BleedFixture` set, and the reference runs 20 ppm fast, so the drift
/// passes have a drift to find. The time of a run is the median of 3, at 0.1 x real time or less.
/// The peak footprint of the 60 min runs is at most 16 MiB over the peak of a 10 min run that comes
/// first. A debug build runs 1 min and 3 min once and only prints.
struct DebleedBenchmark {
    #if DEBUG
        static let (short, long, runs) = (60, 180, 1)
    #else
        static let (short, long, runs) = (600, 3600, 3)
    #endif

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func anHourRunFitsTheBounds() throws {
        let fixture = BleedFixture()
        let first = try Self.run(seconds: Self.short, mic: fixture.mic, reference: fixture.reference)
        var (times, passes, peak) = ([Duration](), [first.passes], UInt64(0))
        for _ in 0..<Self.runs {
            let run = try Self.run(seconds: Self.long, mic: fixture.mic, reference: fixture.reference)
            (times, passes, peak) = (times + [run.time], passes + [run.passes], max(peak, run.peak))
        }
        let seconds = { (time: Duration) in
            Double(time.components.seconds) + Double(time.components.attoseconds) * 1e-18
        }
        let median = times.sorted()[times.count / 2]
        let (ratio, growth) = (seconds(median) / Double(Self.long), Int64(peak) - Int64(first.peak))
        print(
            "DebleedBenchmark: debleed of a \(Self.long / 60) min run in \(String(format: "%.3f", seconds(median))) "
                + "seconds: median of [\(times.map { String(format: "%.3f", seconds($0)) }.joined(separator: ", "))], "
                + "peak footprint \(peak >> 20) MiB")
        print(
            "DebleedBenchmark: \(String(format: "%.4f", ratio)) x real time; drift passes of each run \(passes); "
                + "footprint growth \(growth >> 20) MiB over the \(Self.short / 60) min run "
                + "(peaks \(first.peak >> 20) and \(peak >> 20) MiB)")
        #if !DEBUG
            #expect(ratio <= 0.1, "\(ratio) x real time")
            #expect(growth <= 16 << 20, "footprint growth \(growth >> 20) MiB")
        #endif
    }

    /// One run of `seconds`: the drift loop, then `cancel` on the reference at the fit and the
    /// suppressor. Returns the time, the count of drift passes, and the largest footprint that the
    /// source reads saw.
    static func run(
        seconds: Int, mic: [Float], reference: [Float]
    ) throws -> (time: Duration, passes: Int, peak: UInt64) {
        let (rate, frames) = (BleedFixture.rate, seconds * BleedFixture.rate)
        let parameters = BleedCanceller.Parameters(sampleRate: rate)
        let scratch = TestTemp.root.appending(path: "debleed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let meter = FootprintMeter()
        let micSource = LoopedSource(table: mic, frames: frames, drift: 0, meter: meter)
        let referenceSource = LoopedSource(table: reference, frames: frames, drift: 20e-6, meter: meter)
        let clock = ContinuousClock()
        let start = clock.now
        var (passes, resampled) = (0, [Double: BleedScratchFile]())
        let outcome = try BleedDrift.settle(frames: frames, sampleRate: rate) { fit throws(BleedScratchFault) in
            passes += 1
            guard fit != 0 else {
                return try BleedDrift.measure(
                    mic: micSource, reference: referenceSource, parameters: parameters, scratch: scratch)
            }
            let file = try BleedDrift.resample(referenceSource, sampleRate: rate, drift: fit, scratch: scratch)
            resampled[fit] = file
            return try BleedDrift.measure(mic: micSource, reference: file, parameters: parameters, scratch: scratch)
        }
        #expect(outcome != .finding, "the drift loop found no fit in \(passes) passes")
        let fit = if case .fit(let fit) = outcome { fit } else { 0.0 }
        let written: Int
        if let file = resampled[fit] {
            resampled = [fit: file]
            written = try debleed(mic: micSource, reference: file, parameters: parameters, scratch: scratch)
        } else {
            resampled.removeAll()
            written = try debleed(mic: micSource, reference: referenceSource, parameters: parameters, scratch: scratch)
        }
        let time = clock.now - start
        #expect(written == frames, "the run wrote \(written) of \(frames) frames")
        return (time, passes, meter.peak)
    }

    /// `cancel` with the scratch in files, and the suppressor at Strength 10. Returns the count of
    /// output frames.
    static func debleed(
        mic: some BleedBlockSource, reference: some BleedBlockSource, parameters: BleedCanceller.Parameters,
        scratch: URL
    ) throws -> Int {
        var (forward, backward) = (try BleedFileScratch(in: scratch), try BleedFileScratch(in: scratch))
        let suppressor = BleedSuppressor(parameters: parameters, strength: 10, reference: reference)
        var written = 0
        BleedCanceller.cancel(
            mic: mic, reference: reference, parameters: parameters, forward: &forward, backward: &backward
        ) { error, estimate in
            suppressor.push(error: error, estimate: estimate) { written += $0.count }
        }
        suppressor.finish { written += $0.count }
        for scratch in [forward, backward] {
            #expect(scratch.writeFault == nil && scratch.readFault == nil, "scratch fault")
        }
        return written
    }
}

/// The largest physical footprint that its samples saw.
private final class FootprintMeter {
    private(set) var peak: UInt64 = 0
    private var reads = 0

    /// Samples the footprint at every 256th call.
    func read() {
        reads += 1
        guard reads % 256 == 0 else { return }
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        if status == 0 { peak = max(peak, info.ri_phys_footprint) }
    }
}

/// A block source of any length that loops `table`, read at frame k x (1 + drift) with a linear
/// interpolation. Its memory does not grow with its length.
private struct LoopedSource: BleedBlockSource {
    let table: [Float]
    let frames: Int
    let drift: Double
    let meter: FootprintMeter

    func read(_ range: Range<Int>, into buffer: UnsafeMutableBufferPointer<Float>) {
        meter.read()
        let count = table.count
        table.withUnsafeBufferPointer { table in
            for (index, frame) in range.enumerated() {
                let position = Double(frame) * (1 + drift)
                let whole = Int(position)
                let part = Float(position - Double(whole))
                let (this, next) = (table[whole % count], table[(whole + 1) % count])
                buffer[index] = this + part * (next - this)
            }
        }
    }
}
