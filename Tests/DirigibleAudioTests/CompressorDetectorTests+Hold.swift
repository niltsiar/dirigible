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
}
