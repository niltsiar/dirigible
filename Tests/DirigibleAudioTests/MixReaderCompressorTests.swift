import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Criteria C3 to C5 of decision 0084 D3: the compressor in the track stage of `MixReader`.
struct MixReaderCompressorTests {
    static func compressor(_ amount: Int, bypassed: Bool = false) throws -> TrackCompressor {
        TrackCompressor(amount: try TrackCompressor.Amount(amount), isBypassed: bypassed)
    }

    /// `session` with `compressor` on each track of `tracks`, and `eq` on them when it is given.
    static func with(
        _ compressor: TrackCompressor, eq: TrackEQ? = nil, _ session: Session, tracks: Set<TrackID>
    ) -> Session {
        var session = session
        for index in session.tracks.indices where tracks.contains(session.tracks[index].id) {
            session.tracks[index].compressor = compressor
            if let eq { session.tracks[index].eq = eq }
        }
        return session
    }

    /// Noise at about -41 dBFS RMS, under the knee start of amount 100, with a full-scale burst of
    /// 20 ms every 0.37 s from 0.2 s. Each value is a multiple of 2^-23, so a 24-bit WAV holds it.
    static func bursts(_ frames: Int, seed: UInt64) -> [Float] {
        MixReaderMatchTests.noise(frames, seed: seed).enumerated().map { index, value in
            let loud = index >= 9_600 && (index - 9_600) % 17_760 < 960
            return loud ? 2 * value : (value * 262_144).rounded() / 8_388_608
        }
    }

    /// The largest difference of `part` from `whole` at `start`, over both channels.
    static func error(_ part: [[Float]], _ whole: [[Float]], at start: Int) -> Float {
        let count = part[0].count
        return max(
            maxError(part[0], Array(whole[0][start..<start + count])),
            maxError(part[1], Array(whole[1][start..<start + count])))
    }

    /// The largest difference of the chunks of `size` every `step` frames from `first` up to `length`.
    static func chunkError(
        _ package: MixPackage, _ reader: MixReader, _ whole: [[Float]], size: Int, step: Int, from first: Int,
        to length: Int
    ) throws -> Float {
        var (start, largest) = (first, Float(0))
        while start + size <= length {
            largest = max(
                largest, error(try package.render(reader, Frames(start)..<Frames(start + size)), whole, at: start))
            start += step
        }
        return largest
    }

    /// C4: a compressor-only track renders, within 1e-4 at each frame, the file samples times the
    /// gain of record 0084 D2 in Double from frame 0. A 1 kHz sine at -10 dBFS RMS with amount 100
    /// plays at -10 - 19.5 + 6.0 = -23.5 dBFS RMS within 0.05 dB. Near input: amount 99.
    @Test func theStagePlaysTheDetector() throws {
        let rate = 48_000
        // (frames, dBFS RMS): the steady sine, the cap, the steady sine again, and a release to -30.
        let parts = [(24_000, -10.0), (4_800, -3.0), (24_000, -10), (24_000, -30)]
        var sine: [Float] = []
        for (frames, level) in parts {
            let peak = pow(10, level / 20) * 2.0.squareRoot()
            let first = sine.count
            sine += (first..<first + frames).map {
                Float(peak * sin(2 * Double.pi * 1_000 * Double($0) / Double(rate)))
            }
        }
        let package = try MixPackage()
        try package.addFile("s", channels: [sine])
        try package.addTrack("t1", clip: "A", file: "s", start: 4_803, offset: 0, length: Frames(sine.count))
        let range = 0..<Frames(sine.count + 14_400)
        let plain = try package.mix(range)
        let played = try package.mix(
            range, session: Self.with(try Self.compressor(100), package.session, tracks: ["t1"]))
        let curve = try TrackCompressor.Amount(100).curve
        let gains = oracleGains(plain[0], plain[1], curve, rate: rate)
        for channel in 0..<2 {
            let error = maxError(played[channel], zip(plain[channel], gains).map { Double($0) * $1 })
            #expect(error <= 1e-4, "channel \(channel) is \(error) from the Double detector")
        }
        let steady = (4_803 + 12_000)..<(4_803 + 24_000)
        let level = rmsDecibels(Array(played[0][steady]))
        #expect(abs(level + 23.5) <= 0.05, "the steady sine plays at \(level) dBFS RMS")
        let near = try package.mix(range, session: Self.with(try Self.compressor(99), package.session, tracks: ["t1"]))
        let nearLevel = rmsDecibels(Array(near[0][steady]))
        #expect(abs(nearLevel + 23.5) > 0.05, "amount 99 plays at \(nearLevel) dBFS RMS")
    }

    /// C5: `off` and a bypassed compressor render the bits of the base mix, on a track with a match
    /// and an EQ, an EQ-only track, and a plain track. Near input: amount 1 plays on each.
    @Test func aCompressorThatDoesNothingIsBitEqual() throws {
        let package = try MixReaderMatchTests.package(clip: 10_000..<70_000)
        try package.addFile("r", channels: [ramp(frames: 60_000)])
        try package.addTrack("t2", clip: "B", file: "r", start: 5_000, offset: 0, length: 60_000)
        try package.addTrack("t3", clip: "C", file: "r", start: 2_000, offset: 0, length: 60_000)
        package.session = Self.with(.off, eq: try EQSectionsTests.voice.eq(), package.session, tracks: ["t1", "t3"])
        let range = Frames(0)..<Frames(90_000)
        let base = try package.mix(range)
        let all: Set<TrackID> = ["t1", "t2", "t3"]
        for (name, compressor) in [
            ("off", TrackCompressor.off), ("bypassed", try Self.compressor(100, bypassed: true)),
        ] {
            let same = try package.mix(range, session: Self.with(compressor, package.session, tracks: all)) == base
            #expect(same, "\(name) on a matched, a plain, and an EQ-only track")
        }
        for track in all {
            let differs =
                try package.mix(range, session: Self.with(try Self.compressor(1), package.session, tracks: [track]))
                != base
            #expect(differs, "amount 1 plays on \(track)")
        }
    }

    /// C5: a compressed track with a track gain of +6.0 dB renders 10^(6/20) times its render at
    /// 0 dB within 1e-6 at each frame, with no other stage and with a match and an EQ.
    @Test func theTrackGainComesAfterTheCompressor() throws {
        let package = try MixReaderMatchTests.package(clip: 10_000..<70_000)
        try package.addFile("m", channels: [MixReaderMatchTests.noise(60_000, seed: 5)])
        try package.addTrack("t2", clip: "B", file: "m", start: 4_000, offset: 0, length: 60_000)
        package.session = Self.with(try Self.compressor(100), package.session, tracks: ["t1", "t2"])
        package.session = Self.with(
            try Self.compressor(100), eq: TrackEQ.Preset.voice.eq, package.session, tracks: ["t1"])
        let range = Frames(0)..<Frames(80_000)
        let factor = Float(pow(10, 6.0 / 20))
        for track: TrackID in ["t1", "t2"] {
            let flat = try package.render(
                MixReader(package: package.url, session: package.session, tracks: [track]), range)
            let dry = try package.render(
                MixReader(
                    package: package.url, session: Self.with(.off, package.session, tracks: [track]), tracks: [track]),
                range)
            #expect(maxError(flat[0], dry[0]) > 1e-3, "\(track): the compressor plays")
            var loud = package.session
            try loud.setGain(#require(Gain(dB: 6)), track: track)
            let louder = try package.render(MixReader(package: package.url, session: loud, tracks: [track]), range)
            for channel in 0..<2 {
                let error = maxError(louder[channel], flat[channel].map { $0 * factor })
                #expect(error <= 1e-6, "\(track), channel \(channel): +6 dB is \(error) from the gain after the stage")
            }
        }
    }

    /// C5: the envelope of a compressed track applies after the compressor. A duck of -12 dB plays,
    /// at each frame, the envelope factor times the render with no envelope within 1e-6, so its depth
    /// is -12 dB. In a crossfade, each frame plays the fade-weighted mean of the two envelope factors;
    /// at the start of a fade-in after a clip end, both fade weights are 0 and the factor is that of
    /// the clip that holds the frame.
    @Test func theDuckComesAfterTheCompressor() throws {
        let package = try MixPackage()
        try package.addFile(
            "m", channels: [MixReaderMatchTests.noise(96_000, seed: 1), MixReaderMatchTests.noise(96_000, seed: 2)])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "m", start: 4_800, offset: 0, length: 86_400)
        package.session = Self.with(
            try Self.compressor(100), eq: TrackEQ.Preset.voice.eq, package.session, tracks: ["t1"])
        let duck = try MixTests.envelope([(0, 0), (19_200, 0), (24_000, -12), (62_400, -12), (67_200, 0)])
        let range = Frames(0)..<Frames(100_000)
        let dry = try package.mix(range, session: Self.with(.off, package.session, tracks: ["t1"]))
        let flat = try package.mix(range)
        try package.session.setEnvelopes(["A": duck])
        let ducked = try package.mix(range)
        #expect(maxError(flat[0], dry[0]) > 1e-3, "the compressor plays")
        for channel in 0..<2 {
            let expected = flat[channel].enumerated().map { frame, sample in
                pow(10, MixTests.decibels(duck.points, at: frame - 4_800) / 20) * Double(sample)
            }
            let error = maxError(ducked[channel], expected)
            #expect(error <= 1e-6, "channel \(channel): the duck is \(error) from the envelope after the stage")
        }
        let held = 30_000..<66_000
        let depth = rmsDecibels(Array(ducked[0][held])) - rmsDecibels(Array(flat[0][held]))
        #expect(abs(depth + 12) <= 0.01, "the duck depth at the output is \(depth) dB")
        try expectCrossfadeFactors()
    }

    /// The crossfade fixture of decision 0036 on noise, with the Voice EQ and a compressor, envelopes
    /// of -12 dB on A and -3 dB on B, and a clip C of -6 dB with a fade-in of 480 frames at the end
    /// of B. The EQ rings into frame 21,000, where only C sounds, with a fade weight of 0, and past
    /// the end of C: those frames play the factor of C.
    private func expectCrossfadeFactors() throws {
        let package = try MixPackage()
        for (file, seed) in [("a", UInt64(1)), ("b", 3), ("c", 5)] {
            try package.addFile(
                FileID(file),
                channels: [
                    MixReaderMatchTests.noise(30_000, seed: seed), MixReaderMatchTests.noise(30_000, seed: seed + 1),
                ])
        }
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "a", start: 1_000, offset: 5_000, length: 10_000)
        try package.session.place(Clip(id: "B", file: "b", start: 11_000, offset: 5_000, length: 10_000), on: "t1")
        try package.session.place(Clip(id: "C", file: "c", start: 21_000, offset: 5_000, length: 6_000), on: "t1")
        try package.session.setCrossfades(["A": 480])
        try package.session.setFades(["C": #require(Fades(fadeIn: 480, fadeOut: 0))])
        package.session = Self.with(
            try Self.compressor(100), eq: TrackEQ.Preset.voice.eq, package.session, tracks: ["t1"])
        let flat = package.session
        let decibels: [ClipID: Double] = ["A": -12, "B": -3, "C": -6]
        try package.session.setEnvelopes(decibels.mapValues { try MixTests.envelope([(0, $0)]) })
        let range = 0..<30_000
        let (plain, played) = (
            try package.mix(Frames(0)..<Frames(30_000), session: flat), try package.mix(Frames(0)..<Frames(30_000))
        )
        let weights = crossfadedMix(range)
        let (a, b, c) = (pow(10, -12.0 / 20), pow(10, -3.0 / 20), pow(10, -6.0 / 20))
        let factors = range.map { t -> Double in
            if t >= 21_000 { return c }
            let (wa, wb) = (weights[0][t], weights[1][t])
            return wa + wb > 0 ? (wa * a + wb * b) / (wa + wb) : a
        }
        #expect(plain[0][21_000] != 0 || plain[1][21_000] != 0, "the EQ rings into the frame with no fade weight")
        #expect(plain[0][27_000] != 0 || plain[1][27_000] != 0, "the EQ rings past the end of C")
        for channel in 0..<2 {
            let error = maxError(played[channel], zip(plain[channel], factors).map { Double($0) * $1 })
            #expect(error <= 1e-6, "channel \(channel): the crossfade is \(error) from the weighted mean")
        }
    }
}

/// The gain of each frame of record 0084 D2 in Double, run from frame 0 with the grid on frame 0:
/// the mean power of a 10 ms box, the soft knee with the 20 dB cap on the grid frames, the largest
/// reduction of the grid frames in the last 10 ms, the release of G frames, the makeup, and the
/// straight line between two grid gains.
private func oracleGains(_ left: [Float], _ right: [Float], _ curve: TrackCompressor.Curve, rate: Int) -> [Double] {
    let (box, grid) = (rate / 100, CompressorDetector.grid)
    let hold = (box - 1) / grid + 1
    let slope = 1 - 1 / curve.ratio
    let release = exp(-Double(grid) / (0.050 * Double(rate)))
    let step = 3 * (1 - release)
    var (powers, reductions) = ([Double](repeating: 0, count: box), [Double](repeating: 0, count: hold))
    var (sum, level, gridFrames) = (0.0, 0.0, 0)
    let unity = pow(10, curve.makeup / 20)
    var (before, last) = (unity, unity)
    return left.indices.map { n in
        func clamped(_ sample: Float) -> Double { sample.isFinite ? min(abs(Double(sample)), 8) : 0 }
        let power = (clamped(left[n]) * clamped(left[n]) + clamped(right[n]) * clamped(right[n])) / 2
        sum += power - powers[n % box]
        powers[n % box] = power
        if n % grid == 0 {
            let mean = max(0, sum / Double(box))
            var reduction = 0.0
            if mean > 0 {
                let over = 10 * log10(mean) - curve.threshold
                if 2 * over > curve.knee {
                    reduction = slope * over
                } else if 2 * over >= -curve.knee {
                    reduction = slope * (over + curve.knee / 2) * (over + curve.knee / 2) / (2 * curve.knee)
                }
            }
            reductions[gridFrames % hold] = min(reduction, 20)
            gridFrames += 1
            level = max(reductions.max() ?? 0, release * level - step)
            (before, last) = (last, pow(10, (curve.makeup - level) / 20))
        }
        let j = Double(n % grid)
        return before * (Double(grid) - 1 - j) / Double(grid) + last * (j + 1) / Double(grid)
    }
}
