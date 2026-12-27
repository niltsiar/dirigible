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
}
