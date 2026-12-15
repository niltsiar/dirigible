import AVFoundation
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Criterion C3 of decision 0085 D4: the pan in a stereo export and its stems, the center pan in a
/// mono export, its mono stems, and the level reads, and the loudness of a stereo export.
struct ExportPanTests {
    static let frames = 144_000
    static let wav24 = ExportOptions(format: .wav(.bits24), layout: .stereo, rate: .session)
    static let lsb = 1.0 / 8_388_608

    /// The mono track t1 and the stereo track t2, each with one clip of noise over 0 ..< `frames`,
    /// with the pans of `pans`.
    static func package(_ pans: [TrackID: Int] = ["t1": -50, "t2": 30]) throws -> MixPackage {
        let package = try MixPackage()
        try package.addFile("m", channels: [ExportTests.noise(frames: frames, seed: 1)])
        try package.addFile(
            "s", channels: [ExportTests.noise(frames: frames, seed: 2), ExportTests.noise(frames: frames, seed: 3)])
        try package.addTrack("t1", clip: "a", file: "m", start: 0, offset: 0, length: Frames(frames))
        try package.addTrack("t2", layout: .stereo, clip: "b", file: "s", start: 0, offset: 0, length: Frames(frames))
        for index in package.session.tracks.indices {
            if let position = pans[package.session.tracks[index].id] {
                package.session.tracks[index].pan = try TrackPan(position)
            }
        }
        return package
    }

    /// The stereo mix of `tracks` by the law: the render of each track at the center pan times the
    /// factors of its pan.
    static func lawMix(_ package: MixPackage, tracks: Set<TrackID>) throws -> [[Double]] {
        var center = package.session
        for index in center.tracks.indices { center.tracks[index].pan = .center }
        var mix = [[Double]](repeating: [Double](repeating: 0, count: frames), count: 2)
        for track in package.session.tracks where tracks.contains(track.id) {
            let render = try package.render(
                MixReader(package: package.url, session: center, tracks: [track.id]), 0..<Frames(frames))
            let factors = track.pan.factors(for: track.layout)
            for (channel, factor) in [(0, factors.left), (1, factors.right)] {
                for frame in 0..<frames { mix[channel][frame] += Double(render[channel][frame]) * factor }
            }
        }
        return mix
    }

    static func export(_ package: MixPackage, _ options: ExportOptions, tracks: Set<TrackID>? = nil, to name: String)
        throws -> [[Float]]
    {
        try ExportTests.read(ExportTests.export(package, 0..<Frames(frames), tracks: tracks, options, to: name))
            .channels
    }

    static func bits(_ channels: [[Float]]) -> [[UInt32]] { channels.map { $0.map(\.bitPattern) } }

    /// C3 (a): a 24-bit stereo export of a mono track at p = -50 and a stereo track at p = 30
    /// gives the law of each track within one 24-bit step.
    @Test func aStereoExportPlaysThePan() throws {
        let package = try Self.package()
        let written = try Self.export(package, Self.wav24, to: "mix.wav")
        let law = try Self.lawMix(package, tracks: ["t1", "t2"])
        for channel in 0..<2 {
            let error = maxError(written[channel], law[channel])
            #expect(error <= Self.lsb, "channel \(channel): \(error / Self.lsb) LSB from the law")
        }
    }

    /// C3 (b): the mono export of the panned session is the mono export at p = 0, bit for bit.
    /// Near input: the stereo exports of the two sessions differ.
    @Test func aMonoExportHasNoPan() throws {
        let (panned, center) = (try Self.package(), try Self.package([:]))
        let mono = ExportOptions(format: .wav(.bits24), layout: .mono, rate: .session)
        let pannedMono = try Self.export(panned, mono, to: "mono.wav")
        let same = Self.bits(pannedMono) == Self.bits(try Self.export(center, mono, to: "mono.wav"))
        #expect(same, "the mono export has no pan")
        let pannedStereo = try Self.export(panned, Self.wav24, to: "stereo.wav")
        let differs = Self.bits(pannedStereo) != Self.bits(try Self.export(center, Self.wav24, to: "stereo.wav"))
        #expect(differs, "the stereo export plays the pan")
    }

    /// C3 (c): the stereo track stems sum to the stereo export within 1e-6 at each frame, and the
    /// stem of the mono track gives its law within one 24-bit step. The mono stems are the mono
    /// stems at p = 0, bit for bit.
    @Test func theStemsFollowThePan() throws {
        let (panned, center) = (try Self.package(), try Self.package([:]))
        let result = try ExportStemsTests.stems(panned, range: 0..<Frames(Self.frames))
        let folder = panned.folder.url.appending(path: "stems")
        let stems = try result.files.map { try ExportTests.read(folder.appending(path: $0.name)).channels }
        let mix = try Self.export(panned, Self.wav24, to: "mix.wav")
        let law = try Self.lawMix(panned, tracks: ["t1"])
        for channel in 0..<2 {
            let sum = zip(stems[0][channel], stems[1][channel]).map { $0 + $1 }
            #expect(maxError(sum, mix[channel]) <= 1e-6, "channel \(channel): the stems sum to the mix")
            let error = maxError(stems[0][channel], law[channel])
            #expect(error <= Self.lsb, "channel \(channel): the stem of t1 is \(error / Self.lsb) LSB from its law")
        }
        let mono = StemOptions(format: .wav(.bits24), layout: .mono, rate: .session)
        func monoStems(_ package: MixPackage) throws -> [[[UInt32]]] {
            let result = try ExportStemsTests.stems(
                package, range: 0..<Frames(Self.frames), options: mono, name: "mono")
            let folder = package.folder.url.appending(path: "mono")
            return try result.files.map { try Self.bits(ExportTests.read(folder.appending(path: $0.name)).channels) }
        }
        let same = try monoStems(panned) == monoStems(center)
        #expect(same, "the mono stems have no pan")
    }

    /// The integrated loudness of a 32-bit float stereo export of `tracks`.
    static func loudness(_ package: MixPackage, tracks: Set<TrackID>, name: String) throws -> Double {
        let options = ExportOptions(format: .floatCAF, layout: .stereo, rate: .session)
        let url = try ExportTests.export(package, 0..<Frames(frames), tracks: tracks, options, to: name)
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(
            AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        var meter = try #require(LoudnessMeter(sampleRate: 48_000, layout: .stereo))
        meter.feed(buffer)
        return try #require(meter.result().integrated).value
    }

    /// C3 (d): a mono track plays at one loudness at p = 0, -50, and -100 within 0.05 LU; a
    /// stereo track at p = -100 reads 3.01 dB under p = 0 within 0.05 LU.
    @Test func aMonoPanKeepsTheLoudness() throws {
        let center = try Self.loudness(Self.package([:]), tracks: ["t1"], name: "center.caf")
        for position in [-50, -100] {
            let panned = try Self.loudness(Self.package(["t1": position]), tracks: ["t1"], name: "mono.caf")
            #expect(abs(panned - center) <= 0.05, "p \(position): \(panned) LUFS, center \(center) LUFS")
        }
        let stereo = try Self.loudness(Self.package([:]), tracks: ["t2"], name: "center.caf")
        let hard = try Self.loudness(Self.package(["t2": -100]), tracks: ["t2"], name: "hard.caf")
        #expect(abs(stereo - hard - 3.01) <= 0.05, "the balance at p -100 is \(stereo - hard) dB lower")
    }

    /// C3 (e): `mixLevels` and the two sync reads of a session with the stereo track at p = -100
    /// are those at p = 0, bit for bit. Near input: `measureMix`, a stereo export read, differs.
    @Test func theLevelScansHaveNoPan() throws {
        let (panned, center) = (try Self.package(["t2": -100]), try Self.package([:]))
        let range = 0..<Frames(Self.frames)
        func levels(_ package: MixPackage) throws -> LevelSeries {
            try mixLevels(of: nil, in: package.session, package: package.url, range: range, silence: nil).series
        }
        #expect(try levels(panned) == levels(center), "the levels have no pan")
        func syncReads(_ package: MixPackage) throws -> [[UInt32]] {
            let readers = syncReaders(of: "a", to: "t2", in: package.session, package: package.url, open: openMedia)
            return try [readers.clip, readers.reference].map { reader in
                try renderMono(reader, range, rate: 48_000).map(\.bitPattern)
            }
        }
        let same = try syncReads(panned) == syncReads(center)
        #expect(same, "the sync reads have no pan")
        func measure(_ package: MixPackage) throws -> MixMeasure {
            try measureMix(of: nil, in: package.session, package: package.url, range: range).measure
        }
        #expect(try measure(panned) != measure(center), "measureMix reads the pan")
    }
}
