import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Criterion C10 of run 2026-12-23-release-9-hardening (decision 0084 D3): in a gap that is shorter
/// than the ring or the match ramps, a frame plays under the envelope of the clip that sounds there.
extension MixReaderCompressorTests {
    /// Stereo track t1 with clip A at 10,000 ..< 60,000 and clip B at `start` ..< 110,000 on noise,
    /// with no stage and no envelope.
    private static func package(gapTo start: Int, fadeIn: Frames = 0) throws -> MixPackage {
        let package = try MixPackage()
        try package.addFile(
            "n", channels: [MixReaderMatchTests.noise(60_000, seed: 1), MixReaderMatchTests.noise(60_000, seed: 2)])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "n", start: 10_000, offset: 0, length: 50_000)
        let fades = try #require(Fades(fadeIn: fadeIn, fadeOut: 0))
        try package.session.place(
            Clip(id: "B", file: "n", start: Frames(start), offset: 0, length: Frames(110_000 - start), fades: fades),
            on: "t1")
        return package
    }

    /// `session` with a constant envelope at `first` dB on clip A and at `second` dB on clip B.
    private static func enveloped(_ session: Session, _ first: Double = 0, _ second: Double = -40) throws -> Session {
        let decibels: [ClipID: Double] = ["A": first, "B": second]
        var envelopes: [ClipID: GainEnvelope] = [:]
        for (clip, dB) in decibels {
            let points = [GainEnvelope.Point(frame: 0, gain: try #require(Gain(dB: dB)))]
            let envelope = try #require(GainEnvelope(points))
            envelopes[clip] = envelope
        }
        var session = session
        try session.setEnvelopes(envelopes)
        return session
    }

    /// Expects that each frame before `turn` plays the render of `flat` with no envelope, and each
    /// frame from `turn` on that render times 0.01, the factor of clip B, within 1e-6. `sounding` is
    /// a part of the gap where another turn fails: the render with no envelope sounds there.
    private static func expectTurn(
        _ turn: Int, in package: MixPackage, _ flat: Session, sounding: Range<Int>, _ name: String
    ) throws {
        let range = Frames(0)..<Frames(115_000)
        let plain = try package.mix(range, session: flat)
        let played = try package.mix(range, session: try enveloped(flat))
        for channel in 0..<2 {
            let loudest = plain[channel][sounding].map { abs($0) }.max() ?? 0
            #expect(loudest > 1e-5, "\(name), channel \(channel): the gap sounds")
            let expected = plain[channel].enumerated().map { Double($0.element) * ($0.offset < turn ? 1 : 0.01) }
            let error = maxError(played[channel], expected)
            #expect(error <= 1e-6, "\(name), channel \(channel): \(error) from the envelope of the sounding clip")
        }
    }

    /// C10 a, d: with clip B 3,000 frames after clip A, inside the ring of the longest EQ, chunks of
    /// 4,800 frames render the samples of one whole render within 1e-5, for a compressor, a noise
    /// gate, and a de-ess, each alone after the EQ. The chunk that ends at frame 62,400 does not read
    /// clip B.
    @Test func aShortGapGivesOneOutputForEachReadPattern() throws {
        let package = try Self.package(gapTo: 63_000)
        let session = try Self.enveloped(package.session)
        let eq = try EQSectionsTests.longest.eq()
        let stages: [(String, Session)] = [
            ("compressor", Self.with(try Self.compressor(100), eq: eq, session, tracks: ["t1"])),
            (
                "noise gate",
                MixReaderNoiseGateTests.with(try MixReaderNoiseGateTests.gate(), eq: eq, session, tracks: ["t1"])
            ),
            (
                "de-ess",
                MixReaderDeEssTests.with(try MixReaderDeEssTests.deess(6_000, 12), eq: eq, session, tracks: ["t1"])
            ),
        ]
        let length = 115_200
        for (name, session) in stages {
            let whole = try package.render(
                MixReader(package: package.url, session: session, span: length), 0..<Frames(length))
            let largest = try Self.chunkError(
                package, MixReader(package: package.url, session: session), whole, size: 4_800, step: 4_800, from: 0,
                to: length)
            #expect(largest <= 1e-5, "\(name): chunks over the short gap are \(largest) from one render")
        }
    }

    /// C10 b: with no match, the ring of clip A plays under the envelope of clip A up to the start of
    /// clip B, also where clip B is nearer: in a gap shorter and longer than the ring of 5,512 frames,
    /// and before a long fade-in.
    @Test func theRingInAShortGapKeepsTheEnvelopeOfItsClip() throws {
        for (start, fadeIn) in [(63_000, 0), (66_000, 0), (65_000, 8_192)] as [(Int, Frames)] {
            let package = try Self.package(gapTo: start, fadeIn: fadeIn)
            let flat = Self.with(
                try Self.compressor(100), eq: try EQSectionsTests.longest.eq(), package.session, tracks: ["t1"])
            try Self.expectTurn(start, in: package, flat, sounding: 61_500..<62_400, "the ring before \(start)")
        }
    }
}
