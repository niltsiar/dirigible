import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Noise from -0.125 to 0.125, each value a multiple of 2^-23, so a 24-bit WAV holds it exactly.
func eighthNoise(_ frames: Int, seed: UInt64) -> [Float] {
    var state = seed
    return (0..<frames).map { _ in
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Float(Int(state >> 43) - 1_048_576) / 8_388_608
    }
}

/// `samples` through `sections`, each [b0, b1, b2, a1, a2], in transposed direct form II in Double,
/// from a zero state at frame 0: the oracle of the record monitor.
func sectionsRun(_ sections: [[Double]], _ samples: [Float]) -> [Double] {
    var signal = samples.map(Double.init)
    for k in sections {
        var (s1, s2) = (0.0, 0.0)
        for n in signal.indices {
            let x = signal[n]
            let y = k[0] * x + s1
            s1 = k[1] * x - k[3] * y + s2
            s2 = k[2] * x - k[4] * y
            signal[n] = y
        }
    }
    return signal
}

/// C11 b of run track-eq (decision 0083 D5): the record monitor plays the EQ of a track with the
/// phase of the track stage, and each track plays its own sections. C7 b and f of run
/// track-compressor (decision 0084 D5): it plays the compressor of the stage. The ring runs at
/// 48 kHz, and each track fades in over 240 frames.
struct ListenPushTests {
    static let blocks = 40

    /// The played frame of input frame 0 of `signal`, and the first input frame that the ring
    /// plays: the ring plays zeros while it primes, then skips to its target fill, so no input
    /// frame before `start` plays. A dry ring of channel 1 finds both.
    static func played(_ signal: DeviceSignal) -> (first: Int, start: Int)? {
        var dry = SignalRun(signal)
        defer { dry.ring.deallocate() }
        dry.ring.setMix([ListenTrack(id: "dry", channels: .mono(1), gain: 1)])
        dry.run(blocks)
        let input = signal.channels[0]
        guard let first = ListenRingMixMatchTests.firstPlayed(dry.played.left, input) else { return nil }
        var start = min(input.count, dry.played.left.count - first)
        while start > max(0, -first) && dry.played.left[first + start - 1] == input[start - 1] { start -= 1 }
        return (first, start)
    }

    /// An EQ-only stereo track plays, at each played frame after its fade-in, the samples of the
    /// `MixReader` track stage on the same input within 1e-5: the same phase, not only the same
    /// magnitude. The Voice preset.
    @Test func anEQTrackPlaysThePlayerSamples() throws {
        let frames = Self.blocks * 512
        let package = try MixPackage()
        try package.addFile("n", channels: [eighthNoise(frames, seed: 1), eighthNoise(frames, seed: 2)])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "n", start: 0, offset: 0, length: Frames(frames))
        let plain = try package.mix(0..<Frames(frames))
        let voice = try EQSectionsTests.voice.eq()
        var equalized = package.session
        let index = try #require(equalized.tracks.firstIndex(where: { $0.id == "t1" }))
        equalized.tracks[index].eq = voice
        let stage = try package.mix(0..<Frames(frames), session: equalized)
        let signal = DeviceSignal(channels: plain, layout: [1, 1])
        var run = SignalRun(signal)
        defer { run.ring.deallocate() }
        let track = ListenTrack(id: "t1", channels: .stereo(1, 2), gain: 1)
        run.ring.setMix([track], eqs: ["t1": EQSections(voice, sampleRate: 48_000)])
        run.run(Self.blocks)
        let (first, start) = try #require(Self.played(signal), "the dry ring plays its input")
        var errors: [Double] = []
        for frame in max(240, start)..<frames - first {
            let left = Double(run.played.left[first + frame]) - Double(stage[0][frame])
            let right = Double(run.played.right[first + frame]) - Double(stage[1][frame])
            errors.append(max(abs(left), abs(right)))
        }
        let error = errors.max() ?? .infinity
        let moved = zip(plain[0], stage[0]).map { abs($0 - $1) }.max() ?? 0
        #expect(moved > 1e-3, "control: the Voice EQ moves the stage samples by \(moved)")
        #expect(error <= 1e-5, "C11 b: the monitor plays \(error) off the stage samples of the Voice EQ")
    }

    /// Two stereo tracks, on channels 1 and 2 and on channels 3 and 4, each with its own match and
    /// its own EQ: each played frame after the fade-in is the sum of the Double oracles of the two
    /// tracks (the match sections, then the cookbook EQ sections) within 1e-5. A stride that puts
    /// the slots or the state of one track in the other fails it.
    @Test func eachTrackPlaysItsOwnMatchAndEQ() throws {
        let frames = Self.blocks * 512
        let inputs = (1...4).map { eighthNoise(frames, seed: UInt64($0)) }
        let signal = DeviceSignal(channels: inputs, layout: [1, 1, 1, 1])
        let matches = [
            MatchCascade(gains: try MatchCorpus.gains(MatchCorpus.p7Older, amount: 75), sampleRate: 48_000),
            MatchCascade(gains: try MatchCorpus.gains(MatchCorpus.interview, amount: 100), sampleRate: 48_000),
        ]
        let specs = [
            EQSectionsTests.voice,
            Spec(highPass: 120, low: (300, 60, 80), mid: (1_500, -40, 200), high: (6_000, -30, 120)),
        ]
        let eqs: [TrackID: EQSections] = [
            "t1": EQSections(try specs[0].eq(), sampleRate: 48_000),
            "t2": EQSections(try specs[1].eq(), sampleRate: 48_000),
        ]
        let tracks = [
            ListenTrack(id: "t1", channels: .stereo(1, 2), gain: 1),
            ListenTrack(id: "t2", channels: .stereo(3, 4), gain: 1),
        ]
        var run = SignalRun(signal)
        defer { run.ring.deallocate() }
        run.ring.setMix(tracks, cascades: ["t1": matches[0], "t2": matches[1]], eqs: eqs)
        run.run(Self.blocks)
        let (first, start) = try #require(Self.played(signal), "the dry ring plays its input")
        let oracles = (0..<2).map { track in
            let cascade = matches[track]
            let match = (0..<cascade.sectionCount).map { Array(cascade.coefficients[5 * $0..<5 * $0 + 5]) }
            return match + specs[track].sections(rate: 48_000)
        }
        let left = zip(sectionsRun(oracles[0], inputs[0]), sectionsRun(oracles[1], inputs[2])).map { $0 + $1 }
        let right = zip(sectionsRun(oracles[0], inputs[1]), sectionsRun(oracles[1], inputs[3])).map { $0 + $1 }
        var errors: [Double] = []
        for frame in max(240, start)..<frames - first {
            let leftError: Double = Double(run.played.left[first + frame]) - left[frame]
            let rightError: Double = Double(run.played.right[first + frame]) - right[frame]
            errors.append(max(abs(leftError), abs(rightError)))
        }
        let error = errors.max() ?? .infinity
        #expect(error <= 1e-5, "C11 b: t1 and t2 play \(error) off the sum of their own oracles")
    }

    static func compressor(_ amount: Int) throws -> CompressorDetector.Parameters {
        try #require(
            CompressorDetector.Parameters(
                curve: try TrackCompressor.Amount(amount).curve, noiseGate: nil, sampleRate: 48_000))
    }

    /// C7 b of run track-compressor (decision 0084 D5): the push input starts at session frame 0, a
    /// grid frame, so the push and the stage have the same grid phase. At amount 100, a
    /// compressor-only stereo track plays the samples of the `MixReader` stage within 1e-6, and a
    /// track with the Voice EQ and the compressor within 2e-5. Near input: the push at amount 99,
    /// and the push of the input from session frame 1 (grid phase 1), play more than 2e-5 off the
    /// stage. The noise is about -23 dBFS RMS, with a burst 6 times louder for 20 ms.
    @Test func aCompressedTrackPlaysThePlayerSamples() throws {
        let frames = Self.blocks * 512
        let input = { (seed: UInt64) in
            eighthNoise(frames, seed: seed).enumerated().map { $0 >= 9_600 && $0 < 10_560 ? 6 * $1 : $1 }
        }
        let package = try MixPackage()
        try package.addFile("n", channels: [input(1), input(2)])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "n", start: 0, offset: 0, length: Frames(frames))
        let plain = try package.mix(0..<Frames(frames))
        let voice = try EQSectionsTests.voice.eq()
        let full = try MixReaderCompressorTests.compressor(100)
        let session = package.session
        let stage = try package.mix(
            0..<Frames(frames), session: MixReaderCompressorTests.with(full, session, tracks: ["t1"]))
        let equalized = try package.mix(
            0..<Frames(frames), session: MixReaderCompressorTests.with(full, eq: voice, session, tracks: ["t1"]))
        // The largest difference of the push of the input from session frame `offset` to `reference`.
        func error(_ reference: [[Float]], amount: Int, eq: TrackEQ? = nil, offset: Int = 0) throws -> Double {
            let shifted = plain.map { Array($0[offset...]) + [Float](repeating: 0, count: offset) }
            let signal = DeviceSignal(channels: shifted, layout: [1, 1])
            var run = SignalRun(signal)
            defer { run.ring.deallocate() }
            let eqs: [TrackID: EQSections] = eq.map { ["t1": EQSections($0, sampleRate: 48_000)] } ?? [:]
            run.ring.setMix(
                [ListenTrack(id: "t1", channels: .stereo(1, 2), gain: 1)], eqs: eqs,
                compressors: ["t1": try Self.compressor(amount)])
            run.run(Self.blocks)
            let (first, start) = try #require(Self.played(signal), "the dry ring plays its input")
            var largest = 0.0
            for frame in max(240, start)..<frames - first - offset {
                let left = Double(run.played.left[first + frame]) - Double(reference[0][frame + offset])
                let right = Double(run.played.right[first + frame]) - Double(reference[1][frame + offset])
                largest = max(largest, abs(left), abs(right))
            }
            return largest
        }
        let moved = zip(plain[0], stage[0]).map { abs($0 - $1) }.max() ?? 0
        #expect(moved > 1e-3, "control: the compressor moves the stage samples by \(moved)")
        let compressorOnly = try error(stage, amount: 100)
        #expect(compressorOnly <= 1e-6, "C7 b: a compressor-only track plays \(compressorOnly) off the stage")
        let withEQ = try error(equalized, amount: 100, eq: voice)
        #expect(withEQ <= 2e-5, "C7 b: an EQ and compressor track plays \(withEQ) off the stage")
        let otherAmount = try error(stage, amount: 99)
        #expect(otherAmount > 2e-5, "near input: amount 99 plays only \(otherAmount) off the stage of 100")
        let otherPhase = try error(stage, amount: 100, offset: 1)
        #expect(otherPhase > 2e-5, "near input: grid phase 1 plays only \(otherPhase) off the stage")
    }

    /// C7 f of run track-compressor (decision 0084 D2): a NaN, +inf, or -inf input sample on a
    /// compressor-only track plays with no trap, and the detector counts it as power 0: each other
    /// played frame equals the run with a 0 there. Near input: a sample of 9.0 counts as 8.0, and a
    /// sample of 8.0 changes the frames after it.
    @Test func aNonFiniteSamplePlaysWithNoTrap() throws {
        let frames = Self.blocks * 512
        let (left, right) = (eighthNoise(frames, seed: 3), eighthNoise(frames, seed: 4))
        let changed = 5_000
        let full = try Self.compressor(100)
        func played(_ sample: Float) -> Played {
            var channel = left
            channel[changed] = sample
            var run = SignalRun(DeviceSignal(channels: [channel, right], layout: [1, 1]))
            defer { run.ring.deallocate() }
            run.ring.setMix([ListenTrack(id: "t1", channels: .stereo(1, 2), gain: 1)], compressors: ["t1": full])
            run.run(Self.blocks)
            return run.played
        }
        let (first, _) = try #require(Self.played(DeviceSignal(channels: [left, right], layout: [1, 1])))
        func same(_ one: Played, _ other: Played) -> Bool {
            one.right == other.right
                && one.left.indices.allSatisfy { $0 == first + changed || one.left[$0] == other.left[$0] }
        }
        let zero = played(0)
        for sample in [Float.nan, .infinity, -.infinity] {
            #expect(same(played(sample), zero), "C7 f: a sample of \(sample) counts as power 0")
        }
        #expect(same(played(9), played(8)), "C7 f: a sample of 9.0 counts as 8.0")
        #expect(!same(played(8), zero), "control: a sample of 8.0 changes the gain of the frames after it")
    }

    /// C13 of run track-compressor (decision 0084 D8): after each push, the ring gives the largest e
    /// of each compressed track over the push. A 1 kHz sine at -10 dBFS RMS at amount 100 gives
    /// 19.5 dB, a sine at -50 dBFS RMS, under the knee start, gives 0, and a dry track no value.
    @Test func thePushGivesTheReduction() throws {
        let frames = Self.blocks * 512
        let sine = { (dBFS: Double) in
            (0..<frames).map { Float(pow(10, dBFS / 20) * 2.squareRoot() * sin(2 * Double.pi * Double($0) / 48)) }
        }
        let (loud, quiet) = (sine(-10), sine(-50))
        var run = SignalRun(DeviceSignal(channels: [loud, loud, quiet], layout: [1, 1, 1]))
        defer { run.ring.deallocate() }
        let full = try Self.compressor(100)
        run.ring.setMix(
            [
                ListenTrack(id: "t1", channels: .stereo(1, 2), gain: 1),
                ListenTrack(id: "t2", channels: .mono(3), gain: 1), ListenTrack(id: "t3", channels: .mono(1), gain: 1),
            ], compressors: ["t1": full, "t2": full])
        run.run(Self.blocks)
        let reductions = run.ring.reductions
        let value = try #require(reductions["t1"], "C13: the compressed track has a value: \(reductions)")
        #expect(abs(value - 19.5) <= 0.05, "C13: the sine gives 19.5 dB, not \(value)")
        #expect(reductions["t2"] == 0, "C13: a track under the threshold gives 0: \(reductions)")
        #expect(reductions["t3"] == nil, "C13: a dry track gives no value: \(reductions)")
    }

    /// C6 a of run track-pan (decision 0085 D6): after the fade-in, a mono route and a stereo route
    /// at p = -50, -100, and +100 add the track gain times the input times the side factor of
    /// `TrackPan.factors(for:)` to each side within 1e-6, and the far side of a hard pan is 0. At
    /// p = 0 each side plays the bits of the gain times the input, as the base push.
    @Test func aPannedTrackPlaysItsSideGains() throws {
        let frames = Self.blocks * 512
        let inputs = [eighthNoise(frames, seed: 5), eighthNoise(frames, seed: 6)]
        let signal = DeviceSignal(channels: inputs, layout: [1, 1])
        let (first, start) = try #require(Self.played(signal), "the dry ring plays its input")
        let gain = ListenRingMixTests.minus6
        let routes: [(Route.Channels, ChannelLayout, [Float], [Float])] = [
            (.mono(1), .mono, inputs[0], inputs[0]), (.stereo(1, 2), .stereo, inputs[0], inputs[1]),
        ]
        for (channels, layout, leftInput, rightInput) in routes {
            for position in [0, -50, -100, 100] {
                let factors = try TrackPan(position).factors(for: layout)
                var run = SignalRun(signal)
                defer { run.ring.deallocate() }
                run.ring.setMix([ListenTrack(id: "t1", channels: channels, gain: gain, pan: factors)])
                run.run(Self.blocks)
                let played = run.played
                let range = max(240, start)..<frames - first
                var largest = 0.0
                for frame in range {
                    let left =
                        Double(played.left[first + frame]) - Double(gain) * Double(leftInput[frame]) * factors.left
                    let right =
                        Double(played.right[first + frame]) - Double(gain) * Double(rightInput[frame]) * factors.right
                    largest = max(largest, abs(left), abs(right))
                }
                let name = "\(layout) p \(position)"
                #expect(largest <= 1e-6, "C6 a: \(name) plays \(largest) off the gain times the side factor")
                #expect(played.left.allSatisfy(\.isFinite) && played.right.allSatisfy(\.isFinite), "C6 a: \(name)")
                if abs(position) == 100 {
                    let far = position < 0 ? played.right : played.left
                    #expect(far.allSatisfy { $0 == 0 }, "C6 a: \(name): the far side adds more than 0")
                }
                if position == 0 {
                    let bits = range.allSatisfy {
                        played.left[first + $0] == gain * leftInput[$0]
                            && played.right[first + $0] == gain * rightInput[$0]
                    }
                    #expect(bits, "C6 a: \(name) does not play the bits of the base push")
                }
            }
        }
    }

    /// C6 c of run track-pan (decision 0085 D6): a compressed mono track and a compressed stereo
    /// track at p = -100 and +100 play the `MixReader` samples of the same pan within 1e-6 at each
    /// frame, with the push input from session frame 0 (the grid phase of 0084 C7 b). A side gain
    /// before the detector changes the power of the stereo balance, so it fails the stereo case.
    @Test func aPannedCompressedTrackPlaysThePlayerSamples() throws {
        let frames = Self.blocks * 512
        let input = { (seed: UInt64) in
            eighthNoise(frames, seed: seed).enumerated().map { $0 >= 9_600 && $0 < 10_560 ? 6 * $1 : $1 }
        }
        let full = try MixReaderCompressorTests.compressor(100)
        for layout in [ChannelLayout.mono, .stereo] {
            let package = try MixPackage()
            try package.addFile("n", channels: layout == .mono ? [input(1)] : [input(1), input(2)])
            try package.addTrack(
                "t1", layout: layout, clip: "A", file: "n", start: 0, offset: 0, length: Frames(frames))
            let plain = try package.mix(0..<Frames(frames))
            let compressed = MixReaderCompressorTests.with(full, package.session, tracks: ["t1"])
            let signal =
                layout == .mono
                ? DeviceSignal(channels: [plain[0]], layout: [1]) : DeviceSignal(channels: plain, layout: [1, 1])
            let channels: Route.Channels = layout == .mono ? .mono(1) : .stereo(1, 2)
            let (first, start) = try #require(Self.played(signal), "the dry ring plays its input")
            for position in [-100, 100] {
                let stage = try package.mix(0..<Frames(frames), session: MixReaderPanTests.panned(compressed, position))
                let factors = try TrackPan(position).factors(for: layout)
                var run = SignalRun(signal)
                defer { run.ring.deallocate() }
                run.ring.setMix(
                    [ListenTrack(id: "t1", channels: channels, gain: 1, pan: factors)],
                    compressors: ["t1": try Self.compressor(100)])
                run.run(Self.blocks)
                var largest = 0.0
                for frame in max(240, start)..<frames - first {
                    let left = Double(run.played.left[first + frame]) - Double(stage[0][frame])
                    let right = Double(run.played.right[first + frame]) - Double(stage[1][frame])
                    largest = max(largest, abs(left), abs(right))
                }
                let name = "\(layout) p \(position)"
                #expect(largest <= 1e-6, "C6 c: \(name) plays \(largest) off the stage")
                let finite = run.played.left.allSatisfy(\.isFinite) && run.played.right.allSatisfy(\.isFinite)
                #expect(finite, "C6 c: \(name) plays a sample that is not finite")
            }
        }
    }
}
