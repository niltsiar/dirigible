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
            var largest = 0.0
            for frame in max(240, start)..<frames - first {
                let left = Double(run.played.left[first + frame]) - Double(reference[0][frame])
                let right = Double(run.played.right[first + frame]) - Double(reference[1][frame])
                largest = max(largest, abs(left), abs(right))
            }
            return largest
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

    /// C8 f: a NaN push leaves no state. A stereo track with a de-ess at 2,000 Hz and 40 dB hears a
    /// 200 Hz vowel at -20 dBFS for 16 pushes, so its release is at 0, then one push of 512 NaN
    /// frames, then the sibilant fixture. The 480-frame box then holds power 0 only, and the flush
    /// sets each split state value to 0, so from push 17 the run plays the frames of a run whose
    /// input is 0 before push 17, bit for bit, each finite. A split state that keeps the NaN plays
    /// NaN after the NaN push. After 8 pushes of a full-scale 2,000 Hz tone the split state holds a
    /// value that is not 0, and after one push of digital silence each value is exactly 0: the state
    /// falls under 1e-30 in 390 frames.
    @Test func aNaNPushLeavesNoState() throws {
        let frames = Self.blocks * 512
        let (nanPush, after) = (16 * 512, 17 * 512)
        let vowel = (0..<frames).map { Float(0.1 * sin(2 * Double.pi * 200 * Double($0) / 48_000)) }
        let input = { (seed: UInt64) -> [Float] in
            let sibilant = MixReaderDeEssTests.sibilant(frames, seed: seed, burst: after)
            return (0..<frames).map { frame in
                frame < nanPush ? vowel[frame] : frame < after ? Float.nan : sibilant[frame]
            }
        }
        let channels = [input(1), input(2)]
        let silentBefore = channels.map { channel in
            channel.enumerated().map { frame, sample in frame < after ? 0 : sample }
        }
        let reference = DeviceSignal(channels: silentBefore, layout: [1, 1])
        let (first, start) = try #require(Self.played(reference), "the dry ring plays its input")
        try #require(start <= after && first >= 0, "the ring plays the pushes after the NaN push")
        let parameters = try Self.deess(2_000, 40)
        let track = [ListenTrack(id: "t1", channels: .stereo(1, 2), gain: 1)]
        var run = SignalRun(DeviceSignal(channels: channels, layout: [1, 1]))
        var cold = SignalRun(reference)
        defer { for ring in [run.ring, cold.ring] { ring.deallocate() } }
        run.ring.setMix(track, deesses: ["t1": parameters])
        cold.ring.setMix(track, deesses: ["t1": parameters])
        run.run(Self.blocks)
        cold.run(Self.blocks)
        let span = first + after..<run.played.left.count
        let finite = span.allSatisfy { run.played.left[$0].isFinite && run.played.right[$0].isFinite }
        let same = span.allSatisfy {
            run.played.left[$0] == cold.played.left[$0] && run.played.right[$0] == cold.played.right[$0]
        }
        let cut = span.map { abs(Double(cold.played.left[$0]) - Double(silentBefore[0][$0 - first])) }.max() ?? 0
        #expect(cut > 1e-3, "control: the de-ess moves the played frames by \(cut) after the NaN push")
        #expect(finite, "C8 f: a frame after the NaN push is not finite")
        #expect(same, "C8 f: after the NaN push the run does not play the frames of a zero-state start")

        let tone = (0..<9 * 512).map { (frame: Int) -> Float in
            frame < 8 * 512 ? Float(sin(2 * Double.pi * 2_000 * Double(frame) / 48_000)) : 0
        }
        var loud = SignalRun(DeviceSignal(channels: [tone, tone], layout: [1, 1]))
        defer { loud.ring.deallocate() }
        loud.ring.setMix(track, deesses: ["t1": parameters])
        loud.run(8)
        let ringing = loud.ring.deessSplit(of: "t1")
        loud.run(1)
        let flushed = loud.ring.deessSplit(of: "t1")
        #expect(ringing.contains { $0 != 0 }, "control: the tone leaves no split state that is not 0: \(ringing)")
        let zero = flushed.count == 16 && flushed.allSatisfy { $0 == 0 }
        #expect(zero, "C8 f: after one push of digital silence the split state is \(flushed)")
    }
}
