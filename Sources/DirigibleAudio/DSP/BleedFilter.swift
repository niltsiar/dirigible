// The filter rules of this file (the learning rate, the leak estimate, the foreground and
// background filter pair, and the start step) are ported from SpeexDSP `libspeexdsp/mdf.c`,
// which carries this notice:
//
// Copyright (C) 2003-2008 Jean-Marc Valin
//
// Redistribution and use in source and binary forms, with or without modification, are permitted
// provided that the following conditions are met:
//
// 1. Redistributions of source code must retain the above copyright notice, this list of
// conditions and the following disclaimer.
//
// 2. Redistributions in binary form must reproduce the above copyright notice, this list of
// conditions and the following disclaimer in the documentation and/or other materials provided
// with the distribution.
//
// 3. The name of the author may not be used to endorse or promote products derived from this
// software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES,
// INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A
// PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY DIRECT,
// INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED
// TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
// LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
// THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

import Accelerate

/// The state of one pass: the background filter W that adapts and the foreground filter F that
/// writes the output (`TWO_PATH` of `mdf.c`). Each spectrum is at the scale of a unit DFT of 2N
/// frames, in the packed form of `vDSP_DFT_zrop`: the real DC bin in `real[0]` and the real
/// Nyquist bin in `imaginary[0]`. A vector of bins has N + 1 values, the Nyquist bin last.
final class BleedFilter {
    private let n: Int
    private let m: Int
    private let forwardSetup: vDSP_DFT_Setup
    private let inverseSetup: vDSP_DFT_Setup
    private let sampleRate: Double
    /// W, F, and the reference spectra X of the last M blocks, M x N each.
    private let wReal, wImaginary, fReal, fImaginary, xReal, xImaginary: UnsafeMutablePointer<Float>
    /// The slot of X of the newest block; X of block k back is at `(head + k) % m`.
    private var head = 0
    /// Scratch of 2N frames, and the scratch spectra.
    private let time, inverseReal, inverseImaginary: UnsafeMutablePointer<Float>
    private let eReal, eImaginary, yReal, yImaginary, gReal, gImaginary, zReal, zImaginary: UnsafeMutablePointer<Float>
    /// Blocks of N frames.
    private let previous, background, foreground, error, out, ramp: UnsafeMutablePointer<Float>
    /// Vectors of N + 1 bins.
    private let errorPower, echoPower, referencePower, power, errorAverage, echoAverage, stepSize, residual,
        scratch: UnsafeMutablePointer<Float>
    private var (davg1, davg2, dvar1, dvar2) = (0.0, 0.0, 0.0, 0.0)
    private var (pey, pyy, leak) = (1.0, 1.0, 0.0)
    private var noise: Double?
    private var adapted: Bool
    private var adaptedBlocks = 0

    init(parameters: BleedCanceller.Parameters, start: BleedCanceller.Weights?) {
        (n, m, sampleRate) = (parameters.blockSize, parameters.partitions, Double(parameters.sampleRate))
        guard let forwardSetup = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(2 * n), .FORWARD),
            let inverseSetup = vDSP_DFT_zrop_CreateSetup(forwardSetup, vDSP_Length(2 * n), .INVERSE)
        else { fatalError("vDSP_DFT_zrop_CreateSetup failed for \(2 * n) frames") }
        (self.forwardSetup, self.inverseSetup) = (forwardSetup, inverseSetup)
        let zeroed = { (count: Int) -> UnsafeMutablePointer<Float> in
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: count)
            pointer.initialize(repeating: 0, count: count)
            return pointer
        }
        (wReal, wImaginary, fReal, fImaginary) = (zeroed(m * n), zeroed(m * n), zeroed(m * n), zeroed(m * n))
        (xReal, xImaginary) = (zeroed(m * n), zeroed(m * n))
        (time, inverseReal, inverseImaginary) = (zeroed(2 * n), zeroed(n), zeroed(n))
        (eReal, eImaginary, yReal, yImaginary) = (zeroed(n), zeroed(n), zeroed(n), zeroed(n))
        (gReal, gImaginary, zReal, zImaginary) = (zeroed(n), zeroed(n), zeroed(n), zeroed(n))
        (previous, background, foreground, error, out, ramp) = (
            zeroed(n), zeroed(n), zeroed(n), zeroed(n), zeroed(n), zeroed(n)
        )
        (errorPower, echoPower, referencePower, power) = (zeroed(n + 1), zeroed(n + 1), zeroed(n + 1), zeroed(n + 1))
        (errorAverage, echoAverage, stepSize) = (zeroed(n + 1), zeroed(n + 1), zeroed(n + 1))
        (residual, scratch) = (zeroed(n + 1), zeroed(n + 1))
        for index in 0..<n { ramp[index] = Float(0.5 - 0.5 * cos(Double.pi * (Double(index) + 0.5) / Double(n))) }
        adapted = start != nil
        if let start {
            for (pointer, values) in [
                (wReal, start.real), (wImaginary, start.imaginary), (fReal, start.real),
                (fImaginary, start.imaginary),
            ] { _ = UnsafeMutableBufferPointer(start: pointer, count: m * n).update(fromContentsOf: values) }
        }
    }

    deinit {
        for pointer in [
            wReal, wImaginary, fReal, fImaginary, xReal, xImaginary, time, inverseReal, inverseImaginary,
            eReal, eImaginary, yReal, yImaginary, gReal, gImaginary, zReal, zImaginary, previous, background,
            foreground, error, out, ramp, errorPower, echoPower, referencePower, power, errorAverage, echoAverage,
            stepSize, residual, scratch,
        ] { pointer.deallocate() }
        vDSP_DFT_DestroySetup(inverseSetup)
        vDSP_DFT_DestroySetup(forwardSetup)
    }

    /// The output of the last block: the mic minus the foreground estimate.
    var output: UnsafeBufferPointer<Float> { UnsafeBufferPointer(start: out, count: n) }
    /// The foreground estimate of the bleed in the last block.
    var estimate: UnsafeBufferPointer<Float> { UnsafeBufferPointer(start: foreground, count: n) }

    var foregroundWeights: BleedCanceller.Weights {
        BleedCanceller.Weights(
            real: Array(UnsafeBufferPointer(start: fReal, count: m * n)),
            imaginary: Array(UnsafeBufferPointer(start: fImaginary, count: m * n)))
    }

    /// Filters one block of N frames and adapts W when `adapt`. Returns the double-talk mark of D5:
    /// while the reference talks, the error power is over 2 x the predicted residual (the leak times
    /// the echo power, plus 2 x the noise floor).
    func step(mic: UnsafePointer<Float>, reference: UnsafePointer<Float>, speech: Bool, adapt: Bool) -> Bool {
        let count = vDSP_Length(n)
        head = (head + m - 1) % m
        time.update(from: previous, count: n)
        (time + n).update(from: reference, count: n)
        previous.update(from: reference, count: n)
        forward(into: xReal + head * n, xImaginary + head * n)
        estimate(wReal, wImaginary, into: background)
        estimate(fReal, fImaginary, into: foreground)
        // The foreground and background pair of mdf.c: F takes W when W cancels more, and W takes F
        // back when W is much worse.
        vDSP_vsub(foreground, 1, mic, 1, out, 1, count)
        vDSP_vsub(background, 1, mic, 1, error, 1, count)
        vDSP_vsub(background, 1, foreground, 1, scratch, 1, count)
        let foregroundEnergy = dot(out, out, n)
        let difference = foregroundEnergy - dot(error, error, n)
        let spread = foregroundEnergy * (dot(scratch, scratch, n) + 1e-8)
        davg1 = 0.6 * davg1 + 0.4 * difference
        davg2 = 0.85 * davg2 + 0.15 * difference
        dvar1 = 0.36 * dvar1 + 0.16 * spread
        dvar2 = 0.7225 * dvar2 + 0.0225 * spread
        if difference * abs(difference) > spread || davg1 * abs(davg1) > 0.5 * dvar1
            || davg2 * abs(davg2) > 0.25 * dvar2
        {
            (davg1, davg2, dvar1, dvar2) = (0, 0, 0, 0)
            fReal.update(from: wReal, count: m * n)
            fImaginary.update(from: wImaginary, count: m * n)
            // The output fades from the old foreground estimate to the new one over the block.
            vDSP_vsub(foreground, 1, background, 1, scratch, 1, count)
            vDSP_vma(scratch, 1, ramp, 1, foreground, 1, foreground, 1, count)
            vDSP_vsub(foreground, 1, mic, 1, out, 1, count)
        } else if -difference * abs(difference) > 4 * spread || -davg1 * abs(davg1) > 4 * dvar1
            || -davg2 * abs(davg2) > 4 * dvar2
        {
            wReal.update(from: fReal, count: m * n)
            wImaginary.update(from: fImaginary, count: m * n)
            background.update(from: foreground, count: n)
            error.update(from: out, count: n)
            (davg1, davg2, dvar1, dvar2) = (0, 0, 0, 0)
        }
        time.update(repeating: 0, count: n)
        (time + n).update(from: error, count: n)
        forward(into: eReal, eImaginary)
        (time + n).update(from: background, count: n)
        forward(into: yReal, yImaginary)
        magnitudes(eReal, eImaginary, into: errorPower)
        magnitudes(yReal, yImaginary, into: echoPower)
        magnitudes(xReal + head * n, xImaginary + head * n, into: referencePower)
        let bins = vDSP_Length(n + 1)
        let see = sum(errorPower) + 1e-12
        let (syy, sxx) = (sum(echoPower), sum(referencePower))
        var (keep, take) = (Float(1 - 0.35 / Double(m)), Float(0.35 / Double(m)))
        vDSP_vsmsma(power, 1, &keep, referencePower, 1, &take, power, 1, bins)
        // The leak: the regression of the error power on the echo power variations.
        let average = Double(n) / sampleRate
        (keep, take) = (Float(1 - average), Float(average))
        vDSP_vsmsma(errorAverage, 1, &keep, errorPower, 1, &take, errorAverage, 1, bins)
        vDSP_vsmsma(echoAverage, 1, &keep, echoPower, 1, &take, echoAverage, 1, bins)
        vDSP_vsub(errorAverage, 1, errorPower, 1, stepSize, 1, bins)
        vDSP_vsub(echoAverage, 1, echoPower, 1, scratch, 1, bins)
        let (variation, echoVariation) = (dot(stepSize, scratch, n + 1), dot(scratch, scratch, n + 1))
        let beta0 = 2 * average
        let alpha = min(beta0 * syy / see, beta0)
        pey = (1 - alpha) * pey + alpha * variation
        pyy = max((1 - alpha) * pyy + alpha * echoVariation, 1e-12)
        pey = min(max(pey, 0.005 * pyy), pyy)
        leak = pey / pyy
        let floor = min((noise ?? see) * 1.002, see)
        noise = floor
        let marked = speech && adapted && see > 2 * (leak * syy + floor * 2)
        guard adapt && sxx > 1e-9 else { return marked }
        var (partitions, tiny) = (Float(m), Float(1e-9))
        vDSP_vsmsa(power, 1, &partitions, &tiny, scratch, 1, bins)
        if !adapted {
            var start = Float(0.2 / Double(2 + m))
            vDSP_svdiv(&start, scratch, 1, stepSize, 1, bins)
            adaptedBlocks += speech ? 1 : 0
            adapted = adaptedBlocks > 2 * m && leak > 0.03
        } else {
            // The learning rate of Valin 2007: the residual-to-error ratio of each bin.
            let ratio = Float(min((1e-4 * sxx + 3 * leak * syy) / see, 0.5))
            var (leakValue, half, epsilon) = (Float(leak), Float(0.5), Float(1e-12))
            vDSP_vsadd(errorPower, 1, &epsilon, errorPower, 1, bins)
            vDSP_vsmul(echoPower, 1, &leakValue, residual, 1, bins)
            vDSP_vsmul(errorPower, 1, &half, stepSize, 1, bins)
            vDSP_vmin(residual, 1, stepSize, 1, residual, 1, bins)
            var (old, new) = (Float(0.7), Float(0.3) * ratio)
            vDSP_vsmsma(residual, 1, &old, errorPower, 1, &new, residual, 1, bins)
            vDSP_vmul(scratch, 1, errorPower, 1, scratch, 1, bins)
            vDSP_vdiv(scratch, 1, residual, 1, stepSize, 1, bins)
        }
        vDSP_vmul(eReal + 1, 1, stepSize + 1, 1, zReal + 1, 1, count - 1)
        vDSP_vmul(eImaginary + 1, 1, stepSize + 1, 1, zImaginary + 1, 1, count - 1)
        (zReal[0], zImaginary[0]) = (eReal[0] * stepSize[0], eImaginary[0] * stepSize[n])
        var z = DSPSplitComplex(realp: zReal + 1, imagp: zImaginary + 1)
        var g = DSPSplitComplex(realp: gReal + 1, imagp: gImaginary + 1)
        for partition in 0..<m {
            let slot = ((head + partition) % m) * n
            var x = DSPSplitComplex(realp: xReal + slot + 1, imagp: xImaginary + slot + 1)
            vDSP_zvmul(&x, 1, &z, 1, &g, 1, count - 1, -1)
            (gReal[0], gImaginary[0]) = (xReal[slot] * zReal[0], xImaginary[slot] * zImaginary[0])
            // The gradient constraint: only the first N taps of each partition change.
            inverse(gReal, gImaginary)
            (time + n).update(repeating: 0, count: n)
            forward(into: gReal, gImaginary)
            let weight = partition * n
            vDSP_vadd(wReal + weight, 1, gReal, 1, wReal + weight, 1, count)
            vDSP_vadd(wImaginary + weight, 1, gImaginary, 1, wImaginary + weight, 1, count)
        }
        return marked
    }

    /// The sum over the partitions of the weights times X, back to the time domain: the last N
    /// frames of the inverse DFT.
    private func estimate(
        _ real: UnsafeMutablePointer<Float>, _ imaginary: UnsafeMutablePointer<Float>,
        into block: UnsafeMutablePointer<Float>
    ) {
        yReal.update(repeating: 0, count: n)
        yImaginary.update(repeating: 0, count: n)
        var sum = DSPSplitComplex(realp: yReal + 1, imagp: yImaginary + 1)
        for partition in 0..<m {
            let (weight, slot) = (partition * n, ((head + partition) % m) * n)
            yReal[0] += real[weight] * xReal[slot]
            yImaginary[0] += imaginary[weight] * xImaginary[slot]
            var w = DSPSplitComplex(realp: real + weight + 1, imagp: imaginary + weight + 1)
            var x = DSPSplitComplex(realp: xReal + slot + 1, imagp: xImaginary + slot + 1)
            vDSP_zvma(&w, 1, &x, 1, &sum, 1, &sum, 1, vDSP_Length(n - 1))
        }
        inverse(yReal, yImaginary)
        block.update(from: time + n, count: n)
    }

    /// The unit DFT of `time` (2N frames). The forward DFT of vDSP gives 2 x the unit DFT.
    private func forward(into real: UnsafeMutablePointer<Float>, _ imaginary: UnsafeMutablePointer<Float>) {
        var split = DSPSplitComplex(realp: real, imagp: imaginary)
        time.withMemoryRebound(to: DSPComplex.self, capacity: n) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n)) }
        vDSP_DFT_Execute(forwardSetup, real, imaginary, real, imaginary)
        var half: Float = 0.5
        vDSP_vsmul(real, 1, &half, real, 1, vDSP_Length(n))
        vDSP_vsmul(imaginary, 1, &half, imaginary, 1, vDSP_Length(n))
    }

    /// The inverse unit DFT into `time`. The inverse DFT of vDSP gives 2N x the samples.
    private func inverse(_ real: UnsafePointer<Float>, _ imaginary: UnsafePointer<Float>) {
        vDSP_DFT_Execute(inverseSetup, real, imaginary, inverseReal, inverseImaginary)
        var split = DSPSplitComplex(realp: inverseReal, imagp: inverseImaginary)
        time.withMemoryRebound(to: DSPComplex.self, capacity: n) { vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(n)) }
        var scale = 1 / Float(2 * n)
        vDSP_vsmul(time, 1, &scale, time, 1, vDSP_Length(2 * n))
    }

    /// The power of each of the N + 1 bins of a packed spectrum.
    private func magnitudes(
        _ real: UnsafeMutablePointer<Float>, _ imaginary: UnsafeMutablePointer<Float>,
        into bins: UnsafeMutablePointer<Float>
    ) {
        var split = DSPSplitComplex(realp: real + 1, imagp: imaginary + 1)
        vDSP_zvmags(&split, 1, bins + 1, 1, vDSP_Length(n - 1))
        (bins[0], bins[n]) = (real[0] * real[0], imaginary[0] * imaginary[0])
    }

    private func sum(_ values: UnsafePointer<Float>) -> Double {
        var total: Float = 0
        vDSP_sve(values, 1, &total, vDSP_Length(n + 1))
        return Double(total)
    }

    private func dot(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, _ count: Int) -> Double {
        var total: Float = 0
        vDSP_dotpr(a, 1, b, 1, &total, vDSP_Length(count))
        return Double(total)
    }
}
