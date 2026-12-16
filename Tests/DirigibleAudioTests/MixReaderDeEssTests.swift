import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Criteria C4 and C5 of decision 0086: the de-ess in the track stage of `MixReader`.
struct MixReaderDeEssTests {
    static func deess(_ hertz: Int, _ decibels: Int, bypassed: Bool = false) throws -> TrackDeEss {
        let value: DeEss = try #require(DeEss(hertz: hertz, decibels: decibels))
        return TrackDeEss(value, isBypassed: bypassed)
    }

    /// `session` with `deess` on each track of `tracks`, and `compressor` and `eq` on them when given.
    static func with(
        _ deess: TrackDeEss, compressor: TrackCompressor? = nil, eq: TrackEQ? = nil, _ session: Session,
        tracks: Set<TrackID>
    ) -> Session {
        var session = MixReaderCompressorTests.with(compressor ?? .off, eq: eq, session, tracks: tracks)
        for index in session.tracks.indices where tracks.contains(session.tracks[index].id) {
            session.tracks[index].deess = deess
            if compressor == nil { session.tracks[index].compressor = .off }
        }
        return session
    }

    /// A 200 Hz vowel at -20 dBFS with noise at about -50 dBFS RMS, and a noise burst at about
    /// -12 dBFS RMS for 100 ms of each 0.5 s from `burst`.
    static func sibilant(_ frames: Int, seed: UInt64, rate: Int = 48_000, burst: Int = 0) -> [Float] {
        let noise = MixReaderMatchTests.noise(frames, seed: seed)
        return noise.indices.map { n in
            let vowel = 0.1 * sin(2 * Double.pi * 200 * Double(n) / Double(rate))
            let loud = n >= burst && (n - burst) % (rate / 2) < rate / 10
            return Float(vowel) + noise[n] * (loud ? 0.8 : 0.01)
        }
    }

    /// A stereo package at `rate` with track t1: a clip of `sibilant` samples over `clip`.
    static func package(rate: Int = 48_000, clip: Range<Int>) throws -> MixPackage {
        let package = try MixPackage(sampleRate: rate)
        try package.addFile(
            "s", channels: [sibilant(clip.count, seed: 1, rate: rate), sibilant(clip.count, seed: 2, rate: rate)])
        try package.addTrack(
            "t1", layout: .stereo, clip: "A", file: "s", start: Frames(clip.lowerBound), offset: 0,
            length: Frames(clip.count))
        return package
    }

    /// The chunks of `size` every `step` frames from `first` while a chunk fits in `length`, in
    /// rising order or, with `falling`, in falling order, placed at their frames of a mix of `length`.
    static func chunks(
        _ package: MixPackage, _ reader: MixReader, size: Int, step: Int, from first: Int, to length: Int,
        falling: Bool = false
    ) throws -> [[Float]] {
        var out = [[Float]](repeating: [Float](repeating: 0, count: length), count: 2)
        var starts = Array(stride(from: first, through: length - size, by: step))
        if falling { starts.reverse() }
        for start in starts {
            let part = try package.render(reader, Frames(start)..<Frames(start + size))
            for channel in 0..<2 { out[channel].replaceSubrange(start..<start + size, with: part[channel]) }
        }
        return out
    }

    /// C4 (0074 rubric 1): a de-ess-only track, a track with a match, the EQ of the longest L, and a
    /// de-ess, and the same with a compressor at amount 100, each with a de-ess at 2,000 Hz and
    /// 40 dB, render the samples of one whole render within 1e-5 for each read pattern of the
    /// Player, a loop, an export in pieces of the span, chunks off the grid, and a 4x read. A range
    /// read twice gives the same bits. `scripts/sanitize.sh address` runs this case.
    @Test func oneOutputForEachReadPattern() throws {
        let package = try MixPackage()
        try package.addFile("s", channels: [Self.sibilant(320_000, seed: 1), Self.sibilant(320_000, seed: 2)])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "s", start: 24_000, offset: 0, length: 126_000)
        try package.session.place(Clip(id: "B", file: "s", start: 160_000, offset: 150_000, length: 120_000), on: "t1")
        try package.addTrack(
            "t2", layout: .stereo, clip: "C", file: "s", start: 30_000, offset: 10_000, length: 200_000)
        try package.addTrack(
            "t3", layout: .stereo, clip: "D", file: "s", start: 12_000, offset: 40_000, length: 250_000)
        try package.session.setMatch(["t2": MixReaderMatchTests.match(), "t3": MixReaderMatchTests.match()])
        let plain = package.session
        let (deess, longest) = (try Self.deess(2_000, 40), try EQSectionsTests.longest.eq())
        package.session = Self.with(deess, plain, tracks: ["t1"])
        package.session = Self.with(deess, eq: longest, package.session, tracks: ["t2"])
        package.session = Self.with(
            deess, compressor: try MixReaderCompressorTests.compressor(100), eq: longest, package.session,
            tracks: ["t3"])
        let length = 300_000
        let patterns = [
            ("4,800 every 4,800", 4_800, 4_800, 0, false), ("4,801 every 4,799", 4_801, 4_799, 0, false),
            ("48,000 every 48,000", 48_000, 48_000, 0, false),
            ("4,800 every 4,800 from frame 7", 4_800, 4_800, 7, false),
            ("4,801 in falling order", 4_801, 4_801, 4, true), ("4x from 0", 19_202, 19_202, 0, false),
            ("4x from 7", 19_202, 19_202, 7, false),
        ]
        for track: TrackID in ["t1", "t2", "t3"] {
            func newReader(span: Int = 19_202) -> MixReader {
                MixReader(package: package.url, session: package.session, tracks: [track], span: span)
            }
            let whole = try package.render(newReader(span: length), 0..<Frames(length))
            let dry = try package.render(
                MixReader(package: package.url, session: Self.with(.off, plain, tracks: [track]), tracks: [track]),
                0..<Frames(length))
            #expect(maxError(whole[0], dry[0]) > 1e-3, "\(track): the de-ess plays")
            for (name, size, step, first, falling) in patterns {
                let parts = try Self.chunks(
                    package, newReader(), size: size, step: step, from: first, to: length, falling: falling)
                let end = first + (length - size - first) / step * step + size
                let error = MixReaderCompressorTests.error(slice(parts, first..<end), whole, at: first)
                #expect(error <= 1e-5, "\(track): \(name) chunks are \(error) from one render")
            }
            let loop = newReader()
            var looped = Float(0)
            for start in [96_000, 200_000, 96_000] {
                let part = try package.render(loop, Frames(start)..<Frames(start + 4_800))
                looped = max(looped, MixReaderCompressorTests.error(part, whole, at: start))
            }
            #expect(looped <= 1e-5, "\(track): a loop is \(looped) from one render")
            let export = try package.render(newReader(span: 1 << 16), 0..<Frames(length))
            #expect(MixReaderCompressorTests.error(export, whole, at: 0) <= 1e-5, "\(track): an export in pieces")
            let again = newReader()
            for start in stride(from: 0, to: length - 4_800, by: 48_000) {
                let range = Frames(start)..<Frames(start + 4_800)
                #expect(try package.render(again, range) == package.render(again, range), "\(track): read again")
            }
        }
    }

    /// C5: `off` and a bypassed de-ess render the bits of the base mix, on a matched track, a plain
    /// track, an EQ-only track, and a compressed track. Near input: a de-ess of 1 dB plays on each.
    @Test func aDeEssThatDoesNothingIsBitEqual() throws {
        let package = try MixReaderMatchTests.package(clip: 10_000..<70_000)
        try package.addFile("r", channels: [ramp(frames: 60_000)])
        for (track, start) in [("t2", 5_000), ("t3", 2_000), ("t4", 3_000)] {
            try package.addTrack(
                TrackID(track), clip: ClipID(track), file: "r", start: Frames(start), offset: 0, length: 60_000)
        }
        package.session = Self.with(.off, eq: try EQSectionsTests.voice.eq(), package.session, tracks: ["t1", "t3"])
        package.session = Self.with(
            .off, compressor: try MixReaderCompressorTests.compressor(100), package.session, tracks: ["t4"])
        let range = Frames(0)..<Frames(90_000)
        let base = try package.mix(range)
        let all: Set<TrackID> = ["t1", "t2", "t3", "t4"]
        func with(_ deess: TrackDeEss, tracks: Set<TrackID>) -> Session {
            var session = package.session
            for index in session.tracks.indices where tracks.contains(session.tracks[index].id) {
                session.tracks[index].deess = deess
            }
            return session
        }
        for (name, deess) in [("off", TrackDeEss.off), ("bypassed", try Self.deess(2_000, 40, bypassed: true))] {
            #expect(try package.mix(range, session: with(deess, tracks: all)) == base, "\(name) on each track")
        }
        for track in all {
            #expect(
                try package.mix(range, session: with(try Self.deess(2_000, 1), tracks: [track])) != base, "\(track)")
        }
    }

    /// C5: a corner over `cornerLimit(rate:)` makes no de-ess stage. In a 32 kHz session, 16,000 Hz
    /// on a track with an EQ, and on a track with an EQ and a compressor, renders the bits of the
    /// same chain with no de-ess, each frame finite. Near input: 14,399 Hz plays.
    @Test func aCornerOverTheLimitPlaysNoDeEss() throws {
        let package = try Self.package(rate: 32_000, clip: 4_000..<60_000)
        let voice = try EQSectionsTests.voice.eq()
        let range = Frames(0)..<Frames(64_000)
        for compressor in [nil, try MixReaderCompressorTests.compressor(100)] {
            let chain = try package.mix(
                range, session: Self.with(.off, compressor: compressor, eq: voice, package.session, tracks: ["t1"]))
            let over = try package.mix(
                range,
                session: Self.with(
                    try Self.deess(16_000, 40), compressor: compressor, eq: voice, package.session, tracks: ["t1"]))
            #expect(
                over == chain, "16,000 Hz at 32 kHz plays the chain with no de-ess, compressor \(compressor != nil)")
            #expect(over.allSatisfy { $0.allSatisfy(\.isFinite) }, "each frame is finite")
            let under = try package.mix(
                range,
                session: Self.with(
                    try Self.deess(14_399, 40), compressor: compressor, eq: voice, package.session, tracks: ["t1"]))
            #expect(under != chain, "14,399 Hz at 32 kHz plays the de-ess, compressor \(compressor != nil)")
        }
    }

    /// C5: a de-ess-only track whose corner is over the limit has no stage left and plays its plain
    /// mix, not 0. Near input: the corner under the limit differs from the plain mix.
    @Test func aDeEssWithNoStageLeftPlaysThePlainMix() throws {
        let package = try Self.package(rate: 32_000, clip: 4_000..<60_000)
        let range = Frames(0)..<Frames(64_000)
        let plain = try package.mix(range)
        let over = try package.mix(
            range, session: Self.with(try Self.deess(16_000, 40), package.session, tracks: ["t1"]))
        #expect(over == plain, "a de-ess-only track over the limit plays the plain mix")
        #expect(over[0].contains { $0 != 0 }, "the plain mix is not silence")
        let under = try package.mix(
            range, session: Self.with(try Self.deess(14_399, 40), package.session, tracks: ["t1"]))
        #expect(under != plain, "14,399 Hz plays the de-ess")
    }

    /// C5: the compressor reads the EQ output. With A the compressor only, B the de-ess only, C both,
    /// and D neither, on a track with the Voice EQ, C x D = A x B at each frame within 1e-6: the
    /// compressor gain with the de-ess is the gain without it, and multiplies the de-essed signal.
    @Test func theCompressorHearsTheTrackBeforeTheDeEss() throws {
        let package = try Self.package(clip: 4_800..<100_000)
        let (voice, compressor) = (try EQSectionsTests.voice.eq(), try MixReaderCompressorTests.compressor(100))
        let deess = try Self.deess(2_000, 40)
        let range = Frames(0)..<Frames(110_000)
        func mix(_ deess: TrackDeEss, _ compressor: TrackCompressor?) throws -> [[Float]] {
            try package.mix(
                range, session: Self.with(deess, compressor: compressor, eq: voice, package.session, tracks: ["t1"]))
        }
        let (a, b, c, d) = (
            try mix(.off, compressor), try mix(deess, nil), try mix(deess, compressor), try mix(.off, nil)
        )
        #expect(maxError(a[0], d[0]) > 1e-3 && maxError(b[0], d[0]) > 1e-3, "the compressor and the de-ess play")
        for channel in 0..<2 {
            let left = zip(c[channel], d[channel]).map { Double($0) * Double($1) }
            let right = zip(a[channel], b[channel]).map { Double($0) * Double($1) }
            let error = zip(left, right).map { abs($0 - $1) }.max() ?? 0
            #expect(error <= 1e-6, "channel \(channel): C x D is \(error) from A x B")
        }
    }

    /// C5: each chain with a de-ess takes the post order. A stereo track with a pan of 50 % left and
    /// a duck of -12 dB over a burst renders, at each frame, the render with no pan and no duck
    /// times the pan factor and the duck factor within 1e-6, with and without a compressor.
    @Test func theDetectorHearsTheTrackBeforeThePan() throws {
        let package = try MixPackage()
        let vowel = (0..<100_000).map { Float(0.1 * sin(2 * Double.pi * 200 * Double($0) / 48_000)) }
        try package.addFile("m", channels: [Self.sibilant(100_000, seed: 1, burst: 21_000), vowel])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "m", start: 4_800, offset: 0, length: 86_400)
        let points = [(0, 0.0), (19_200, 0), (24_000, -12), (62_400, -12), (67_200, 0)]
        func decibels(_ frame: Int) -> Double {
            let file = frame - 4_800
            guard let next = points.firstIndex(where: { $0.0 > file }) else { return points[points.count - 1].1 }
            guard next > 0 else { return points[0].1 }
            let (a, b) = (points[next - 1], points[next])
            return a.1 + (b.1 - a.1) * Double(file - a.0) / Double(b.0 - a.0)
        }
        var duck: [GainEnvelope.Point] = []
        for (frame, dB) in points { duck.append(.init(frame: Frames(frame), gain: try #require(Gain(dB: dB)))) }
        let range = Frames(0)..<Frames(100_000)
        for compressor in [nil, try MixReaderCompressorTests.compressor(100)] {
            let session = Self.with(try Self.deess(2_000, 40), compressor: compressor, package.session, tracks: ["t1"])
            let flat = try package.mix(range, session: session)
            var moved = session
            try moved.setPan(try TrackPan(-50), track: "t1")
            try moved.setEnvelopes(["A": #require(GainEnvelope(duck))])
            let played = try package.mix(range, session: moved)
            let pan = try #require(moved.track("t1")?.panFactors)
            for (channel, side) in [(0, pan.left), (1, pan.right)] {
                let expected = flat[channel].enumerated().map {
                    side * pow(10, decibels($0.offset) / 20) * Double($0.element)
                }
                let error = maxError(played[channel], expected)
                #expect(
                    error <= 1e-6,
                    "channel \(channel), compressor \(compressor != nil): \(error) from the factors after the stage")
            }
        }
    }

    /// C5 ending rule: at 48 and 192 kHz, corner 2,000 Hz, cut 40 dB, after the hard end of a clip
    /// with a full-scale burst, each output frame from K frames after the last input frame that is
    /// not 0 is bit 0 for each read pattern of C4 (K 136 and 542). Near input: the frame 10 frames
    /// after it is not 0, as the split rings.
    @Test func theDeEssKeepsDigitalSilence() throws {
        for (rate, ending) in [(48_000, 136), (192_000, 542)] {
            let (start, frames) = (rate / 10, rate / 2)
            var samples = MixReaderMatchTests.noise(frames, seed: 3).map { $0 * 0.02 }
            for n in (frames - rate / 20)..<frames { samples[n] *= 50 }
            samples[frames - 1] = 0.5
            let package = try MixPackage(sampleRate: rate)
            try package.addFile("b", channels: [samples, samples.map { -$0 }])
            try package.addTrack(
                "t1", layout: .stereo, clip: "A", file: "b", start: Frames(start), offset: 0, length: Frames(frames))
            let deess = try Self.deess(2_000, 40)
            package.session = Self.with(deess, package.session, tracks: ["t1"])
            let parameters = try #require(DeEssDetector.Parameters(hertz: 2_000, decibels: 40, sampleRate: rate))
            #expect(parameters.ending == ending, "K at \(rate) Hz is \(parameters.ending)")
            let last = start + frames - 1
            let length = last + 4 * ending + 48_007
            func reader() -> MixReader { MixReader(package: package.url, session: package.session, span: 19_202) }
            let whole = try package.render(reader(), 0..<Frames(length))
            #expect(whole[0][last + 10] != 0 && whole[1][last + 10] != 0, "\(rate) Hz: the split rings at end + 10")
            let patterns = [
                ("whole", length, length, 0, false), ("4,800 every 4,800", 4_800, 4_800, 0, false),
                ("4,801 every 4,799", 4_801, 4_799, 0, false), ("48,000 every 48,000", 48_000, 48_000, 0, false),
                ("4,800 from frame 7", 4_800, 4_800, 7, false), ("4,801 in falling order", 4_801, 4_801, 4, true),
            ]
            for (name, size, step, first, falling) in patterns {
                let parts =
                    name == "whole"
                    ? whole
                    : try Self.chunks(
                        package, reader(), size: size, step: step, from: first, to: length, falling: falling)
                let end = first + (length - size - first) / step * step + size
                for channel in 0..<2 {
                    let silent = parts[channel][(last + ending)..<end].allSatisfy { $0 == 0 }
                    #expect(silent, "\(rate) Hz, \(name), channel \(channel): bit 0 from end + K")
                    #expect(
                        parts[channel][..<start].allSatisfy { $0 == 0 }, "\(rate) Hz, \(name): bit 0 before the clip")
                }
            }
        }
    }

    /// C5 meter: the reader gives the largest de-ess cut of the piece frames. A steady 10 kHz tone
    /// at -20 dBFS with a de-ess at 6,000 Hz and 10 dB gives 9.0 dB or more. A full-scale 10 kHz
    /// burst at 2,000 Hz and 40 dB that ends 30 ms before the piece start gives 0; near input: the
    /// burst in the piece gives 39 dB or more. A track whose de-ess is off has no value.
    @Test func theStageGivesTheLargestCut() throws {
        func tone(_ level: Double, frames: Int) -> [Float] {
            (0..<frames).map { Float(level * sin(2 * Double.pi * 10_000 * Double($0) / 48_000)) }
        }
        let package = try MixPackage()
        let steady = tone(0.1, frames: 96_000)
        try package.addFile("tone", channels: [steady, steady])
        let burst = tone(0.999, frames: 1_440)
        let late = [Float](repeating: 0, count: 45_120) + burst + [Float](repeating: 0, count: 96_000 - 46_560)
        try package.addFile("burst", channels: [late, late])
        for (track, file) in [("t1", "tone"), ("t2", "burst"), ("t3", "tone")] {
            try package.addTrack(
                TrackID(track), layout: .stereo, clip: ClipID(track), file: FileID(file), start: 0, offset: 0,
                length: 96_000)
        }
        package.session = Self.with(try Self.deess(6_000, 10), package.session, tracks: ["t1"])
        package.session = Self.with(try Self.deess(2_000, 40), package.session, tracks: ["t2"])
        let reader = package.reader()
        _ = try package.render(reader, 48_000..<52_800)
        let toneCut = try #require(reader.deessReductions["t1"], "the de-essed tone has a value")
        #expect(toneCut >= 9.0, "the steady tone gives \(toneCut) dB")
        let lead = try #require(reader.deessReductions["t2"], "the de-essed burst track has a value")
        #expect(lead == 0, "a burst that ends 30 ms before the piece gives \(lead) dB")
        #expect(reader.deessReductions["t3"] == nil, "a track with no de-ess has no value")
        _ = try package.render(reader, 44_000..<48_800)
        let inPiece = try #require(reader.deessReductions["t2"])
        #expect(inPiece >= 39, "the burst in the piece gives \(inPiece) dB")
    }

    /// C5: a de-ess-only track with a track gain of +6.0 dB renders 10^(6/20) times its render at
    /// 0 dB within 1e-5.
    @Test func aTrackGainDoesNotMoveTheCut() throws {
        let package = try Self.package(clip: 4_800..<100_000)
        package.session = Self.with(try Self.deess(2_000, 40), package.session, tracks: ["t1"])
        let range = Frames(0)..<Frames(110_000)
        let flat = try package.mix(range)
        var loud = package.session
        try loud.setGain(#require(Gain(dB: 6)), track: "t1")
        let louder = try package.mix(range, session: loud)
        let factor = Float(pow(10, 6.0 / 20))
        for channel in 0..<2 {
            let error = maxError(louder[channel], flat[channel].map { $0 * factor })
            #expect(error <= 1e-5, "channel \(channel): +6 dB is \(error) from the gain after the stage")
        }
    }

    #if DEBUG
        /// The render designs no de-ess (0074 D2): the init designs one, renders design none, a new
        /// de-ess value designs one, and a crossfade back to the session before designs none.
        @Test func theRenderDesignsNoDeEss() throws {
            let package = try Self.package(clip: 4_800..<100_000)
            let (strong, light) = (
                Self.with(try Self.deess(2_000, 40), package.session, tracks: ["t1"]),
                Self.with(try Self.deess(2_000, 10), package.session, tracks: ["t1"])
            )
            let reader = MixReader(package: package.url, session: strong)
            let stage = try #require(reader.trackStage)
            #expect(stage.deessDesigns == 1, "the init designs the de-ess")
            for start in stride(from: 0, to: 48_000, by: 4_800) {
                _ = try package.render(reader, Frames(start)..<Frames(start + 4_800))
            }
            #expect(stage.deessDesigns == 1, "10 renders design nothing")
            reader.session = light
            #expect(stage.deessDesigns == 2, "a new de-ess value designs one")
            reader.session = strong
            _ = try package.render(reader, 9_600..<14_400)
            reader.session = light
            #expect(stage.deessDesigns == 2, "a crossfade back to the session before designs nothing")
        }
    #endif
}
