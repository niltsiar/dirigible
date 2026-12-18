import Accelerate

/// The residual suppressor of decision 0087 D6 on the canceller output and its filter estimate, in
/// the order of the run. Frames of N, hop N/2, take a periodic Hann window, and the overlap-add
/// divides by the sum of the squared windows (`stft` and `istft` of the numpy design). While the
/// reference talks, each bin gets the Wiener gain 1 - leak x |Y|^2 / |E|^2 of the smoothed powers,
/// at least the floor of -Strength dB. The leak is the regression of the error power variations on
/// the estimate power variations. At each edge of a reference speech run, the gain moves between 1
/// and the gain of the run over 4 hops. A hop with a gain of 1 in both of its frames is the input
/// sample for sample.
final class BleedSuppressor {
    private let n: Int
    private let hop: Int
    private let weight: Float
    private let floor: Float
    /// Strength 0: the output is the input.
    private let keepsInput: Bool
    private let reference: any BleedBlockSource
    private let forwardSetup: vDSP_DFT_Setup
    private let inverseSetup: vDSP_DFT_Setup
    /// The periodic Hann window, and the synthesis window: the window over the sum of the squared
    /// windows of the two frames at each frame, times the 1 / 2N of the vDSP transform pair.
    private let window, synthesis: UnsafeMutablePointer<Float>
    /// The input frames of the next analysis frame: N frames of the output, the estimate, and the
    /// reference. A push fills the second half.
    private let error, estimate, talk: UnsafeMutablePointer<Float>
    /// Scratch of N frames, and the second half of the last synthesis frame.
    private let time, tail: UnsafeMutablePointer<Float>
    /// Spectra of N / 2 packed bins.
    private let real, imaginary, estimateReal, estimateImaginary: UnsafeMutablePointer<Float>
    /// Vectors of N / 2 + 1 bins.
    private let errorPower, estimatePower, errorSmooth, estimateSmooth, errorAverage, estimateAverage,
        errorVariation, estimateVariation, gain: UnsafeMutablePointer<Float>
    private let windowEnergy: Float
    private var (pey, pyy) = (1e-12, 1e-12)
    private var started = false
    /// The share of the gain of the run, from 0 to 1 in steps of 1/5 for each frame.
    private var activity: Float = 0
    /// The last frame had a gain of 1 in each bin.
    private var unity = true
    private var (filled, pushed, emitted, analyzed) = (0, 0, 0, 0)

    /// `strength`: the floor in dB under 1, from 0 to 20. At 0 the output is the input.
    init(parameters: BleedCanceller.Parameters, strength: Int, reference: some BleedBlockSource) {
        precondition((0...20).contains(strength), "Strength is 0 to 20 dB")
        (n, hop) = (parameters.blockSize, parameters.blockSize / 2)
        weight = Float(parameters.suppressorWeight)
        floor = Float(pow(10, -Double(strength) / 20))
        keepsInput = strength == 0
        self.reference = reference
        guard let forwardSetup = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(n), .FORWARD),
            let inverseSetup = vDSP_DFT_zrop_CreateSetup(forwardSetup, vDSP_Length(n), .INVERSE)
        else { fatalError("vDSP_DFT_zrop_CreateSetup failed for \(n) frames") }
        (self.forwardSetup, self.inverseSetup) = (forwardSetup, inverseSetup)
        let zeroed = { (count: Int) -> UnsafeMutablePointer<Float> in
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: count)
            pointer.initialize(repeating: 0, count: count)
            return pointer
        }
        let (n, hop) = (n, hop)
        (window, synthesis, error, estimate, talk, time) = (
            zeroed(n), zeroed(n), zeroed(n), zeroed(n), zeroed(n), zeroed(n)
        )
        (tail, real, imaginary, estimateReal, estimateImaginary) = (
            zeroed(hop), zeroed(hop), zeroed(hop), zeroed(hop), zeroed(hop)
        )
        (errorPower, estimatePower, errorSmooth, estimateSmooth) = (
            zeroed(hop + 1), zeroed(hop + 1), zeroed(hop + 1), zeroed(hop + 1)
        )
        (errorAverage, estimateAverage, errorVariation, estimateVariation, gain) = (
            zeroed(hop + 1), zeroed(hop + 1), zeroed(hop + 1), zeroed(hop + 1), zeroed(hop + 1)
        )
        for frame in 0..<n { window[frame] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(frame) / Double(n))) }
        for frame in 0..<n {
            let (this, other) = (window[frame], window[(frame + hop) % n])
            synthesis[frame] = this / (this * this + other * other) / Float(2 * n)
        }
        var energy: Float = 0
        vDSP_svesq(window, 1, &energy, vDSP_Length(n))
        windowEnergy = energy
    }

    deinit {
        for pointer in [
            window, synthesis, error, estimate, talk, time, tail, real, imaginary, estimateReal, estimateImaginary,
            errorPower, estimatePower, errorSmooth, estimateSmooth, errorAverage, estimateAverage, errorVariation,
            estimateVariation, gain,
        ] { pointer.deallocate() }
        vDSP_DFT_DestroySetup(inverseSetup)
        vDSP_DFT_DestroySetup(forwardSetup)
    }

    /// Takes the next frames of the canceller output and its estimate. `output` gets each output
    /// frame once it is final, in order.
    func push(
        error input: UnsafeBufferPointer<Float>, estimate inputEstimate: UnsafeBufferPointer<Float>,
        output: (UnsafeBufferPointer<Float>) -> Void
    ) {
        precondition(input.count == inputEstimate.count, "one estimate frame for each output frame")
        guard !keepsInput else {
            output(input)
            return
        }
        var done = 0
        while done < input.count {
            let (count, at) = (min(hop - filled, input.count - done), hop + filled)
            (error + at).update(from: input.baseAddress! + done, count: count)
            (estimate + at).update(from: inputEstimate.baseAddress! + done, count: count)
            (talk + at).update(repeating: 0, count: count)
            let span = pushed..<min(pushed + count, reference.frames)
            if !span.isEmpty { reference.read(span, into: UnsafeMutableBufferPointer(start: talk + at, count: count)) }
            (done, filled, pushed) = (done + count, filled + count, pushed + count)
            if filled == hop { analyze(end: .max, output: output) }
        }
    }

    /// Gives `output` the rest of the output frames: as many frames in all as the pushes took.
    func finish(output: (UnsafeBufferPointer<Float>) -> Void) {
        guard !keepsInput else { return }
        let end = pushed
        while emitted < end {
            for buffer in [error, estimate, talk] { (buffer + hop + filled).update(repeating: 0, count: hop - filled) }
            analyze(end: end, output: output)
        }
    }

    /// One analysis frame: the gain, the synthesis, and the output of the hop before its center.
    private func analyze(end: Int, output: (UnsafeBufferPointer<Float>) -> Void) {
        let bins = vDSP_Length(hop + 1)
        transform(error, into: real, imaginary)
        transform(estimate, into: estimateReal, estimateImaginary)
        powers(real, imaginary, into: errorPower)
        powers(estimateReal, estimateImaginary, into: estimatePower)
        if !started {
            for (smooth, power) in [
                (errorSmooth, errorPower), (estimateSmooth, estimatePower), (errorAverage, errorPower),
                (estimateAverage, estimatePower),
            ] { smooth.update(from: power, count: hop + 1) }
            started = true
        }
        var (keep, take) = (1 - weight, weight)
        vDSP_vsmsma(errorSmooth, 1, &keep, errorPower, 1, &take, errorSmooth, 1, bins)
        vDSP_vsmsma(estimateSmooth, 1, &keep, estimatePower, 1, &take, estimateSmooth, 1, bins)
        (keep, take) = (0.98, 0.02)
        vDSP_vsmsma(errorAverage, 1, &keep, errorPower, 1, &take, errorAverage, 1, bins)
        vDSP_vsmsma(estimateAverage, 1, &keep, estimatePower, 1, &take, estimateAverage, 1, bins)
        vDSP_vsub(errorAverage, 1, errorPower, 1, errorVariation, 1, bins)
        vDSP_vsub(estimateAverage, 1, estimatePower, 1, estimateVariation, 1, bins)
        var (cross, square, talkEnergy): (Float, Float, Float) = (0, 0, 0)
        vDSP_dotpr(errorVariation, 1, estimateVariation, 1, &cross, bins)
        vDSP_dotpr(estimateVariation, 1, estimateVariation, 1, &square, bins)
        pey = 0.98 * pey + 0.02 * Double(cross)
        pyy = 0.98 * pyy + 0.02 * Double(square)
        let leak = Float(min(max(pey / max(pyy, 1e-20), 0.005), 1))
        vDSP_vmul(talk, 1, window, 1, time, 1, vDSP_Length(n))
        vDSP_svesq(time, 1, &talkEnergy, vDSP_Length(n))
        activity = talkEnergy > 1e-4 * windowEnergy ? min(1, activity + 0.2) : max(0, activity - 0.2)
        if activity > 0 {
            for bin in 0...hop {
                let wiener = max(1 - leak * estimateSmooth[bin] / (errorSmooth[bin] + 1e-30), floor)
                gain[bin] = 1 - activity * (1 - wiener)
            }
            vDSP_vmul(real + 1, 1, gain + 1, 1, real + 1, 1, vDSP_Length(hop - 1))
            vDSP_vmul(imaginary + 1, 1, gain + 1, 1, imaginary + 1, 1, vDSP_Length(hop - 1))
            (real[0], imaginary[0]) = (real[0] * gain[0], imaginary[0] * gain[hop])
        }
        vDSP_DFT_Execute(inverseSetup, real, imaginary, real, imaginary)
        var split = DSPSplitComplex(realp: real, imagp: imaginary)
        time.withMemoryRebound(to: DSPComplex.self, capacity: hop) { vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(hop)) }
        vDSP_vmul(time, 1, synthesis, 1, time, 1, vDSP_Length(n))
        if analyzed > 0 {
            // The overlap-add gives the input only within the rounding of the transforms.
            if unity && activity == 0 {
                tail.update(from: error, count: hop)
            } else {
                vDSP_vadd(tail, 1, time, 1, tail, 1, vDSP_Length(hop))
            }
            let count = min(hop, end - emitted)
            output(UnsafeBufferPointer(start: tail, count: count))
            emitted += count
        }
        tail.update(from: time + hop, count: hop)
        unity = activity == 0
        for buffer in [error, estimate, talk] { buffer.update(from: buffer + hop, count: hop) }
        (filled, analyzed) = (0, analyzed + 1)
    }

    /// The DFT of `input` times the window, in the packed form of `vDSP_DFT_zrop`.
    private func transform(
        _ input: UnsafeMutablePointer<Float>, into real: UnsafeMutablePointer<Float>,
        _ imaginary: UnsafeMutablePointer<Float>
    ) {
        vDSP_vmul(input, 1, window, 1, time, 1, vDSP_Length(n))
        var split = DSPSplitComplex(realp: real, imagp: imaginary)
        time.withMemoryRebound(to: DSPComplex.self, capacity: hop) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(hop)) }
        vDSP_DFT_Execute(forwardSetup, real, imaginary, real, imaginary)
    }

    /// The power of each of the N / 2 + 1 bins of a packed spectrum.
    private func powers(
        _ real: UnsafeMutablePointer<Float>, _ imaginary: UnsafeMutablePointer<Float>,
        into bins: UnsafeMutablePointer<Float>
    ) {
        var split = DSPSplitComplex(realp: real + 1, imagp: imaginary + 1)
        vDSP_zvmags(&split, 1, bins + 1, 1, vDSP_Length(hop - 1))
        (bins[0], bins[hop]) = (real[0] * real[0], imaginary[0] * imaginary[0])
    }
}
