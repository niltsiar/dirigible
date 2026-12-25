import Accelerate
import Testing

@testable import DirigibleAudio

/// The residual suppressor and Strength (decision 0087 D6) after the canceller on `BleedFixture`: the
/// C3 bars of the run.
struct DebleedSuppressorTests {
    static let longRoom = BleedFixture(rt60: 0.6)
    static let longRoomRun = DebleedQualityTests.directions(mic: longRoom.mic, reference: longRoom.reference)

    static func suppressed(_ fixture: BleedFixture, _ error: [Float], _ estimate: [Float], strength: Int) -> [Float] {
        suppressed(error, estimate, reference: fixture.reference, strength: strength)
    }

    /// The suppressor at `strength`, with pushes of 1000 frames: not a whole count of hops.
    static func suppressed(_ error: [Float], _ estimate: [Float], reference: [Float], strength: Int) -> [Float] {
        let suppressor = BleedSuppressor(
            parameters: BleedCanceller.Parameters(sampleRate: BleedFixture.rate), strength: strength,
            reference: BleedArraySource(reference))
        var output: [Float] = []
        error.withUnsafeBufferPointer { error in
            estimate.withUnsafeBufferPointer { estimate in
                for start in stride(from: 0, to: error.count, by: 1000) {
                    let range = start..<min(start + 1000, error.count)
                    suppressor.push(
                        error: UnsafeBufferPointer(rebasing: error[range]),
                        estimate: UnsafeBufferPointer(rebasing: estimate[range])
                    ) { output.append(contentsOf: $0) }
                }
            }
        }
        suppressor.finish { output.append(contentsOf: $0) }
        return output
    }

    /// A false from the output of the block choice ends the stream at that block, so a cancel in the
    /// run outputs pass reads no more of the scratch. The near input: true to the end gives each block.
    @Test func chooseStopsAtFalseOutput() {
        let parameters = BleedCanceller.Parameters(sampleRate: BleedFixture.rate)
        let frames = parameters.blockSize * 10
        let scratch = BleedArrayScratch(
            error: [Float](repeating: 0.1, count: frames), estimate: [Float](repeating: 0, count: frames))
        func blocks(until stop: Int) -> Int {
            var calls = 0
            BleedCanceller.choose(
                [Bool](repeating: false, count: 10), forward: scratch, backward: scratch, frames: frames,
                parameters: parameters
            ) { _, _ in
                calls += 1
                return calls < stop
            }
            return calls
        }
        #expect(blocks(until: 3) == 3 && blocks(until: .max) == 10)
    }

    @Test func strengthZeroKeepsCancellerOutput() {
        let run = Self.longRoomRun
        #expect(Self.suppressed(Self.longRoom, run.output, run.estimate, strength: 0) == run.output)
    }

    @Test func strengthCutsMoreBleed() {
        let run = Self.longRoomRun
        let plain = Self.longRoom.erle(run.output)
        let strong = Self.longRoom.erle(Self.suppressed(Self.longRoom, run.output, run.estimate, strength: 10))
        #expect(strong - plain >= 1, "ERLE \(strong) dB at Strength 10, \(plain) dB at Strength 0")
    }

    @Test func strengthKeepsHostInDoubleTalk() {
        let fixture = BleedFixture(bleedDecibels: 10)
        let run = DebleedQualityTests.directions(mic: fixture.mic, reference: fixture.reference)
        let output = Self.suppressed(fixture, run.output, run.estimate, strength: 20)
        let doubleTalk = fixture.hostSISDR(output, in: BleedFixture.doubleTalk)
        #expect(doubleTalk >= 25, "double-talk SI-SDR \(doubleTalk) dB at Strength 20")
    }

    /// A tone at -20 dBFS as the output and as the estimate, so the gain sits at the Strength 20
    /// floor while the reference talks. The reference stops at 2 s. The Hilbert envelope changes by
    /// 3 dB or less over any 1 ms in the second around the edge; a gain step at one frame gives 5.5
    /// to 5.7 dB.
    @Test(arguments: [200.0, 1000.0])
    func runEdgeHasNoClick(hertz: Double) {
        let rate = BleedFixture.rate
        let (frames, edge, millisecond) = (4 * rate, 2 * rate, rate / 1000)
        let tone = (0..<frames).map { Float(0.1 * 2.0.squareRoot() * sin(2 * .pi * hertz * Double($0) / Double(rate))) }
        let reference = (0..<frames).map { $0 < edge ? Float(0.1 * sin(2 * .pi * 300 * Double($0) / Double(rate))) : 0 }
        let output = Self.suppressed(tone, tone, reference: reference, strength: 20)
        #expect(output.count == frames)
        let level = { (seconds: Range<Double>) in
            let range = Int(seconds.lowerBound * Double(rate))..<Int(seconds.upperBound * Double(rate))
            return 10 * log10(Double(vDSP.sumOfSquares(output[range])) / Double(vDSP.sumOfSquares(tone[range])))
        }
        let (floor, after) = (level(1.5..<1.75), level(2.5..<3))
        #expect(abs(floor + 20) <= 0.1, "\(hertz) Hz: level \(floor) dB before the edge")
        #expect(abs(after) <= 0.001, "\(hertz) Hz: level \(after) dB after the edge")
        let envelope = Self.envelope(Array(output[edge - rate..<edge + rate]))
        let step = (rate / 2..<3 * rate / 2).map { abs(envelope[$0 + millisecond] - envelope[$0]) }.largestError()!
        #expect(step <= 3, "\(hertz) Hz: the envelope changes by \(step) dB in 1 ms")
    }

    /// The Hilbert envelope in dB: the magnitude of the analytic signal, through a complex DFT of
    /// the power of 2 at or over the count.
    static func envelope(_ signal: [Float]) -> [Double] {
        let size = 1 << (Int.bitWidth - (signal.count - 1).leadingZeroBitCount)
        guard let forward = vDSP_DFT_zop_CreateSetupD(nil, vDSP_Length(size), .FORWARD),
            let inverse = vDSP_DFT_zop_CreateSetupD(forward, vDSP_Length(size), .INVERSE)
        else { fatalError("vDSP_DFT_zop_CreateSetupD failed for \(size) frames") }
        defer {
            vDSP_DFT_DestroySetupD(inverse)
            vDSP_DFT_DestroySetupD(forward)
        }
        let input = vDSP.floatToDouble(signal) + [Double](repeating: 0, count: size - signal.count)
        let zeros = [Double](repeating: 0, count: size)
        var (real, imaginary) = (zeros, zeros)
        vDSP_DFT_ExecuteD(forward, input, zeros, &real, &imaginary)
        for bin in 1..<size / 2 { (real[bin], imaginary[bin]) = (2 * real[bin], 2 * imaginary[bin]) }
        for bin in size / 2 + 1..<size { (real[bin], imaginary[bin]) = (0, 0) }
        var (analyticReal, analyticImaginary) = (zeros, zeros)
        vDSP_DFT_ExecuteD(inverse, real, imaginary, &analyticReal, &analyticImaginary)
        return (0..<signal.count).map {
            20 * log10(hypot(analyticReal[$0], analyticImaginary[$0]) / Double(size) + 1e-20)
        }
    }
}
