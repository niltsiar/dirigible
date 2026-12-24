import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Criterion C10 of run 2026-12-23-release-9-hardening (decision 0084 D3): in the gap of a track with
/// a match, the last clip and the next clip can sound at one frame. The oracle is the chain: the
/// render of each clip alone, the other one silent in its place, times the factor of its own envelope.
extension MixReaderCompressorTests {
    /// The gap between clip A, 10,000 ..< 60,000, and clip B, 50,000 frames long, on one matched track.
    private struct Gap {
        let frames: Int
        var fadeOut: Frames = 0
        var fadeIn: Frames = 0
        var eq: TrackEQ?
        /// The limit of the level of the played gap minus the oracle, in dBFS.
        var limit = 0.0
    }

    /// The lowest level of a change of the factor from one frame to the next that counts as a break,
    /// in dBFS: 70 dB under the noise of the clips.
    private static let breakLimit = -110.0

    /// The files of the clips: noise, and silence of the same length.
    private static func package() throws -> MixPackage {
        let package = try MixPackage()
        try package.addFile(
            "n", channels: [MixReaderMatchTests.noise(60_000, seed: 1), MixReaderMatchTests.noise(60_000, seed: 2)])
        let zeros = [Float](repeating: 0, count: 60_000)
        try package.addFile("z", channels: [zeros, zeros])
        return package
    }

    /// Track t1 with the two clips of `gap`, a match, and a compressor at amount 1. The clip gain of
    /// -30 dB keeps the track under the knee, so the detector gain is constant and the chain is linear.
    /// The clip `silent` plays zeros, so the gate and the reads stay the ones of the pair. `decibels`
    /// are the envelopes of A and B.
    private static func session(
        _ package: MixPackage, _ gap: Gap, silent: ClipID? = nil, decibels: (Double, Double) = (0, 0)
    ) throws -> Session {
        var session = package.session
        try session.addTrack("t1", name: "t1", layout: .stereo)
        let clips: [(ClipID, Frames, Fades?, Double)] = [
            ("A", 10_000, Fades(fadeIn: 0, fadeOut: gap.fadeOut), decibels.0),
            ("B", Frames(60_000 + gap.frames), Fades(fadeIn: gap.fadeIn, fadeOut: 0), decibels.1),
        ]
        for (id, start, fades, dB) in clips {
            let points = [GainEnvelope.Point(frame: 0, gain: try #require(Gain(dB: dB)))]
            try session.place(
                Clip(
                    id: id, file: id == silent ? "z" : "n", start: start, offset: 0, length: 50_000,
                    gain: #require(Gain(dB: -30)), fades: #require(fades), envelope: #require(GainEnvelope(points))),
                on: "t1")
        }
        try session.setMatch(["t1": MixReaderMatchTests.match()])
        return with(try compressor(1), eq: gap.eq, session, tracks: ["t1"])
    }

    /// A clip of the noise from its first frame, with a constant envelope at `decibels`.
    private struct Placed {
        let id: ClipID
        let start: Int
        let length: Int
        var fadeIn: Frames = 0
        var fadeOut: Frames = 0
        var decibels = 0.0
    }

    /// Track t1 with `clips`, and the match, the compressor, and the clip gain of the session of a `Gap`.
    private static func session(_ package: MixPackage, _ clips: [Placed]) throws -> Session {
        var session = package.session
        try session.addTrack("t1", name: "t1", layout: .stereo)
        for clip in clips {
            let points = [GainEnvelope.Point(frame: 0, gain: try #require(Gain(dB: clip.decibels)))]
            let fades = try #require(Fades(fadeIn: clip.fadeIn, fadeOut: clip.fadeOut))
            try session.place(
                Clip(
                    id: clip.id, file: "n", start: Frames(clip.start), offset: 0, length: Frames(clip.length),
                    gain: #require(Gain(dB: -30)), fades: fades, envelope: #require(GainEnvelope(points))),
                on: "t1")
        }
        try session.setMatch(["t1": MixReaderMatchTests.match()])
        return with(try compressor(1), session, tracks: ["t1"])
    }

    /// The level in dBFS RMS of each 96 frames of `samples`, every 48 frames.
    private static func levels(_ samples: [Double]) -> [Double] {
        stride(from: 0, through: samples.count - 96, by: 48).map { start in
            let power = samples[start..<start + 96].reduce(0) { $0 + $1 * $1 } / 96
            return 10 * log10(power + 1e-30)
        }
    }

    /// The largest change of the factor from one frame of the gap to the next, both with sound, in the
    /// level of the gap there. The factor of a frame is `played` over `plain`, the render with no
    /// envelope. The first frame follows the factor of clip A, and the start of clip B breaks the ring
    /// of clip A, `ring`.
    private static func largestBreak(
        _ played: [[Float]], plain: [[Float]], ring: [[Float]], factors: (Double, Double)
    ) -> Double {
        let sound = plain.map { levels($0.map(Double.init)) }
        let ringEnd = ring.map { levels($0.map(Double.init)).last ?? -300 }.max() ?? -300
        var (before, largest) = (Double?(factors.0), -300.0)
        for frame in plain[0].indices {
            let channel = abs(plain[0][frame]) >= abs(plain[1][frame]) ? 0 : 1
            guard plain[channel][frame] != 0 else {
                before = nil
                continue
            }
            let factor = Double(played[channel][frame]) / Double(plain[channel][frame])
            if let before, abs(factor - before) > 1e-6 {
                let level = sound[channel][min(frame / 48, sound[channel].count - 1)]
                largest = max(largest, level + 20 * log10(abs(factor - before)))
            }
            before = factor
        }
        if let before, abs(factors.1 - before) > 1e-6 {
            largest = max(largest, ringEnd + 20 * log10(abs(factors.1 - before)))
        }
        return largest
    }

    /// Expects, for 0 dB before -40 dB and for -40 dB before 0 dB, no break of the factor in `gap`, and
    /// a played gap within `gap.limit` of the oracle.
    private static func expectNoBreak(_ gap: Gap, in package: MixPackage, _ name: String) throws {
        let range = Frames(60_000)..<Frames(60_000 + gap.frames)
        let plain = try package.mix(range, session: session(package, gap))
        let first = try package.mix(range, session: session(package, gap, silent: "B"))
        let second = try package.mix(range, session: session(package, gap, silent: "A"))
        for decibels in [(0.0, -40.0), (-40.0, 0.0)] {
            let played = try package.mix(range, session: session(package, gap, decibels: decibels))
            let factors = (pow(10, decibels.0 / 20), pow(10, decibels.1 / 20))
            let label = "\(name), \(decibels.0) dB before \(decibels.1) dB"
            let largest = largestBreak(played, plain: plain, ring: first, factors: factors)
            #expect(largest <= breakLimit, "\(label): a break of the factor at \(largest) dBFS")
            for channel in 0..<2 {
                let difference = plain[channel].indices.map { frame -> Double in
                    let (a, b) = (Double(first[channel][frame]), Double(second[channel][frame]))
                    return Double(played[channel][frame]) - (factors.0 * a + factors.1 * b)
                }
                let error = levels(difference).max() ?? 0
                #expect(error <= gap.limit, "\(label), channel \(channel): \(error) dBFS from the two clips")
            }
        }
    }

    /// C10 e: with a match and an EQ, the envelope has no break in a gap shorter and longer than the EQ
    /// ring: a hard end before a long fade-in, a long fade-out before a hard start, and two hard edges.
    /// In the last gap the two sounds do not overlap.
    @Test func anEQRingAndAMatchRampShareTheGapWithNoBreak() throws {
        let package = try Self.package()
        let (longest, voice) = (try EQSectionsTests.longest.eq(), TrackEQ.Preset.voice.eq)
        let gaps: [(String, Gap)] = [
            ("a hard end before a long fade-in", Gap(frames: 5_000, fadeIn: 8_192, eq: longest, limit: -90)),
            ("the same with the Voice EQ", Gap(frames: 5_000, fadeIn: 8_192, eq: voice, limit: -110)),
            ("the same past the ring", Gap(frames: 9_000, fadeIn: 8_192, eq: longest, limit: -110)),
            ("a long fade-out before a hard start", Gap(frames: 5_000, fadeOut: 8_192, eq: longest, limit: -103)),
            ("two hard edges", Gap(frames: 1_000, eq: longest, limit: -72)),
            ("two hard edges past the ramps", Gap(frames: 1_600, eq: longest, limit: -81)),
            ("two hard edges past the ring", Gap(frames: 7_100, eq: longest, limit: -125)),
        ]
        for (name, gap) in gaps { try Self.expectNoBreak(gap, in: package, name) }
    }

    /// C10 c: with a match and no EQ, the envelope has no break where the match ring of clip A plays
    /// through the gate ramp of clip B, and where the two ramps overlap. In the last gap they do not.
    @Test func twoMatchRampsShareTheGapWithNoBreak() throws {
        let package = try Self.package()
        let gaps: [(String, Gap)] = [
            ("a hard end before a long fade-in", Gap(frames: 5_000, fadeIn: 8_192, limit: -98)),
            ("a long fade-out before a hard start", Gap(frames: 5_000, fadeOut: 8_192, limit: -103)),
            ("two hard edges", Gap(frames: 1_000, limit: -87)),
            ("two hard edges past the ramps", Gap(frames: 3_000, limit: -97)),
        ]
        for (name, gap) in gaps { try Self.expectNoBreak(gap, in: package, name) }
    }

    /// C10 f: chunks of 4,800 and of 4,801 frames, and chunks that start in the gap, render the samples
    /// of one whole render within 3e-6, for a gap shorter and longer than the match context, with and
    /// with no EQ.
    @Test func aGapOfAMatchedTrackGivesOneOutputForEachReadPattern() throws {
        let package = try Self.package()
        let longest = try EQSectionsTests.longest.eq()
        let length = 86_400
        for gap in [
            Gap(frames: 5_000, fadeIn: 8_192, eq: longest), Gap(frames: 9_000, fadeIn: 8_192, eq: longest),
            Gap(frames: 1_000),
        ] {
            let session = try Self.session(package, gap, decibels: (0, -40))
            let whole = try package.render(
                MixReader(package: package.url, session: session, span: length), 0..<Frames(length))
            for (size, first) in [(4_800, 0), (4_801, 0), (4_800, 60_700)] {
                let largest = try Self.chunkError(
                    package, MixReader(package: package.url, session: session), whole, size: size, step: size,
                    from: first, to: length)
                #expect(
                    largest <= 3e-6,
                    "a gap of \(gap.frames): chunks of \(size) from \(first) are \(largest) from one render")
            }
        }
    }

    /// C10 c and f with a third clip: clip B has 480 frames, and the gate ramp of clip C opens before the
    /// one of clip B, so the match ring of clip A still sounds there. The envelope has no break, and a chunk
    /// whose read holds no clip A renders the samples of one whole render. Limits: when the ramp of clip C
    /// does not count, the test reads -85 and -89 dBFS, and 3.6e-5 at the long gap. The chain model gives
    /// -133 dBFS and 0 when it does.
    @Test func theRampOfALaterClipSharesTheGapToo() throws {
        let package = try Self.package()
        for gap in [1_536, 16_000] {
            let second = 60_000 + gap
            func made(_ dB: Double) throws -> Session {
                try Self.session(
                    package,
                    [
                        Placed(id: "A", start: 10_000, length: 50_000),
                        Placed(id: "B", start: second, length: 480, decibels: dB),
                        Placed(id: "C", start: second + 960, length: 50_000, fadeIn: 8_192),
                    ])
            }
            let range = Frames(60_000)..<Frames(second)
            let (plain, session) = (try package.mix(range, session: made(0)), try made(-40))
            let played = try package.mix(range, session: session)
            let largest = Self.largestBreak(played, plain: plain, ring: plain, factors: (1, 0.01))
            #expect(largest <= -115, "a gap of \(gap): a break of the factor at \(largest) dBFS")

            // This chunk starts past the read of clip A only in the longer gap.
            let whole = try package.render(
                MixReader(package: package.url, session: session, span: 86_400), 0..<Frames(86_400))
            let error = try Self.chunkError(
                package, MixReader(package: package.url, session: session), whole, size: 4_800, step: 4_800,
                from: 74_400, to: 79_200)
            #expect(error <= 3e-6, "a gap of \(gap): the chunk is \(error) from one render")
        }
    }

    /// C10 c, the mirror with clip C first: clip A has 480 frames, and the gate ramp of clip C closes after
    /// the one of clip A, so the match ring of clip A still sounds where the factor of clip B begins. The
    /// chain model gives -82 dBFS when the ramp of clip C does not count, and -130 dBFS when it does.
    @Test func theRampOfAnEarlierClipSharesTheGapToo() throws {
        let package = try Self.package()
        func made(_ dB: Double) throws -> Session {
            try Self.session(
                package,
                [
                    Placed(id: "C", start: 10_000, length: 50_000, fadeOut: 8_192),
                    Placed(id: "A", start: 60_480, length: 480),
                    Placed(id: "B", start: 62_496, length: 50_000, decibels: dB),
                ])
        }
        let range = Frames(60_960)..<Frames(62_496)
        let (plain, played) = (try package.mix(range, session: made(0)), try package.mix(range, session: made(-40)))

        let largest = Self.largestBreak(played, plain: plain, ring: plain, factors: (1, 0.01))

        #expect(largest <= Self.breakLimit, "a break of the factor at \(largest) dBFS")
    }
}
