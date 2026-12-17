import AVFoundation
import Accelerate

/// The drift pass of decision 0087: the clock drift of the reference against the mic, measured
/// from the filter of pass 1. A drift is a lag that grows along the pair, in lag frames per frame.
enum BleedDrift {
    /// What the drift loop gives a pair.
    enum Outcome: Equatable {
        /// Resample the reference at this drift; 0 keeps the reference as it is.
        case fit(Double)
        /// No pass settled, and the least drift left is over the quality bar: the pair does not render.
        case finding
    }

    /// One drift pass on the reference resampled at a fit.
    struct Measure {
        /// The drift found in the resampled reference.
        let drift: Double
        /// The pass 1 error energy of the pair.
        let errorEnergy: Double
    }

    /// The loop of R4. Each pass measures the reference resampled at the summed fit. A pass settles
    /// when it finds 0.025 ms or less over the pair. After 3 passes with no settle, the fit of the
    /// pass that found the least drift renders when that drift is 0.05 ms or less. A fit stands
    /// only when its pass 1 error energy is under that of the first pass; else the drift is 0, so a
    /// path step that reads as drift keeps the reference.
    static func settle(frames: Int, sampleRate: Int, measure: (_ fit: Double) -> Measure) -> Outcome {
        let millisecond = Double(sampleRate) / 1000 / Double(frames)
        var (total, first) = (0.0, Double?.none)
        var best: (left: Double, fit: Double, energy: Double)?
        for _ in 0..<3 {
            let found = measure(total)
            let base = first ?? found.errorEnergy
            first = base
            if abs(found.drift) < best?.left ?? .infinity { best = (abs(found.drift), total, found.errorEnergy) }
            if abs(found.drift) <= 0.025 * millisecond { return .fit(found.errorEnergy < base ? total : 0) }
            total += found.drift
        }
        guard let best, let first, best.left <= 0.05 * millisecond else { return .finding }
        return .fit(best.energy < first ? best.fit : 0)
    }

    /// Pass 1 on the pair with a snapshot of the foreground filter each 2 s. A snapshot counts when
    /// the reference talks in half or more of its blocks. The lag of each counted snapshot against
    /// the middle one is the peak of a GCC-PHAT from 300 Hz to 4 kHz, upsampled by 8; the drift is
    /// the median of the slopes of all lag pairs.
    static func measure(
        mic: some BleedBlockSource, reference: some BleedBlockSource, parameters: BleedCanceller.Parameters
    ) -> Measure {
        let size = parameters.blockSize
        let every = Int((2 * Double(parameters.sampleRate) / Double(size)).rounded())
        let speech = BleedCanceller.speechBlocks(reference, parameters)
        let transforms = Transforms(parameters: parameters)
        var (energy, snapshots) = (0.0, [(time: Double, response: [Float])]())
        _ = BleedCanceller.pass(
            mic: mic, reference: reference, parameters: parameters, snapshotEvery: every,
            output: { error, _ in energy += Double(vDSP.sumOfSquares(error)) },
            snapshotted: { block, weights in
                guard 2 * speech[block + 1 - every...block].filter({ $0 }).count >= every else { return }
                snapshots.append(((Double(block) + 0.5) * Double(size), transforms.response(weights)))
            })
        guard snapshots.count >= 2 else { return Measure(drift: 0, errorEnergy: energy) }
        let middle = transforms.spectrum(snapshots[snapshots.count / 2].response)
        let lags = snapshots.map { transforms.lag(transforms.spectrum($0.response), against: middle) }
        var slopes: [Double] = []
        for later in lags.indices {
            for earlier in 0..<later {
                slopes.append((lags[later] - lags[earlier]) / (snapshots[later].time - snapshots[earlier].time))
            }
        }
        slopes.sort()
        let half = slopes.count / 2
        return Measure(
            drift: slopes.count % 2 == 1 ? slopes[half] : (slopes[half - 1] + slopes[half]) / 2, errorEnergy: energy)
    }

    /// `samples` read at frame `k x (1 - drift)` for each frame k, through the sample rate converter
    /// of `ClipConversion` at the source rate `rate x (1 - drift)`: the lag grows by `drift` frames
    /// per frame. The output has the frame count of the input.
    static func resample(_ samples: [Float], sampleRate: Int, drift: Double) -> [Float] {
        guard drift != 0 else { return samples }
        let capacity: AVAudioFrameCount = 4096
        guard let from = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate) * (1 - drift), channels: 1),
            let to = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 1),
            let converter = AVAudioConverter(from: from, to: to),
            let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: capacity),
            let written = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: capacity)
        else { preconditionFailure("a mono float format converts at any rate") }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Normal
        // The converter calls the block on this thread, inside `convert`.
        nonisolated(unsafe) let fed = input
        nonisolated(unsafe) var read = 0
        var (output, status) = ([Float](), AVAudioConverterOutputStatus.haveData)
        output.reserveCapacity(samples.count)
        while status == .haveData && output.count < samples.count {
            status = converter.convert(to: written, error: nil) { _, inputStatus in
                guard read < samples.count else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                let count = min(Int(capacity), samples.count - read)
                _ = UnsafeMutableBufferPointer(start: fed.floatChannelData![0], count: count)
                    .update(fromContentsOf: samples[read..<read + count])
                fed.frameLength = AVAudioFrameCount(count)
                read += count
                inputStatus.pointee = .haveData
                return fed
            }
            let block = UnsafeBufferPointer(start: written.floatChannelData![0], count: Int(written.frameLength))
            output.append(contentsOf: block)
        }
        precondition(status != .error, "the converter of a mono float format does not fail")
        return Array((output + repeatElement(0, count: max(0, samples.count - output.count))).prefix(samples.count))
    }
}

extension BleedDrift {
    /// The DFT setups of the drift measure: the inverse of a filter partition (2N frames), and the
    /// correlation (P frames, a power of 2 of twice the filter span or more) and its upsampled
    /// inverse (8P frames).
    private final class Transforms {
        private let n: Int
        private let m: Int
        private let size: Int
        private let low: Int
        private let high: Int
        private let partition, forward, upsampled: vDSP_DFT_Setup

        init(parameters: BleedCanceller.Parameters) {
            (n, m) = (parameters.blockSize, parameters.partitions)
            size = 1 << (Int.bitWidth - (2 * n * m - 1).leadingZeroBitCount)
            low = Int((300 * Double(size) / Double(parameters.sampleRate)).rounded(.up))
            high = Int(4000 * Double(size) / Double(parameters.sampleRate))
            guard let partition = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(2 * n), .INVERSE),
                let forward = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(size), .FORWARD),
                let upsampled = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(8 * size), .INVERSE)
            else { fatalError("vDSP_DFT_zrop_CreateSetup failed for the drift measure") }
            (self.partition, self.forward, self.upsampled) = (partition, forward, upsampled)
        }

        deinit {
            vDSP_DFT_DestroySetup(upsampled)
            vDSP_DFT_DestroySetup(forward)
            vDSP_DFT_DestroySetup(partition)
        }

        /// The impulse response of the weights: the first N frames of the inverse DFT of each partition.
        func response(_ weights: BleedCanceller.Weights) -> [Float] {
            var response = [Float](repeating: 0, count: n * m)
            var (real, imaginary) = ([Float](repeating: 0, count: n), [Float](repeating: 0, count: n))
            var time = [Float](repeating: 0, count: 2 * n)
            for block in 0..<m {
                let slice = block * n..<block * n + n
                weights.real[slice].withUnsafeBufferPointer { inReal in
                    weights.imaginary[slice].withUnsafeBufferPointer { inImaginary in
                        vDSP_DFT_Execute(partition, inReal.baseAddress!, inImaginary.baseAddress!, &real, &imaginary)
                    }
                }
                interleave(&real, &imaginary, into: &time)
                response[slice] = time[0..<n]
            }
            return response
        }

        /// The packed DFT of `response`, padded to P frames.
        func spectrum(_ response: [Float]) -> (real: [Float], imaginary: [Float]) {
            var time = response + [Float](repeating: 0, count: size - response.count)
            var (real, imaginary) = ([Float](repeating: 0, count: size / 2), [Float](repeating: 0, count: size / 2))
            real.withUnsafeMutableBufferPointer { real in
                imaginary.withUnsafeMutableBufferPointer { imaginary in
                    var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                    time.withUnsafeMutableBytes {
                        vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(size / 2))
                    }
                    vDSP_DFT_Execute(forward, split.realp, split.imagp, split.realp, split.imagp)
                }
            }
            return (real, imaginary)
        }

        /// The lag in frames of `spectrum` against `middle`, from the peak of the cross spectrum with
        /// unit magnitude in the band and 0 outside it. The filter holds fixed energy outside the
        /// band of the path, which pins a plain correlation at lag 0.
        func lag(
            _ spectrum: (real: [Float], imaginary: [Float]), against middle: (real: [Float], imaginary: [Float])
        ) -> Double {
            var (real, imaginary) = ([Float](repeating: 0, count: 4 * size), [Float](repeating: 0, count: 4 * size))
            for bin in low...high {
                let (a, b) = (spectrum.real[bin], spectrum.imaginary[bin])
                let (c, d) = (middle.real[bin], -middle.imaginary[bin])
                let (x, y) = (a * c - b * d, a * d + b * c)
                let magnitude = (x * x + y * y).squareRoot() + 1e-30
                (real[bin], imaginary[bin]) = (x / magnitude, y / magnitude)
            }
            real.withUnsafeMutableBufferPointer { real in
                imaginary.withUnsafeMutableBufferPointer { imaginary in
                    let (r, i) = (real.baseAddress!, imaginary.baseAddress!)
                    vDSP_DFT_Execute(upsampled, r, i, r, i)
                }
            }
            var time = [Float](repeating: 0, count: 8 * size)
            interleave(&real, &imaginary, into: &time)
            var (peak, index): (Float, vDSP_Length) = (0, 0)
            vDSP_maxvi(time, 1, &peak, &index, vDSP_Length(time.count))
            let frame = Int(index) > 4 * size ? Int(index) - 8 * size : Int(index)
            return Double(frame) / 8
        }

        private func interleave(_ real: inout [Float], _ imaginary: inout [Float], into time: inout [Float]) {
            real.withUnsafeMutableBufferPointer { real in
                imaginary.withUnsafeMutableBufferPointer { imaginary in
                    var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                    time.withUnsafeMutableBytes {
                        let interleaved = $0.bindMemory(to: DSPComplex.self).baseAddress!
                        vDSP_ztoc(&split, 1, interleaved, 2, vDSP_Length(real.count))
                    }
                }
            }
        }
    }
}
