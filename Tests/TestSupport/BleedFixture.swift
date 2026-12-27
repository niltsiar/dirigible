import Accelerate
import Foundation

/// The bleed test set of decision 0087 D9 on speech-shaped noise: the mic is the host, plus the guest
/// through a seeded room at a level under the host, plus a noise floor at -80 dBFS. Each random value
/// is a hash of a stream and an index, so the run-folder probe `fixture.py` makes the same signal.
/// The room has its direct path at 30 ms, so the reference is aligned as the canceller reads it:
/// 30 ms of filter span before the lag (0087 D5).
public struct BleedFixture: Sendable {
    public static let rate = 48_000
    /// The spans in seconds: guest only 0 to 40 (the warm-up), host only 40 to 60, guest only 60 to
    /// 80, double talk 80 to 100, host only 100 to 120, guest only 120 to 140, double talk 140 to
    /// 160, and guest only 160 to 180.
    public static let seconds = 180
    public static let guestOnly = [60..<80, 120..<140, 160..<180]
    public static let hostOnly = [40..<60, 100..<120]
    public static let doubleTalk = [80..<100, 140..<160]
    private static let hostSpans = hostOnly + doubleTalk
    private static let guestSpans = [0..<40] + guestOnly + doubleTalk

    /// The echo path changes of C6 at 120 s, the start of the second guest-only span.
    public enum PathChange: CaseIterable, Sendable {
        /// A room of seed 8 with a tail 2 dB over the direct path, 3 dB louder.
        case newRoom
        /// The bleed 6 dB louder.
        case volumeStep
        /// The bleed 24 frames (0.5 ms) later and 1 dB louder.
        case headMove
    }

    /// A head move from `second` on: the bleed `milliseconds` later and `decibels` louder.
    public struct Move: Sendable {
        public let second: Int
        public let milliseconds: Double
        public let decibels: Double

        public init(second: Int, milliseconds: Double, decibels: Double) {
            (self.second, self.milliseconds, self.decibels) = (second, milliseconds, decibels)
        }
    }

    /// The three head moves of the 720 s set of C17.
    public static let longMoves = [
        Move(second: 300, milliseconds: 0.5, decibels: 1), Move(second: 420, milliseconds: -0.3, decibels: -1),
        Move(second: 660, milliseconds: 0.4, decibels: 1),
    ]

    public let mic: [Float]
    public let reference: [Float]
    public let host: [Float]

    /// `bleedDecibels`: the bleed under the host level. `softClip`: a tanh of drive 2 before the room.
    /// `drift`: the bleed lags the reference by this many ms more at the end than at the start, in a
    /// straight line. `directPath`: the direct path in ms after the reference frame. `burst`: the
    /// guest 23 dB louder from 122 to 124 s. `blocks`: the count of 180 s span patterns in a row.
    public init(
        bleedDecibels: Double = 20, rt60: Double = 0.3, softClip: Bool = false, change: PathChange? = nil,
        drift: Double = 0, directPath: Double = 30, burst: Bool = false, blocks: Int = 1, moves: [Move] = []
    ) {
        let (host, guestVoice, noise) = blocks == 1 ? Self.voices : Self.voices(blocks: blocks)
        var guest = guestVoice
        if burst {
            let loud = 122 * Self.rate..<124 * Self.rate
            guest.replaceSubrange(loud, with: vDSP.multiply(pow(10, 23.0 / 20), guest[loud]))
        }
        var source = guest
        if softClip {
            let peak = vDSP.maximumMagnitude(guest)
            source = vDSP.multiply(peak / tanh(2), vForce.tanh(vDSP.multiply(2 / peak, guest)))
        }
        if drift != 0 || !moves.isEmpty {
            let (count, frames) = (Double(source.count), drift / 1000 * Double(Self.rate))
            source = Self.delayed(source) { k in
                moves.reduce(frames * Double(k) / count) { delay, move in
                    k >= move.second * Self.rate ? delay + move.milliseconds / 1000 * Double(Self.rate) : delay
                }
            }
        }
        let delay = Int((directPath / 1000 * Double(Self.rate)).rounded())
        var path = convolve(source, Self.room(rt60: rt60, seed: 1, delay: max(0, delay)))
        if delay < 0 { path = Array(path.dropFirst(-delay)) + repeatElement(0, count: -delay) }
        let gain = pow(10, (-22 - bleedDecibels) / 20) / activeRMS(Self.cut(path, [0..<40, 60..<80]))
        var bleed = vDSP.multiply(gain, path)
        let changed: [Double]
        switch change {
        case nil: changed = bleed
        case .newRoom:
            let room = Self.room(rt60: rt60, seed: 8, delay: delay, tailDecibels: 2)
            changed = vDSP.multiply(gain * pow(10, 3.0 / 20), convolve(source, room))
        case .volumeStep: changed = vDSP.multiply(pow(10, 6.0 / 20), bleed)
        case .headMove:
            changed = vDSP.multiply(pow(10, 1.0 / 20), [Double](repeating: 0, count: 24) + bleed.dropLast(24))
        }
        let at = 120 * Self.rate
        bleed.replaceSubrange(at..., with: changed[at...])
        for move in moves {
            let after = move.second * Self.rate..<bleed.count
            bleed.replaceSubrange(after, with: vDSP.multiply(pow(10, move.decibels / 20), bleed[after]))
        }
        mic = vDSP.doubleToFloat(vDSP.add(host, vDSP.add(bleed, noise)))
        reference = vDSP.doubleToFloat(guest)
        self.host = vDSP.doubleToFloat(host)
    }

    private init(mic: [Float], reference: [Float], host: [Float]) {
        (self.mic, self.reference, self.host) = (mic, reference, host)
    }

    /// The frames of `seconds` of each signal, as a run of their own.
    public func excerpt(_ seconds: Range<Int>) -> BleedFixture {
        let frames = seconds.lowerBound * Self.rate..<seconds.upperBound * Self.rate
        return BleedFixture(mic: Array(mic[frames]), reference: Array(reference[frames]), host: Array(host[frames]))
    }

    /// `spans` in each of `blocks` span patterns in a row.
    public static func repeated(_ spans: [Range<Int>], blocks: Int) -> [Range<Int>] {
        (0..<blocks).flatMap { block in
            spans.map { $0.lowerBound + block * seconds..<$0.upperBound + block * seconds }
        }
    }

    private static let voices = voices(blocks: 1)

    /// The host at -22 dBFS, the guest at -20 dBFS (active RMS), each in its spans, and the noise floor.
    private static func voices(blocks: Int) -> (host: [Double], guest: [Double], noise: [Double]) {
        let count = blocks * seconds * rate
        let host = vDSP.multiply(voice(seed: 1, count: count), spans(repeated(hostSpans, blocks: blocks), count: count))
        let guest = vDSP.multiply(
            voice(seed: 2, count: count), spans(repeated(guestSpans, blocks: blocks), count: count))
        return (
            vDSP.multiply(pow(10, -22.0 / 20) / activeRMS(host), host),
            vDSP.multiply(pow(10, -20.0 / 20) / activeRMS(guest), guest),
            vDSP.multiply(1e-4, gauss(stream: 99, count: count))
        )
    }

    /// Gaussian noise through a high-pass at 100 Hz, a one-pole low-pass at 500 Hz, and a low-pass at
    /// 8 kHz, in syllables of 0.12 to 0.35 s at a gain of 0.4 to 1, each with 15 ms raised-cosine
    /// edges and a gap of 0.03 to 0.2 s, or of 0.3 to 0.8 s with a chance of 0.15.
    public static func voice(seed: UInt64, count: Int) -> [Double] {
        var shaped = biquad(gauss(stream: seed, count: count), highPass: true, hertz: 100)
        let k = 1 - exp(-2 * Double.pi * 500 / Double(rate))
        shaped = filter(shaped, [k, 0, 0, -(1 - k), 0])
        shaped = biquad(shaped, highPass: false, hertz: 8000)
        let stream = seed + 1000
        let edge = Int(0.015 * Double(rate))
        let ramp = (0..<edge).map { 0.5 - 0.5 * cos(Double.pi * (Double($0) + 0.5) / Double(edge)) }
        var envelope = [Double](repeating: 0, count: count)
        var (time, syllable) = (0.0, 0)
        while true {
            let u = (0..<4).map { uniform(stream: stream, index: 4 * syllable + $0) }
            let duration = 0.12 + 0.23 * u[0]
            let gain = 0.4 + 0.6 * u[1]
            let gap = u[2] < 0.15 ? 0.3 + 0.5 * u[3] : 0.03 + 0.17 * u[3]
            let start = Int((time * Double(rate)).rounded(.toNearestOrEven))
            if start >= count { break }
            let end = Int(((time + duration) * Double(rate)).rounded(.toNearestOrEven))
            envelope.replaceSubrange(start..<min(end, count), with: repeatElement(gain, count: min(end, count) - start))
            for index in 0..<edge {
                if start + index < count { envelope[start + index] *= ramp[index] }
                if end - 1 - index < count { envelope[end - 1 - index] *= ramp[index] }
            }
            time += duration + gap
            syllable += 1
        }
        return vDSP.multiply(shaped, envelope)
    }

    /// 1.2 s: 1 at frame 0, 8 reflections at 1 to 20 ms, and a Gaussian tail of `tailDecibels` over
    /// the energy of the direct path that decays by 60 dB in `rt60`, from 3 ms; a high-pass at 150 Hz
    /// and a low-pass at 10 kHz; `delay` zero frames in front.
    public static func room(rt60: Double, seed: UInt64, delay: Int, tailDecibels: Double = 0) -> [Double] {
        let length = Int(1.2 * Double(rate))
        var response = [Double](repeating: 0, count: length)
        response[0] = 1
        let u = (0..<24).map { uniform(stream: seed + 2000, index: $0) }
        for reflection in 0..<8 {
            let frame = Int((0.001 + 0.019 * u[3 * reflection]) * Double(rate))
            let sign: Double = u[3 * reflection + 1] < 0.5 ? -1 : 1
            response[frame] += sign * (0.2 + 0.3 * u[3 * reflection + 2])
        }
        var tail = gauss(stream: seed + 3000, count: length)
        for frame in 0..<length {
            tail[frame] =
                frame < Int(0.003 * Double(rate))
                ? 0 : tail[frame] * pow(10, -3 * (Double(frame) / Double(rate)) / rt60)
        }
        response = vDSP.add(
            multiplication: (tail, sqrt(pow(10, tailDecibels / 10) / vDSP.sumOfSquares(tail))), response)
        response = biquad(biquad(response, highPass: true, hertz: 150), highPass: false, hertz: 10_000)
        return [Double](repeating: 0, count: delay) + response
    }

    /// `samples` read `delay(k)` frames late at frame k, by 4-point Lagrange interpolation.
    private static func delayed(_ samples: [Double], by delay: (Int) -> Double) -> [Double] {
        let count = samples.count
        var out = [Double](repeating: 0, count: count)
        samples.withUnsafeBufferPointer { x in
            out.withUnsafeMutableBufferPointer { out in
                for k in 0..<count {
                    let position = Double(k) - delay(k)
                    let i = Int(position.rounded(.down))
                    let f = position - Double(i)
                    guard i >= 1 && i + 2 < count else { continue }
                    let (before, after, next): (Double, Double, Double) = (f - 1, f + 1, f - 2)
                    let outer: Double = -f * before * next / 6 * x[i - 1] + after * f * before / 6 * x[i + 2]
                    let inner: Double = after * before * next / 2 * x[i] - after * f * next / 2 * x[i + 1]
                    out[k] = outer + inner
                }
            }
        }
        return out
    }

    /// 1 in `spans` (seconds), else 0.
    private static func spans(_ spans: [Range<Int>], count: Int) -> [Double] {
        var mask = [Double](repeating: 0, count: count)
        for span in spans {
            let frames = span.lowerBound * rate..<span.upperBound * rate
            mask.replaceSubrange(frames, with: repeatElement(1, count: frames.count))
        }
        return mask
    }

    public static func cut<T>(_ samples: [T], _ spans: [Range<Int>]) -> [T] {
        spans.flatMap { samples[$0.lowerBound * rate..<min(samples.count, $0.upperBound * rate)] }
    }
}

// MARK: - Measures

extension BleedFixture {
    /// The cut of the output under the mic in `spans`, in dB.
    public func erle(_ output: [Float], in spans: [Range<Int>] = guestOnly) -> Double {
        let (input, cut) = (Self.cut(mic, spans), Self.cut(output, spans))
        return 10 * log10(vDSP.sumOfSquares(vDSP.floatToDouble(input)) / vDSP.sumOfSquares(vDSP.floatToDouble(cut)))
    }

    /// The SI-SDR of `signal` against the clean host in `spans`, in dB.
    public func hostSISDR(_ signal: [Float], in spans: [Range<Int>]) -> Double {
        let estimate = vDSP.floatToDouble(Self.cut(signal, spans))
        let target = vDSP.floatToDouble(Self.cut(host, spans))
        let scale = vDSP.dot(estimate, target) / vDSP.sumOfSquares(target)
        let scaled = vDSP.multiply(scale, target)
        return 10 * log10(vDSP.sumOfSquares(scaled) / vDSP.sumOfSquares(vDSP.subtract(scaled, estimate)))
    }

    /// The output minus the mic over the mic, in dB, in the host-only spans where the reference is
    /// silent over the whole filter span: from 0.3 s after each span start to 40 ms before its end.
    public func nullDecibels(_ output: [Float]) -> Double {
        var (difference, input) = (0.0, 0.0)
        for span in Self.hostOnly {
            let frames =
                (span.lowerBound * Self.rate + Self.rate * 3 / 10)..<(span.upperBound * Self.rate - Self.rate / 25)
            let (out, mic) = (vDSP.floatToDouble(output[frames]), vDSP.floatToDouble(mic[frames]))
            difference += vDSP.sumOfSquares(vDSP.subtract(out, mic))
            input += vDSP.sumOfSquares(mic)
        }
        return difference == 0 ? -.infinity : 10 * log10(difference / input)
    }
}

/// The RMS of the 50 ms windows over -50 dBFS.
public func activeRMS(_ samples: [Double]) -> Double {
    let window = Int(0.05 * Double(BleedFixture.rate))
    let powers = (0..<samples.count / window).map { vDSP.meanSquare(samples[$0 * window..<($0 + 1) * window]) }
    let active = powers.filter { 10 * log10($0 + 1e-20) > -50 }
    return sqrt(vDSP.sum(active) / Double(active.count))
}

/// splitmix64 of `stream << 40 + index`, in (0, 1).
public func uniform(stream: UInt64, index: Int) -> Double {
    var z = (stream << 40) &+ UInt64(index) &+ 0x9E37_79B9_7F4A_7C15
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    z ^= z >> 31
    return (Double(z >> 11) + 0.5) / 9_007_199_254_740_992
}

/// Box-Muller of the uniforms 2i and 2i + 1 of `stream`.
public func gauss(stream: UInt64, count: Int) -> [Double] {
    let first = (0..<count).map { uniform(stream: stream, index: 2 * $0) }
    let second = (0..<count).map { uniform(stream: stream, index: 2 * $0 + 1) }
    let radius = vForce.sqrt(vDSP.multiply(-2, vForce.log(first)))
    return vDSP.multiply(radius, vForce.cos(vDSP.multiply(2 * Double.pi, second)))
}

/// The RBJ high-pass or low-pass at `hertz` with Q 1/sqrt 2.
private func biquad(_ samples: [Double], highPass: Bool, hertz: Double) -> [Double] {
    let omega = 2 * Double.pi * hertz / Double(BleedFixture.rate)
    let (alpha, c) = (sin(omega) / sqrt(2), cos(omega))
    let b = highPass ? [(1 + c) / 2, -(1 + c), (1 + c) / 2] : [(1 - c) / 2, 1 - c, (1 - c) / 2]
    let a0 = 1 + alpha
    return filter(samples, [b[0] / a0, b[1] / a0, b[2] / a0, -2 * c / a0, (1 - alpha) / a0])
}

/// One section `[b0, b1, b2, a1, a2]` with a0 = 1.
private func filter(_ samples: [Double], _ coefficients: [Double]) -> [Double] {
    guard let setup = vDSP_biquad_CreateSetupD(coefficients, 1) else { fatalError("biquad setup") }
    defer { vDSP_biquad_DestroySetupD(setup) }
    var delay = [Double](repeating: 0, count: 4)
    var out = [Double](repeating: 0, count: samples.count)
    vDSP_biquadD(setup, &delay, samples, 1, &out, 1, vDSP_Length(samples.count))
    return out
}

/// The first `signal.count` frames of `signal` convolved with `kernel`, by FFT overlap-add.
public func convolve(_ signal: [Double], _ kernel: [Double]) -> [Double] {
    let size = 1 << (Int.bitWidth - (2 * kernel.count - 1).leadingZeroBitCount)
    let (hop, half) = (size - kernel.count + 1, size / 2)
    guard let forward = vDSP_DFT_zrop_CreateSetupD(nil, vDSP_Length(size), .FORWARD),
        let inverse = vDSP_DFT_zrop_CreateSetupD(forward, vDSP_Length(size), .INVERSE)
    else { fatalError("DFT setup") }
    defer {
        vDSP_DFT_DestroySetupD(inverse)
        vDSP_DFT_DestroySetupD(forward)
    }
    var (time, real, imaginary) = (
        [Double](repeating: 0, count: size), [Double](repeating: 0, count: half), [Double](repeating: 0, count: half)
    )
    var (kernelReal, kernelImaginary) = ([Double](repeating: 0, count: half), [Double](repeating: 0, count: half))
    /// The packed DFT of `part`: the real DC bin in real[0] and the real Nyquist bin in imaginary[0].
    func spectrum(_ part: ArraySlice<Double>, _ real: inout [Double], _ imaginary: inout [Double]) {
        time.withUnsafeMutableBufferPointer { time in
            time.update(repeating: 0)
            _ = time.update(fromContentsOf: part)
            real.withUnsafeMutableBufferPointer { real in
                imaginary.withUnsafeMutableBufferPointer { imaginary in
                    var split = DSPDoubleSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                    time.withMemoryRebound(to: DSPDoubleComplex.self) {
                        vDSP_ctozD($0.baseAddress!, 2, &split, 1, vDSP_Length(half))
                    }
                    vDSP_DFT_ExecuteD(forward, split.realp, split.imagp, split.realp, split.imagp)
                }
            }
        }
    }
    spectrum(kernel[...], &kernelReal, &kernelImaginary)
    var out = [Double](repeating: 0, count: signal.count + size)
    for start in stride(from: 0, to: signal.count, by: hop) {
        spectrum(signal[start..<min(start + hop, signal.count)], &real, &imaginary)
        let (dc, nyquist) = (real[0] * kernelReal[0], imaginary[0] * kernelImaginary[0])
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                kernelReal.withUnsafeMutableBufferPointer { kernelReal in
                    kernelImaginary.withUnsafeMutableBufferPointer { kernelImaginary in
                        var part = DSPDoubleSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                        var response = DSPDoubleSplitComplex(
                            realp: kernelReal.baseAddress!, imagp: kernelImaginary.baseAddress!)
                        vDSP_zvmulD(&part, 1, &response, 1, &part, 1, vDSP_Length(half), 1)
                        (real[0], imaginary[0]) = (dc, nyquist)
                        vDSP_DFT_ExecuteD(inverse, part.realp, part.imagp, part.realp, part.imagp)
                        time.withUnsafeMutableBufferPointer { time in
                            time.withMemoryRebound(to: DSPDoubleComplex.self) {
                                vDSP_ztocD(&part, 1, $0.baseAddress!, 2, vDSP_Length(half))
                            }
                        }
                    }
                }
            }
        }
        // Each forward DFT gives 2 x the spectrum and the inverse gives `size` x the samples.
        out.withUnsafeMutableBufferPointer { out in
            let sum = UnsafeMutableBufferPointer(rebasing: out[start..<start + size])
            var target = sum
            vDSP.add(multiplication: (time, 1 / Double(4 * size)), sum, result: &target)
        }
    }
    return Array(out.prefix(signal.count))
}
