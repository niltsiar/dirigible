import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Criterion C2 of decision 0085 D3: the pan of a track in each path of `MixReader`. A fixture
/// renders in chunks of 4,800 frames, so the plain, the faded, and the enveloped parts each run.
struct MixReaderPanTests {
    enum Path: String, CaseIterable, CustomStringConvertible {
        case plainMono, plainStereo, matchAndEQMono, eqStereo, compressedMono, compressedStereo

        var description: String { rawValue }

        var layout: ChannelLayout {
            switch self {
            case .plainMono, .matchAndEQMono, .compressedMono: .mono
            case .plainStereo, .eqStereo, .compressedStereo: .stereo
            }
        }

        /// The FFT filter of a match or an EQ rounds each block, not each frame.
        var filtered: Bool { self == .matchAndEQMono || self == .eqStereo }
    }

    static let length = 60_000

    /// Track t1 of `path` with a track gain of -4 dB, on bursts of noise: clip A at 2,000 with a
    /// clip gain of -2 dB and fades of 4,800 frames, whose first frame has a fade factor of 0, and
    /// clip B at 30,000 with an envelope from -3 dB to 0 dB and a fade-in of 2,400 frames. With
    /// `silentRight`, the right channel of a stereo file is 0.
    static func package(_ path: Path, silentRight: Bool = false) throws -> MixPackage {
        let package = try MixPackage()
        let left = MixReaderCompressorTests.bursts(length, seed: 1)
        let right =
            silentRight ? [Float](repeating: 0, count: length) : MixReaderCompressorTests.bursts(length, seed: 2)
        try package.addFile("n", channels: path.layout == .mono ? [left] : [left, right])
        try package.session.addTrack("t1", name: "t1", layout: path.layout)
        try package.session.place(
            Clip(
                id: "A", file: "n", start: 2_000, offset: 0, length: 24_000, gain: #require(Gain(dB: -2)),
                fades: #require(Fades(fadeIn: 4_800, fadeOut: 4_800))), on: "t1")
        let duck = try #require(Gain(dB: -3))
        let envelope = try #require(
            GainEnvelope([.init(frame: 24_000, gain: duck), .init(frame: 36_000, gain: .zero)]))
        try package.session.place(
            Clip(id: "B", file: "n", start: 30_000, offset: 24_000, length: 24_000, envelope: envelope), on: "t1")
        try package.session.setFades(["B": #require(Fades(fadeIn: 2_400, fadeOut: 0))])
        try package.session.setGain(#require(Gain(dB: -4)), track: "t1")
        switch path {
        case .plainMono, .plainStereo: break
        case .matchAndEQMono:
            try package.session.setMatch(["t1": MixReaderMatchTests.match()])
            package.session.tracks[0].eq = try EQSectionsTests.voice.eq()
        case .eqStereo:
            package.session.tracks[0].eq = try EQSectionsTests.voice.eq()
        case .compressedMono, .compressedStereo:
            package.session = MixReaderCompressorTests.with(
                try MixReaderCompressorTests.compressor(100), package.session, tracks: ["t1"])
        }
        return package
    }

    static func panned(_ session: Session, _ position: Int) throws -> Session {
        var session = session
        session.tracks[0].pan = try TrackPan(position)
        return session
    }

    /// The mix over 0 ..< `length` from one reader of `session`, in chunks of 4,800 frames.
    static func render(_ package: MixPackage, _ session: Session) throws -> [[Float]] {
        let reader = MixReader(package: package.url, session: session)
        var mix: [[Float]] = [[], []]
        for start in stride(from: 0, to: length, by: 4_800) {
            let part = try package.render(reader, Frames(start)..<Frames(start + 4_800))
            mix[0] += part[0]
            mix[1] += part[1]
        }
        return mix
    }

    static func bits(_ mix: [[Float]]) -> [[UInt32]] { mix.map { $0.map(\.bitPattern) } }

    /// The largest error of `played` from `base` times `factor`: relative at each frame, or
    /// relative to the peak of the expected channel with `peak`.
    static func error(_ played: [Float], _ base: [Float], _ factor: Double, peak: Bool) -> Double {
        let expected = base.map { Double($0) * factor }
        guard !peak else { return maxError(played, expected) / (expected.map(abs).max() ?? 1) }
        var largest = 0.0
        for (played, expected) in zip(played, expected) {
            let error =
                expected == 0 ? (played == 0 ? 0 : Double.infinity) : abs(Double(played) - expected) / abs(expected)
            largest = largerError(largest, error)
        }
        return largest
    }

    /// C2 (a): the fixture at p = -50 through `Session.centeringPans` renders the bits of the
    /// fixture at p = 0. Near input: p = 1 with no transform plays another render.
    @Test(arguments: Path.allCases) func aCenterPanKeepsTheBaseBits(path: Path) throws {
        let package = try Self.package(path)
        let base = try Self.render(package, package.session)
        let centered = try Self.render(package, Self.panned(package.session, -50).centeringPans)
        let same = Self.bits(centered) == Self.bits(base)
        #expect(same, "\(path): the centered pan renders the base bits")
        let near = try Self.render(package, Self.panned(package.session, 1))
        let plays = Self.bits(near) != Self.bits(base)
        #expect(plays, "\(path): p 1 plays")
    }

    /// C2 (b): at p = -50, each channel is the channel of the p = 0 render times the factor of
    /// `TrackPan.factors(for:)`: within 1e-6 relative at each frame, or of the channel peak after
    /// an FFT filter. Near input: the mono law on a stereo track is more than 1e-3 off.
    @Test(arguments: Path.allCases) func aPannedTrackPlaysTheLaw(path: Path) throws {
        let package = try Self.package(path)
        let base = try Self.render(package, package.session)
        let pan = try TrackPan(-50)
        let played = try Self.render(package, Self.panned(package.session, -50))
        let factors = pan.factors(for: path.layout)
        for (channel, factor) in [(0, factors.left), (1, factors.right)] {
            let error = Self.error(played[channel], base[channel], factor, peak: path.filtered)
            #expect(error <= 1e-6, "\(path), channel \(channel): \(error) from the law")
        }
        if path.layout == .stereo {
            let mono = pan.factors(for: .mono)
            let wrong = max(
                Self.error(played[0], base[0], mono.left, peak: true),
                Self.error(played[1], base[1], mono.right, peak: true))
            #expect(wrong > 1e-3, "\(path): the mono law is only \(wrong) off")
        }
    }

    /// C2 (c): at p = -100 and p = +100, every sample is finite, also where the fade factor is 0,
    /// the near side plays, and each frame of the far side is bit 0.
    @Test(arguments: Path.allCases) func aHardPanStaysFinite(path: Path) throws {
        let package = try Self.package(path)
        for position in [-100, 100] {
            let played = try Self.render(package, Self.panned(package.session, position))
            let (near, far) = position < 0 ? (0, 1) : (1, 0)
            #expect(played.allSatisfy { $0.allSatisfy(\.isFinite) }, "\(path) p \(position): a sample is not finite")
            #expect(played[near].contains { $0 != 0 }, "\(path) p \(position): the near side plays")
            #expect(played[far].allSatisfy { $0.bitPattern == 0 }, "\(path) p \(position): the far side is bit 0")
        }
    }

    /// C2 (d): the pan of a compressed stereo track comes after the detector: at p = -100 the left
    /// channel is the left of the p = 0 render within 1e-6 and the right is 0, and p = +100 is the
    /// mirror. Near input: a balance before the detector, a file with a silent right side, changes
    /// the left by more than 1e-3.
    @Test func thePanComesAfterTheCompressor() throws {
        let package = try Self.package(.compressedStereo)
        let base = try Self.render(package, package.session)
        let dry = try Self.render(package, MixReaderCompressorTests.with(.off, package.session, tracks: ["t1"]))
        #expect(maxError(base[0], dry[0]) > 1e-3, "the compressor plays")
        for position in [-100, 100] {
            let played = try Self.render(package, Self.panned(package.session, position))
            let (near, far) = position < 0 ? (0, 1) : (1, 0)
            #expect(maxError(played[near], base[near]) <= 1e-6, "p \(position): the near side is the p 0 render")
            #expect(played[far].allSatisfy { $0 == 0 }, "p \(position): the far side is 0")
            #expect(played.allSatisfy { $0.allSatisfy(\.isFinite) }, "p \(position): a sample is not finite")
        }
        let oneSide = try Self.package(.compressedStereo, silentRight: true)
        let before = try Self.render(oneSide, oneSide.session)
        #expect(maxError(before[0], base[0]) > 1e-3, "the detector of a balance before it reads half the power")
    }
}
