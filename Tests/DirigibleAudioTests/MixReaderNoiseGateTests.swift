import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Criteria C4 and C5 of decision 0088: the noise gate in the track stage of `MixReader`.
struct MixReaderNoiseGateTests {
    static func gate(_ threshold: Int = -55, _ range: Int = 20, bypassed: Bool = false) throws -> TrackNoiseGate {
        let value: NoiseGate = try #require(NoiseGate(threshold: threshold, range: range))
        return TrackNoiseGate(value, isBypassed: bypassed)
    }

    /// `session` with `gate` and `deess` on each track of `tracks`, and `compressor` and `eq` on them
    /// when given.
    static func with(
        _ gate: TrackNoiseGate, deess: TrackDeEss = .off, compressor: TrackCompressor? = nil, eq: TrackEQ? = nil,
        _ session: Session, tracks: Set<TrackID>
    ) -> Session {
        gated(
            gate, MixReaderDeEssTests.with(deess, compressor: compressor, eq: eq, session, tracks: tracks),
            tracks: tracks)
    }

    /// `session` with `gate` on each track of `tracks`, and the other stages kept.
    static func gated(_ gate: TrackNoiseGate, _ session: Session, tracks: Set<TrackID>) -> Session {
        var session = session
        for index in session.tracks.indices where tracks.contains(session.tracks[index].id) {
            session.tracks[index].noiseGate = gate
        }
        return session
    }

    /// A 200 Hz tone at `level` dBFS RMS for `frames`.
    static func tone(_ level: Double, frames: Int) -> [Float] {
        let peak = pow(10, level / 20) * 2.0.squareRoot()
        return (0..<frames).map { Float(peak * sin(2 * Double.pi * 200 * Double($0) / 48_000)) }
    }

    /// Noise at `level` dBFS RMS for `frames`.
    static func noise(_ level: Double, frames: Int, seed: UInt64 = 7) -> [Float] {
        let scale = Float(pow(10, level / 20) * 12.0.squareRoot())
        return MixReaderMatchTests.noise(frames, seed: seed).map { $0 * scale }
    }

    /// The gain of the track at each frame: the output over the dry output, where it is not 0.
    static func gains(_ played: [Float], _ dry: [Float]) -> [Double?] {
        zip(played, dry).map { $1 == 0 ? nil : Double($0) / Double($1) }
    }

    /// C4 (0074 rubric 1): a noise-gate-only track, a track with a match, the EQ of the longest L, a
    /// de-ess, a compressor at amount 100, and a noise gate, and the same with no compressor, on the
    /// speech of C2 a, render the samples of one whole render within 1e-5 for each read pattern of
    /// the Player, a loop, an export in pieces of the span, chunks off the grid, and a 4x read. A
    /// range read twice gives the same bits. `scripts/sanitize.sh address` runs this case.
    @Test func oneOutputForEachReadPattern() throws {
        let (speech, _) = CompressorDetectorTests.speech(rate: 48_000)
        let package = try MixPackage()
        try package.addFile("s", channels: [speech.left, speech.right])
        for (track, start) in [("t1", 24_000), ("t2", 30_000), ("t3", 12_000)] {
            try package.addTrack(
                TrackID(track), layout: .stereo, clip: ClipID(track), file: "s", start: Frames(start), offset: 0,
                length: 140_000)
        }
        try package.session.setMatch(["t2": MixReaderMatchTests.match(), "t3": MixReaderMatchTests.match()])
        let plain = package.session
        let (gate, deess, eq) = (
            try Self.gate(), try MixReaderDeEssTests.deess(2_000, 40), try EQSectionsTests.longest.eq()
        )
        package.session = Self.with(gate, plain, tracks: ["t1"])
        package.session = Self.with(
            gate, deess: deess, compressor: try MixReaderCompressorTests.compressor(100), eq: eq, package.session,
            tracks: ["t2"])
        package.session = Self.with(gate, deess: deess, eq: eq, package.session, tracks: ["t3"])
        let length = 180_000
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
            let open = Self.gated(.off, package.session, tracks: [track])
            let ungated = try package.render(
                MixReader(package: package.url, session: open, tracks: [track]), 0..<Frames(length))
            #expect(maxError(whole[0], ungated[0]) > 1e-3, "\(track): the noise gate plays")
            for (name, size, step, first, falling) in patterns {
                let parts = try MixReaderDeEssTests.chunks(
                    package, newReader(), size: size, step: step, from: first, to: length, falling: falling)
                let end = first + (length - size - first) / step * step + size
                let error = MixReaderCompressorTests.error(slice(parts, first..<end), whole, at: first)
                #expect(error <= 1e-5, "\(track): \(name) chunks are \(error) from one render")
            }
            let loop = newReader()
            var looped = Float(0)
            for start in [96_000, 130_000, 96_000] {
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

    /// C5: `off` and a bypassed noise gate render the bits of the base mix, on a matched track, a
    /// plain track, an EQ-only track, a compressed track, and a de-essed track. Near input: the
    /// standard noise gate plays on each, at least at its clip start.
    @Test func aNoiseGateThatDoesNothingIsBitEqual() throws {
        let package = try MixReaderMatchTests.package(clip: 10_000..<70_000)
        try package.addFile("r", channels: [ramp(frames: 60_000)])
        for (track, start) in [("t2", 5_000), ("t3", 2_000), ("t4", 3_000), ("t5", 4_000)] {
            try package.addTrack(
                TrackID(track), clip: ClipID(track), file: "r", start: Frames(start), offset: 0, length: 60_000)
        }
        package.session = Self.with(.off, eq: try EQSectionsTests.voice.eq(), package.session, tracks: ["t1", "t3"])
        package.session = Self.with(
            .off, compressor: try MixReaderCompressorTests.compressor(100), package.session, tracks: ["t4"])
        package.session = Self.with(
            .off, deess: try MixReaderDeEssTests.deess(2_000, 40), package.session, tracks: ["t5"])
        let range = Frames(0)..<Frames(90_000)
        let base = try package.mix(range)
        let all: Set<TrackID> = ["t1", "t2", "t3", "t4", "t5"]
        for (name, gate) in [("off", TrackNoiseGate.off), ("bypassed", try Self.gate(bypassed: true))] {
            #expect(try package.mix(range, session: Self.gated(gate, package.session, tracks: all)) == base, "\(name)")
        }
        for track in all {
            let gated = Self.gated(try Self.gate(), package.session, tracks: [track])
            #expect(try package.mix(range, session: gated) != base, "the noise gate plays on \(track)")
        }
    }

    /// C5: a noise gate whose threshold is under each box level that its detector hears renders the
    /// bits of the same chain with no noise gate. A clip of steady noise at -20 dBFS from 0.5 s, with
    /// the threshold at -80 dBFS, read from 0.3 s after the clip start, so the lead of the detector
    /// holds only clip frames: a noise-gate-only track against the plain track, a compressed track,
    /// and a track with a match, an EQ, a de-ess, and a compressor. Near input: the read from frame
    /// 0 differs, as the boxes before the clip are under the threshold.
    @Test func anOpenNoiseGateKeepsTheChainBits() throws {
        let package = try MixPackage()
        let (left, right) = (Self.noise(-20, frames: 120_000), Self.noise(-20, frames: 120_000, seed: 8))
        try package.addFile("n", channels: [left, right])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "n", start: 24_000, offset: 0, length: 120_000)
        let compressor = try MixReaderCompressorTests.compressor(100)
        var matched = package.session
        try matched.setMatch(["t1": MixReaderMatchTests.match()])
        let chains = [
            ("noise gate only", package.session),
            ("compressor", Self.with(.off, compressor: compressor, package.session, tracks: ["t1"])),
            (
                "match, EQ, de-ess, and compressor",
                Self.with(
                    .off, deess: try MixReaderDeEssTests.deess(2_000, 40), compressor: compressor,
                    eq: try EQSectionsTests.longest.eq(), matched, tracks: ["t1"])
            ),
        ]
        let open = try Self.gate(-80)
        for (name, chain) in chains {
            let gated = Self.gated(open, chain, tracks: ["t1"])
            let inside = Frames(38_400)..<Frames(120_000)
            let same = try package.mix(inside, session: gated) == package.mix(inside, session: chain)
            #expect(same, "\(name): an open noise gate keeps the bits")
            let fromStart = Frames(0)..<Frames(120_000)
            let differs = try package.mix(fromStart, session: gated) != package.mix(fromStart, session: chain)
            #expect(differs, "\(name): the clip start differs")
        }
    }

    /// C5: one detector hears the stage input, not the compressor gain. With A the compressor only,
    /// B the noise gate only, C both, and D neither, the gain of C at the frame G - 1 after each grid
    /// frame (the gain of that grid frame) is the gain of A times the gain of B, within 1e-5 of it.
    /// So the compressor reduction with the noise gate is the reduction without it, and the noise
    /// gate cut of the -60 dBFS pauses is its cut without the compressor makeup.
    @Test func theCompressorHearsTheTrackBeforeTheNoiseGate() throws {
        var samples: [Float] = []
        for index in 0..<8 {
            samples +=
                index % 2 == 0 ? Self.tone(-30, frames: 14_400) : Self.noise(-60, frames: 14_400, seed: UInt64(index))
        }
        let package = try MixPackage()
        try package.addFile("s", channels: [samples, samples.map { $0 * 0.5 }])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "s", start: 4_800, offset: 0, length: 115_200)
        let (compressor, gate) = (try MixReaderCompressorTests.compressor(100), try Self.gate())
        let range = Frames(0)..<Frames(124_800)
        func mix(_ gate: TrackNoiseGate, _ compressor: TrackCompressor?) throws -> [[Float]] {
            try package.mix(range, session: Self.with(gate, compressor: compressor, package.session, tracks: ["t1"]))
        }
        let (a, b) = (try mix(.off, compressor), try mix(gate, nil))
        let (c, d) = (try mix(gate, compressor), try mix(.off, nil))
        let (gainsA, gainsB, gainsC) = (Self.gains(a[0], d[0]), Self.gains(b[0], d[0]), Self.gains(c[0], d[0]))
        var (checked, cut, largest) = (0, false, 0.0)
        for frame in stride(from: CompressorDetector.grid - 1, to: d[0].count, by: CompressorDetector.grid) {
            guard abs(d[0][frame]) > 1e-5, let ga = gainsA[frame], let gb = gainsB[frame], let gc = gainsC[frame] else {
                continue
            }
            checked += 1
            if gb < 0.5 { cut = true }
            largest = max(largest, abs(gc - ga * gb) / (ga * gb))
        }
        #expect(checked > 1_000 && cut, "\(checked) grid frames, a cut \(cut)")
        #expect(largest <= 1e-5, "the gain of C is \(largest) from the gain of A times the gain of B")
    }

    /// C5: each chain with a noise gate takes the post order. A stereo track with a pan of 50 % left
    /// and a duck of -12 dB over a tone at -50 dBFS, 5 dB over the threshold, renders at each frame
    /// the render with no pan and no duck times the pan factor and the duck factor within 1e-6, with
    /// and without a compressor. Near input: a detector that hears the duck cuts the tone.
    @Test func theDetectorHearsTheTrackBeforeThePan() throws {
        let samples = Self.tone(-20, frames: 24_000) + Self.tone(-50, frames: 48_000) + Self.noise(-70, frames: 24_000)
        let package = try MixPackage()
        try package.addFile("m", channels: [samples, samples.map { $0 * 0.7 }])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "m", start: 4_800, offset: 0, length: 96_000)
        let points = [(0, 0.0), (24_000, 0), (28_800, -12), (67_200, -12), (72_000, 0)]
        func decibels(_ frame: Int) -> Double {
            let file = frame - 4_800
            guard let next = points.firstIndex(where: { $0.0 > file }) else { return points[points.count - 1].1 }
            guard next > 0 else { return points[0].1 }
            let (a, b) = (points[next - 1], points[next])
            return a.1 + (b.1 - a.1) * Double(file - a.0) / Double(b.0 - a.0)
        }
        var duck: [GainEnvelope.Point] = []
        for (frame, dB) in points { duck.append(.init(frame: Frames(frame), gain: try #require(Gain(dB: dB)))) }
        let range = Frames(0)..<Frames(105_600)
        let dry = try package.mix(range)
        for compressor in [nil, try MixReaderCompressorTests.compressor(100)] {
            let session = Self.with(try Self.gate(), compressor: compressor, package.session, tracks: ["t1"])
            let flat = try package.mix(range, session: session)
            if compressor == nil { #expect(maxError(flat[0], dry[0]) > 1e-3, "the noise gate plays") }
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

    /// C5: a noise-gate-only track with a track gain of +6.0 dB renders 10^(6/20) times its render at
    /// 0 dB within 1e-5. The tone is 1 dB under the threshold, so the cut is 3 dB, and a detector that
    /// heard the track gain would cut nothing.
    @Test func aTrackGainDoesNotMoveTheCut() throws {
        let package = try MixPackage()
        let samples = Self.tone(-56, frames: 96_000)
        try package.addFile("t", channels: [samples, samples])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "t", start: 4_800, offset: 0, length: 96_000)
        let dry = try package.mix(Frames(0)..<Frames(105_600))
        package.session = Self.with(try Self.gate(), package.session, tracks: ["t1"])
        let range = Frames(0)..<Frames(105_600)
        let flat = try package.mix(range)
        func power(_ samples: [Float]) -> Double { samples[40_000..<60_000].reduce(0) { $0 + Double($1) * Double($1) } }
        let cut = 10 * log10(power(flat[0]) / power(dry[0]))
        #expect(abs(cut + 3) <= 0.1, "the tone 1 dB under the threshold gets \(cut) dB")
        var loud = package.session
        try loud.setGain(#require(Gain(dB: 6)), track: "t1")
        let louder = try package.mix(range, session: loud)
        let factor = Float(pow(10, 6.0 / 20))
        for channel in 0..<2 {
            let error = maxError(louder[channel], flat[channel].map { $0 * factor })
            #expect(error <= 1e-5, "channel \(channel): +6 dB is \(error) from the gain after the stage")
        }
    }

    /// C5: digital silence stays 0. Each frame before the clip, and each frame from the clip end on
    /// (from end + L - 1 with the Voice EQ), is bit 0, for a noise-gate-only track and a track with
    /// the Voice EQ and a noise gate.
    @Test func theNoiseGateKeepsDigitalSilence() throws {
        let package = try MixPackage()
        let (speech, _) = CompressorDetectorTests.speech(rate: 48_000)
        try package.addFile("s", channels: [Array(speech.left.prefix(40_000)), Array(speech.right.prefix(40_000))])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "s", start: 10_000, offset: 0, length: 40_000)
        let voice = try EQSectionsTests.voice.eq()
        let ring = EQSections(voice, sampleRate: 48_000).impulseResponse(
            context: MatchFilter(sampleRate: 48_000).contextFrames
        ).count
        for (eq, tail) in [(nil, 1), (voice, ring)] {
            let mix = try package.mix(
                0..<70_000, session: Self.with(try Self.gate(), eq: eq, package.session, tracks: ["t1"]))
            for channel in 0..<2 {
                let silent =
                    mix[channel][..<10_000].allSatisfy { $0 == 0 }
                    && mix[channel][(50_000 + tail - 1)...].allSatisfy { $0 == 0 }
                #expect(silent, "EQ \(eq != nil), channel \(channel): bit 0 before the clip and after its ring")
            }
        }
    }

    /// C5 meter: the reader gives the largest noise gate cut of the piece frames. A piece of -70 dBFS
    /// noise that starts 200 ms after a tone end gives 19.0 dB or more. A piece of a steady -20 dBFS
    /// tone whose only pause ends 50 ms before the piece start, in the lead of 123 ms, gives 0; near
    /// input: the piece over the pause end gives 19.0 dB or more. A track with no noise gate has no
    /// gate value, and a track with a noise gate and no compressor has no compressor value.
    @Test func theStageGivesTheLargestCut() throws {
        let package = try MixPackage()
        let late = Self.tone(-20, frames: 24_000) + Self.noise(-70, frames: 24_000)
        let paused = Self.tone(-20, frames: 24_000) + Self.noise(-70, frames: 7_200) + Self.tone(-20, frames: 16_800)
        try package.addFile("late", channels: [late, late])
        try package.addFile("paused", channels: [paused, paused])
        for (track, file) in [("t1", "late"), ("t2", "paused"), ("t3", "late"), ("t4", "late")] {
            try package.addTrack(
                TrackID(track), layout: .stereo, clip: ClipID(track), file: FileID(file), start: 0, offset: 0,
                length: 48_000)
        }
        let compressor = try MixReaderCompressorTests.compressor(100)
        package.session = Self.with(try Self.gate(), package.session, tracks: ["t1", "t2"])
        package.session = Self.with(.off, compressor: compressor, package.session, tracks: ["t3"])
        package.session = Self.with(try Self.gate(), compressor: compressor, package.session, tracks: ["t4"])
        let reader = package.reader()
        _ = try package.render(reader, 33_600..<38_400)
        let noise = try #require(reader.gateReductions["t1"], "the gated noise has a value")
        #expect(noise >= 19.0, "noise 200 ms after the tone end gives \(noise) dB")
        let lead = try #require(reader.gateReductions["t2"], "the gated tone has a value")
        #expect(lead == 0, "a pause that ends 50 ms before the piece gives \(lead) dB")
        #expect(reader.gateReductions["t3"] == nil, "a track with no noise gate has no gate value")
        #expect(reader.reductions["t1"] == nil, "a track with no compressor has no compressor value")
        #expect(reader.reductions["t4"] != nil && reader.gateReductions["t4"] != nil, "both parts give a value")
        _ = try package.render(reader, 28_800..<33_600)
        let inPiece = try #require(reader.gateReductions["t2"])
        #expect(inPiece >= 19.0, "the pause end in the piece gives \(inPiece) dB")
    }

    /// C5: the render cuts a pause. A noise-gate-only mono track of a 0.5 s tone at -20 dBFS, then
    /// noise at -70 dBFS, renders each noise frame from 200 ms after the tone end 19.0 dB or more
    /// under the input frame, and each tone frame from 2 ms after its start within 0.1 dB of it.
    /// Near input: a stage that computes the cut and applies no gain plays the noise at its level.
    @Test func theStageCutsAPause() throws {
        let package = try MixPackage()
        try package.addFile("p", channels: [Self.tone(-20, frames: 24_000) + Self.noise(-70, frames: 48_000)])
        try package.addTrack("t1", clip: "A", file: "p", start: 4_800, offset: 0, length: 72_000)
        let range = Frames(0)..<Frames(76_800)
        let dry = try package.mix(range)
        let played = try package.mix(range, session: Self.with(try Self.gate(), package.session, tracks: ["t1"]))
        let gains = Self.gains(played[0], dry[0])
        let tone = gains[(4_800 + 96)..<28_800].compactMap { $0 }.map { 20 * log10(abs($0)) }
        let pause = gains[(28_800 + 9_600)...].compactMap { $0 }.map { 20 * log10(abs($0)) }
        #expect(tone.count > 20_000 && pause.count > 30_000, "\(tone.count) tone and \(pause.count) noise frames")
        let (loudest, softest) = (tone.map(abs).max() ?? .infinity, pause.max() ?? 0)
        #expect(loudest <= 0.1, "a tone frame is \(loudest) dB from its input")
        #expect(softest <= -19.0, "a noise frame is \(softest) dB from its input")
    }
}
