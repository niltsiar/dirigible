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

    /// C3 (0074 rubric 1 and D2): a compressor-only track, an EQ and compressor track, and a track
    /// with a match, an EQ, and a compressor each render the samples of one whole render within 1e-5
    /// for each read pattern of the Player, a loop, an export render in pieces of the span, and
    /// chunks that start and end off the grid. A range read twice gives the same bits.
    @Test func oneOutputForEachReadPattern() throws {
        let package = try MixPackage()
        try package.addFile("n", channels: [Self.bursts(320_000, seed: 1), Self.bursts(320_000, seed: 2)])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "n", start: 24_000, offset: 0, length: 126_000)
        try package.session.place(Clip(id: "B", file: "n", start: 160_000, offset: 150_000, length: 120_000), on: "t1")
        try package.addTrack(
            "t2", layout: .stereo, clip: "C", file: "n", start: 30_000, offset: 10_000, length: 200_000)
        try package.addTrack(
            "t3", layout: .stereo, clip: "D", file: "n", start: 12_000, offset: 40_000, length: 250_000)
        try package.session.setMatch(["t3": MixReaderMatchTests.match()])
        let plain = package.session
        let loudest = try Self.compressor(100)
        package.session = Self.with(loudest, plain, tracks: ["t1"])
        package.session = Self.with(loudest, eq: try EQSectionsTests.longest.eq(), package.session, tracks: ["t2"])
        package.session = Self.with(loudest, eq: try EQSectionsTests.voice.eq(), package.session, tracks: ["t3"])
        let length = 300_000
        let patterns = [
            ("4,800 every 4,800", 4_800, 4_800, 0), ("4,801 every 4,799", 4_801, 4_799, 0),
            ("48,000 every 48,000", 48_000, 48_000, 0), ("4,800 every 4,800 from frame 7", 4_800, 4_800, 7),
        ]
        for track: TrackID in ["t1", "t2", "t3"] {
            func newReader(span: Int = 1 << 16) -> MixReader {
                MixReader(package: package.url, session: package.session, tracks: [track], span: span)
            }
            let whole = try package.render(newReader(span: length), 0..<Frames(length))
            let uncompressed = Self.with(.off, plain, tracks: [track])
            let dry = try package.render(
                MixReader(package: package.url, session: uncompressed, tracks: [track]), 0..<Frames(length))
            #expect(maxError(whole[0], dry[0]) > 1e-3, "\(track): the compressor plays")
            for (name, size, step, first) in patterns {
                let largest = try Self.chunkError(
                    package, newReader(), whole, size: size, step: step, from: first, to: length)
                #expect(largest <= 1e-5, "\(track): \(name) chunks are \(largest) from one render")
            }
            let backward = newReader()
            var (start, largest) = (length - 4_801, Float(0))
            while start >= 0 {
                largest = max(
                    largest,
                    Self.error(try package.render(backward, Frames(start)..<Frames(start + 4_801)), whole, at: start))
                start -= 4_801
            }
            #expect(largest <= 1e-5, "\(track): 4,801-frame chunks in falling order are \(largest) from one render")
            let loop = newReader()
            var looped = Float(0)
            for start in [96_000, 200_000, 96_000] {
                looped = max(
                    looped,
                    Self.error(try package.render(loop, Frames(start)..<Frames(start + 4_800)), whole, at: start))
            }
            #expect(looped <= 1e-5, "\(track): a loop is \(looped) from one render")
            let export = try package.render(newReader(), 0..<Frames(length))
            #expect(Self.error(export, whole, at: 0) <= 1e-5, "\(track): an export in pieces of the span")
            let again = newReader()
            for start in stride(from: 0, to: length - 4_800, by: 48_000) {
                let range = Frames(start)..<Frames(start + 4_800)
                let same = try package.render(again, range) == package.render(again, range)
                #expect(same, "\(track): the crossfade read again at \(start)")
            }
        }
    }

    /// C3: a 4x read (19,202 frames, the span of the Player) of a track with the match, the EQ of the
    /// largest L, and a compressor renders the samples of one whole render within 1e-5, on the grid
    /// and off it. `scripts/sanitize.sh address` runs this case.
    @Test func aFourTimesReadFitsTheStageBuffers() throws {
        let package = try MixPackage()
        try package.addFile("n", channels: [Self.bursts(240_000, seed: 3), Self.bursts(240_000, seed: 4)])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "n", start: 6_000, offset: 0, length: 220_000)
        try package.session.setMatch(["t1": MixReaderMatchTests.match()])
        package.session = Self.with(
            try Self.compressor(100), eq: try EQSectionsTests.longest.eq(), package.session, tracks: ["t1"])
        let (length, span) = (230_000, 19_202)
        let whole = try package.render(
            MixReader(package: package.url, session: package.session, span: length), 0..<Frames(length))
        for first in [0, 7] {
            let reader = MixReader(package: package.url, session: package.session, span: span)
            let largest = try Self.chunkError(package, reader, whole, size: span, step: span, from: first, to: length)
            #expect(largest <= 1e-5, "4x chunks from frame \(first) are \(largest) from one render")
        }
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
        func level(_ samples: [Float]) -> Double {
            let power = samples[steady].reduce(0.0) { $0 + Double($1) * Double($1) } / Double(steady.count)
            return 10 * log10(power)
        }
        #expect(abs(level(played[0]) + 23.5) <= 0.05, "the steady sine plays at \(level(played[0])) dBFS RMS")
        let near = try package.mix(range, session: Self.with(try Self.compressor(99), package.session, tracks: ["t1"]))
        #expect(abs(level(near[0]) + 23.5) > 0.05, "amount 99 plays at \(level(near[0])) dBFS RMS")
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
        // (file frame, dB): a duck to -12 dB.
        let points = [(0, 0.0), (19_200, 0), (24_000, -12), (62_400, -12), (67_200, 0)]
        let range = Frames(0)..<Frames(100_000)
        let dry = try package.mix(range, session: Self.with(.off, package.session, tracks: ["t1"]))
        let flat = try package.mix(range)
        var duck: [GainEnvelope.Point] = []
        for (frame, dB) in points { duck.append(.init(frame: Frames(frame), gain: try #require(Gain(dB: dB)))) }
        try package.session.setEnvelopes(["A": #require(GainEnvelope(duck))])
        let ducked = try package.mix(range)
        #expect(maxError(flat[0], dry[0]) > 1e-3, "the compressor plays")
        func decibels(_ frame: Int) -> Double {
            let file = frame - 4_800
            guard let next = points.firstIndex(where: { $0.0 > file }) else { return points[points.count - 1].1 }
            guard next > 0 else { return points[0].1 }
            let (a, b) = (points[next - 1], points[next])
            return a.1 + (b.1 - a.1) * Double(file - a.0) / Double(b.0 - a.0)
        }
        for channel in 0..<2 {
            let expected = flat[channel].enumerated().map { pow(10, decibels($0.offset) / 20) * Double($0.element) }
            let error = maxError(ducked[channel], expected)
            #expect(error <= 1e-6, "channel \(channel): the duck is \(error) from the envelope after the stage")
        }
        func rms(_ samples: [Float]) -> Double {
            let part = samples[30_000..<66_000]
            return (part.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(part.count)).squareRoot()
        }
        let depth = 20 * log10(rms(ducked[0]) / rms(flat[0]))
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
        var envelopes: [ClipID: GainEnvelope] = [:]
        for (clip, dB) in decibels {
            let points = [GainEnvelope.Point(frame: 0, gain: try #require(Gain(dB: dB)))]
            let envelope = try #require(GainEnvelope(points))
            envelopes[clip] = envelope
        }
        try package.session.setEnvelopes(envelopes)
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

    /// C5: digital silence stays 0. After a hard clip end of an EQ and compressor track, each frame
    /// from end + L - 1 on is bit 0, and each frame before the clip.
    @Test func theCompressorKeepsDigitalSilence() throws {
        let package = try MixPackage()
        try package.addFile("n", channels: [Self.bursts(40_000, seed: 1), Self.bursts(40_000, seed: 2)])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "n", start: 10_000, offset: 0, length: 40_000)
        let voice = try EQSectionsTests.voice.eq()
        let dry = try package.mix(0..<70_000, session: Self.with(.off, eq: voice, package.session, tracks: ["t1"]))
        package.session = Self.with(try Self.compressor(100), eq: voice, package.session, tracks: ["t1"])
        let context = MatchFilter(sampleRate: 48_000).contextFrames
        let ring = EQSections(voice, sampleRate: 48_000).impulseResponse(context: context).count
        let mix = try package.mix(0..<70_000)
        #expect(maxError(mix[0], dry[0]) > 1e-3, "the compressor plays")
        for channel in 0..<2 {
            let silent =
                mix[channel][..<10_000].allSatisfy { $0 == 0 }
                && mix[channel][(50_000 + ring - 1)...].allSatisfy { $0 == 0 }
            #expect(silent, "channel \(channel) is bit 0 before the clip and from end + L - 1 on, L \(ring)")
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
