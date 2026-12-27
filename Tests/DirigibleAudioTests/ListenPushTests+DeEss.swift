import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C8 b and f of run live-deess (decision 0086 D6): the record monitor plays the de-ess of the
/// track stage, and a non-finite input leaves no state in it. The ring runs at 48 kHz, and each
/// track fades in over 240 frames.
extension ListenPushTests {
    static func deess(_ hertz: Int, _ decibels: Int, rate: Int = 48_000) throws -> DeEssDetector.Parameters {
        try #require(DeEssDetector.Parameters(hertz: hertz, decibels: decibels, sampleRate: rate))
    }

    /// C8 b: the push input starts at session frame 0, a grid frame, so the push and the stage have
    /// the same grid phase. A de-ess-only stereo track at 2,000 Hz and 40 dB plays the samples of
    /// the `MixReader` stage within 1e-6, and a track with the Voice EQ, the de-ess, and a
    /// compressor at amount 100 within 2e-5. Near input: the push at 39 dB plays more than 2e-5 off
    /// the stage at 40 dB. The input is the sibilant fixture with its noise burst from frame 9,600.
    @Test func aDeEssedTrackPlaysThePlayerSamples() throws {
        let frames = Self.blocks * 512
        let package = try MixPackage()
        let inputs = [UInt64(1), 2].map { MixReaderDeEssTests.sibilant(frames, seed: $0, burst: 9_600) }
        try package.addFile("s", channels: inputs)
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "s", start: 0, offset: 0, length: Frames(frames))
        let range = Frames(0)..<Frames(frames)
        let plain = try package.mix(range)
        let deess = try MixReaderDeEssTests.deess(2_000, 40)
        let voice = try EQSectionsTests.voice.eq()
        let full = try MixReaderCompressorTests.compressor(100)
        let session = package.session
        let stage = try package.mix(range, session: MixReaderDeEssTests.with(deess, session, tracks: ["t1"]))
        let staged = try package.mix(
            range, session: MixReaderDeEssTests.with(deess, compressor: full, eq: voice, session, tracks: ["t1"]))
        let signal = DeviceSignal(channels: plain, layout: [1, 1])
        let (first, start) = try #require(Self.played(signal), "the dry ring plays its input")
        let compressor = try Self.compressor(100)
        // The largest difference of the push at `decibels` to `reference`.
        func error(_ reference: [[Float]], decibels: Int, eq: TrackEQ? = nil, compressed: Bool = false) throws
            -> Double
        {
            var run = SignalRun(signal)
            defer { run.ring.deallocate() }
            let eqs: [TrackID: EQSections] = eq.map { ["t1": EQSections($0, sampleRate: 48_000)] } ?? [:]
            let compressors: [TrackID: CompressorDetector.Parameters] = compressed ? ["t1": compressor] : [:]
            run.ring.setMix(
                [ListenTrack(id: "t1", channels: .stereo(1, 2), gain: 1)], eqs: eqs, compressors: compressors,
                deesses: ["t1": try Self.deess(2_000, decibels)])
            run.run(Self.blocks)
            return run.played.largestError(to: reference, first: first, in: max(240, start)..<frames - first)
        }
        let moved = zip(plain[0], stage[0]).map { abs($0 - $1) }.max() ?? 0
        #expect(moved > 1e-3, "control: the de-ess moves the stage samples by \(moved)")
        let deessOnly = try error(stage, decibels: 40)
        #expect(deessOnly <= 1e-6, "C8 b: a de-ess-only track plays \(deessOnly) off the stage")
        let withAll = try error(staged, decibels: 40, eq: voice, compressed: true)
        #expect(withAll <= 2e-5, "C8 b: an EQ, de-ess, and compressor track plays \(withAll) off the stage")
        let otherCut = try error(stage, decibels: 39)
        #expect(otherCut > 2e-5, "near input: 39 dB plays only \(otherCut) off the stage of 40 dB")
    }
}
