import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

extension CompressorDetectorTests {
    /// `vDSP_vswmax` writes up to N + W - 1 values for N outputs and a window of W (vDSP.h). The hold
    /// buffer of the track stage has them for a block of 514 grid frames and the noise gate hold of
    /// each rate (300, 600, and 1,200 grid frames), and the one of the record monitor for a push chunk
    /// of 66 grid frames and the hold of 192 kHz.
    @Test func theHoldBufferHoldsTheWindow() {
        for (rate, needed) in [(48_000, 813), (96_000, 1_113), (192_000, 1_713)] {
            let scratch = CompressorDetector.Scratch.allocate(sampleRate: rate)
            defer { scratch.deallocate() }
            let count = scratch.held.count
            #expect(count >= needed, "\(rate) Hz: the hold buffer is too small for the window")
        }
        let (mix, reader) = ListenMix.allocate()
        defer { ListenMix.deallocate(mix, reader) }
        for index in 0..<ListenMix.capacity {
            let count = reader.pointee.detectors[index].held.count
            #expect(count >= 1_265, "monitor entry \(index): the hold buffer is too small for the window")
        }
    }

    /// C3 d: a hold buffer of 514 values, a block of grid frames with no window, stops the process before
    /// the first run writes past its end.
    @Test func aShortHoldBufferStopsTheProcess() async {
        let child = await #expect(
            processExitsWith: .failure, observing: [\.standardErrorContent], "the detector takes a short hold buffer"
        ) {
            let full = CompressorDetector.Scratch.allocate(sampleRate: 48_000)
            let short = CompressorDetector.Scratch(
                boxLimit: full.boxLimit, holdLimit: full.holdLimit, gateHoldLimit: full.gateHoldLimit,
                powers: full.powers, sums: full.sums, reductions: full.reductions, openings: full.openings,
                held: UnsafeMutableBufferPointer(start: full.held.baseAddress, count: 514), levels: full.levels,
                gains: full.gains, picked: full.picked, work: full.work, result: full.result)
            let curve = try TrackCompressor.Amount(100).curve
            guard let parameters = CompressorDetector.Parameters(curve: curve, noiseGate: nil, sampleRate: 48_000)
            else { return }
            _ = CompressorDetector(parameters: parameters, scratch: short)
        }

        let reason = String(decoding: child?.standardErrorContent ?? [], as: UTF8.self)
        #expect(reason.contains("The hold buffer has the size"), "the process gave another reason")
    }
}
