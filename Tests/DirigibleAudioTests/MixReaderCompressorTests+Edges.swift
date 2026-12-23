import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

extension MixReaderCompressorTests {
    /// C5: the sound of a clip outside its extent plays under the envelope of the clip. The EQ ring
    /// after a hard clip end inside an envelope at -40 dB, and the match ramps before and after a
    /// clip at -40 dB, render the envelope factor of the nearest frame of the clip times the render
    /// with no envelope, within 1e-6 at each frame.
    @Test func aClipEdgePlaysUnderTheEnvelopeOfTheClip() throws {
        let package = try MixReaderMatchTests.package(clip: 20_000..<60_000)
        try package.addFile(
            "m", channels: [MixReaderMatchTests.noise(60_000, seed: 3), MixReaderMatchTests.noise(60_000, seed: 4)])
        try package.addTrack("t2", layout: .stereo, clip: "B", file: "m", start: 10_000, offset: 0, length: 40_000)
        package.session = Self.with(try Self.compressor(100), package.session, tracks: ["t1"])
        package.session = Self.with(
            try Self.compressor(100), eq: TrackEQ.Preset.voice.eq, package.session, tracks: ["t2"])
        let flat = package.session
        // (clip, track, clip start, clip length, (file frame, dB) points), with offset 0.
        let cases: [(ClipID, TrackID, Int, Int, [(Int, Double)])] = [
            ("A", "t1", 20_000, 40_000, [(0, -40)]), ("B", "t2", 10_000, 40_000, [(0, 0), (20_000, -40)]),
        ]
        var envelopes: [ClipID: GainEnvelope] = [:]
        for (clip, _, _, _, points) in cases {
            let gains = try points.map { GainEnvelope.Point(frame: Frames($0.0), gain: try #require(Gain(dB: $0.1))) }
            let envelope = try #require(GainEnvelope(gains))
            envelopes[clip] = envelope
        }
        try package.session.setEnvelopes(envelopes)
        let range = 0..<70_000
        for (_, track, start, length, points) in cases {
            func render(_ session: Session) throws -> [[Float]] {
                try package.render(
                    MixReader(package: package.url, session: session, tracks: [track]),
                    Frames(range.lowerBound)..<Frames(range.upperBound))
            }
            let (plain, played) = (try render(flat), try render(package.session))
            let end = start + length
            #expect(plain[0][end] != 0 && plain[1][end + 100] != 0, "\(track): the clip sounds after its end")
            if track == "t1" { #expect(plain[0][start - 100] != 0, "the match ramp sounds before clip A") }
            let factors = range.map { t -> Double in
                let file = min(max(t - start, 0), length - 1)
                guard let next = points.firstIndex(where: { $0.0 > file }) else {
                    return pow(10, points[points.count - 1].1 / 20)
                }
                let (a, b) = (points[next - 1], points[next])
                return pow(10, (a.1 + (b.1 - a.1) * Double(file - a.0) / Double(b.0 - a.0)) / 20)
            }
            for channel in 0..<2 {
                let error = maxError(played[channel], zip(plain[channel], factors).map { Double($0) * $1 })
                #expect(error <= 1e-6, "\(track), channel \(channel): the edge is \(error) from the clip envelope")
            }
        }
    }
}
