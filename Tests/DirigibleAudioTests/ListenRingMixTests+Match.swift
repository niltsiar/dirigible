import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A listen ring at 48 kHz that plays `signal` one push and one pull of 512 frames at a time, each
/// block after the block before it.
struct SignalRun {
    let ring = ListenRing(rate: 48_000, inputBlock: 512, pull: 512)
    let signal: DeviceSignal
    var played = Played()
    private var next = 0

    init(_ signal: DeviceSignal) {
        self.signal = signal
        ring.storeSpeakers(false, ticket: 1)
    }

    mutating func run(_ blocks: Int) {
        for _ in 0..<blocks {
            withPaddedList(signal, next..<next + 512) { ring.push($0) }
            played.pull(ring, frames: 512)
            next += 512
        }
    }
}

/// C7 b, d, and e, and C20 b of run record-monitor-fader: the match cascade of a listened track in
/// the listen push. The match is p7-older at amount 75 at 48 kHz, and the wet crossfade lasts 5 ms:
/// 240 frames. A test that compares the last 1024 played frames runs 6 blocks after its change,
/// so the frames are past the ramp at any ring delay under 1024 frames.
struct ListenRingMixMatchTests {
    static let blocks = 30
    static let fiveKilohertz = ThirdOctave.centers.firstIndex(of: 5000)!

    static func cascade(amount: Int = 75) throws -> MatchCascade {
        MatchCascade(gains: try MatchCorpus.gains(MatchCorpus.p7Older, amount: amount), sampleRate: 48_000)
    }

    /// Channel 1 is `dc` plus each sine of `parts` (amplitude, hertz) at 48 kHz, and channel 2 is
    /// 0.25. With `silentBefore`, channel 1 is 0 before that frame.
    static func signal(dc: Float = 0, _ parts: [(Double, Double)], silentBefore: Int = 0) -> DeviceSignal {
        let frames = blocks * 512
        let first = (0..<frames).map { frame in
            frame < silentBefore
                ? 0
                : dc + Float(parts.reduce(0.0) { $0 + $1.0 * sin(2 * Double.pi * $1.1 * Double(frame) / 48_000) })
        }
        return DeviceSignal(channels: [first, [Float](repeating: 0.25, count: frames)], layout: [1, 1])
    }

    static let tones: [(Double, Double)] = [(0.2, 110), (0.15, 1000), (0.1, 3150), (0.08, 5000)]

    static func track(_ id: TrackID, _ gain: Float = 1) -> ListenTrack {
        ListenTrack(id: id, channels: .mono(1), gain: gain)
    }

    /// The level in dB of the 5 kHz sine in the 192 frames (20 whole periods) from `start`,
    /// against an amplitude of 0.25. Whole periods take out the constant.
    static func fiveKilohertzDecibels(_ frames: [Float], from start: Int) -> Double {
        let w = 2 * Double.pi * 5000 / 48_000
        var (real, imaginary) = (0.0, 0.0)
        for frame in start..<start + 192 {
            real += Double(frames[frame]) * cos(w * Double(frame))
            imaginary += Double(frames[frame]) * sin(w * Double(frame))
        }
        return 20 * log10(2 * (real * real + imaginary * imaginary).squareRoot() / 192 / 0.25)
    }

    /// The played frame of input frame 0: the offset at which `played` equals `input` frame for
    /// frame over the last 4 blocks. The dry track of a reference plays its input at gain 1.
    static func firstPlayed(_ played: [Float], _ input: [Float]) -> Int? {
        let window = (played.count - 2048)..<played.count
        return (-1024...1024).first { (offset: Int) -> Bool in
            window.allSatisfy { (frame: Int) -> Bool in
                let source = frame - offset
                return input.indices.contains(source) && played[frame] == input[source]
            }
        }
    }

    /// C7 b: through the push, on the constant fixture of C1 with a 5 kHz sine on channel 1, a
    /// matched track plays the sine at its band gain (-5.40 dB) within 0.5 dB, and an unmatched
    /// track within 0.01 dB of 0 dB. The match adds no frames to the ring.
    @Test func aMatchedTrackPlaysItsMatch() throws {
        let cascade = try Self.cascade()
        let band = try MatchCorpus.gains(MatchCorpus.p7Older, amount: 75).decibels[Self.fiveKilohertz]
        #expect(abs(band - -5.40) < 0.005, "the 5 kHz band gain of p7-older at 75 is \(band) dB")
        var levels: [Double] = []
        var available: [Int] = []
        for matched in [true, false] {
            var run = SignalRun(Self.signal(dc: 0.5, [(0.25, 5000)]))
            defer { run.ring.deallocate() }
            run.ring.setMix([Self.track("t1")], cascades: matched ? ["t1": cascade] : [:])
            run.run(Self.blocks)
            // Played frame 14000 is after the 0.25 s settle of C7 at any ring delay under 2000 frames.
            levels.append(Self.fiveKilohertzDecibels(run.played.left, from: 14_000))
            available.append(run.ring.available)
        }
        #expect(abs(levels[0] - -5.40) <= 0.5, "C7 b: a matched track plays 5 kHz at \(levels[0]) dB, not -5.40")
        #expect(abs(levels[1]) <= 0.01, "C7 b: an unmatched track plays 5 kHz at \(levels[1]) dB, not 0")
        #expect(available[0] == available[1], "C7 b: the match changes the ring frames: \(available)")
    }

    /// C7 d: a bypass and a removal of a match both reach the push as a track with no cascade.
    /// After the 5 ms span, the track plays each frame of its dry input within 1e-6, so each band
    /// center plays at 0 dB.
    @Test func aBypassedMatchPlaysItsDryInput() throws {
        let cascade = try Self.cascade()
        var run = SignalRun(Self.signal(Self.tones))
        var dry = SignalRun(Self.signal(Self.tones))
        defer {
            run.ring.deallocate()
            dry.ring.deallocate()
        }
        run.ring.setMix([Self.track("t1")], cascades: ["t1": cascade])
        dry.ring.setMix([Self.track("t1")])
        run.run(8)
        dry.run(8)
        run.ring.setMix([Self.track("t1")])
        run.run(6)
        dry.run(6)
        let after = run.played.left.count - 1024
        let difference = zip(run.played.left[after...], dry.played.left[after...]).map { abs($0 - $1) }.max()!
        #expect(difference <= 1e-6, "C7 d: a bypassed match plays \(difference) off its dry input")
    }

    /// The played frames of `run` from the first frame of push `change` on, frame `k` (1 to 240)
    /// against (1 - k/240) x `old` + (k/240) x `new`, within 1e-4; frame 240 is `new` within 1e-6.
    static func expectCrossfade(
        _ run: SignalRun, old: SignalRun, new: SignalRun, dry: SignalRun, change: Int, _ name: String
    ) {
        guard let first = firstPlayed(dry.played.left, dry.signal.channels[0]) else {
            Issue.record("C7 e: the dry reference does not play its input (\(name))")
            return
        }
        let start = first + change * 512
        let misses = (1...240).filter { k in
            let frame = start + k - 1
            let weight = Float(k) / 240
            let expected = (1 - weight) * old.played.left[frame] + weight * new.played.left[frame]
            return abs(run.played.left[frame] - expected) > 1e-4
        }
        #expect(misses.isEmpty, "C7 e: \(name): \(misses.count) frames of the span are off the crossfade")
        let last = start + 239
        #expect(
            abs(run.played.left[last] - new.played.left[last]) <= 1e-6,
            "C7 e: \(name): frame 240 is \(run.played.left[last]), not \(new.played.left[last])")
    }

    /// C7 e: a bypass crossfades from the match to the dry input over 240 frames, and an un-bypass
    /// crossfades from the dry input to a cascade that starts from a zero state: the cascade of a
    /// reference whose input is 0 up to the un-bypass.
    @Test func aBypassCrossfadesOverFiveMilliseconds() throws {
        let cascade = try Self.cascade()
        let matched: [TrackID: MatchCascade] = ["t1": cascade]
        var run = SignalRun(Self.signal(Self.tones))
        var match = SignalRun(Self.signal(Self.tones))
        var dry = SignalRun(Self.signal(Self.tones))
        var cold = SignalRun(Self.signal(Self.tones, silentBefore: 16 * 512))
        defer { for ring in [run.ring, match.ring, dry.ring, cold.ring] { ring.deallocate() } }
        run.ring.setMix([Self.track("t1")], cascades: matched)
        match.ring.setMix([Self.track("t1")], cascades: matched)
        dry.ring.setMix([Self.track("t1")])
        cold.ring.setMix([Self.track("t1")], cascades: matched)
        let all = { (blocks: Int) in
            run.run(blocks)
            match.run(blocks)
            dry.run(blocks)
            cold.run(blocks)
        }
        all(8)
        run.ring.setMix([Self.track("t1")])
        all(8)
        Self.expectCrossfade(run, old: match, new: dry, dry: dry, change: 8, "bypass")
        run.ring.setMix([Self.track("t1")], cascades: matched)
        all(4)
        Self.expectCrossfade(run, old: dry, new: cold, dry: dry, change: 16, "un-bypass")
    }

    /// C7 e: a matched track plays and leaves the mix, and a new matched track takes its index.
    /// The frames from the leave on equal within 1e-6 those of a ring where the new track takes
    /// an index that no track used: no ring-out of the old voice, and the same crossfade from dry.
    @Test func aNewTrackAtAReusedIndexStartsFromAZeroState() throws {
        let matched: [TrackID: MatchCascade] = ["t1": try Self.cascade(), "t2": try Self.cascade(amount: 100)]
        var reused = SignalRun(Self.signal(Self.tones))
        var fresh = SignalRun(Self.signal(Self.tones))
        defer {
            reused.ring.deallocate()
            fresh.ring.deallocate()
        }
        reused.ring.setMix([Self.track("t1")], cascades: matched)
        reused.run(8)
        reused.ring.setMix([])
        fresh.run(8)
        reused.run(4)
        fresh.run(4)
        reused.ring.setMix([Self.track("t2")], cascades: matched)
        fresh.ring.setMix([Self.track("t2")], cascades: matched)
        reused.run(4)
        fresh.run(4)
        // From any ring delay under 1024 frames, the played frames from here on come from pushes
        // after the leave.
        let from = 10 * 512
        let difference = zip(reused.played.left[from...], fresh.played.left[from...]).map { abs($0 - $1) }.max()!
        let loudest = fresh.played.left[from...].map(abs).max()!
        #expect(loudest > 0.01, "C7 e: the new track plays (\(loudest))")
        #expect(difference <= 1e-6, "C7 e: the new track at a reused index plays \(difference) off a fresh index")
    }

    /// C20 b: a matched track is muted and unmuted. Its cascade runs on during the mute, so after
    /// the unmute it plays each frame within 1e-6 of a matched track that was never muted.
    @Test func aMutedMatchedTrackKeepsItsCascade() throws {
        let matched: [TrackID: MatchCascade] = ["t1": try Self.cascade()]
        var run = SignalRun(Self.signal(Self.tones))
        var never = SignalRun(Self.signal(Self.tones))
        defer {
            run.ring.deallocate()
            never.ring.deallocate()
        }
        run.ring.setMix([Self.track("t1")], cascades: matched)
        never.ring.setMix([Self.track("t1")], cascades: matched)
        run.run(8)
        run.ring.setMix([Self.track("t1", 0)], cascades: matched)
        run.run(6)
        run.ring.setMix([Self.track("t1")], cascades: matched)
        run.run(6)
        never.run(20)
        let after = run.played.left.count - 1024
        let difference = zip(run.played.left[after...], never.played.left[after...]).map { abs($0 - $1) }.max()!
        #expect(difference <= 1e-6, "C20 b: after the unmute the track plays \(difference) off a cascade with no mute")
    }

    /// C20 b: a matched stereo track plays a sine on its right channel only, goes mono on the
    /// silent left channel, and then stereo again with silence on both channels. The right chain
    /// plays no ring-out of the sine from before the mono period: the right channel is 0.
    @Test func aMonoPeriodLeavesNoOldAudioInTheRightChain() throws {
        let cascade: [TrackID: MatchCascade] = ["t1": try Self.cascade()]
        let frames = 10 * 512
        let sine = (0..<frames).map { $0 < 1024 ? Float(0.25 * sin(2 * Double.pi * 110 * Double($0) / 48_000)) : 0 }
        var run = SignalRun(DeviceSignal(channels: [[Float](repeating: 0, count: frames), sine], layout: [1, 1]))
        defer { run.ring.deallocate() }
        let stereo = ListenTrack(id: "t1", channels: .stereo(1, 2), gain: 1)
        run.ring.setMix([stereo], cascades: cascade)
        run.run(2)
        run.ring.setMix([Self.track("t1")], cascades: cascade)
        run.run(2)
        run.ring.setMix([stereo], cascades: cascade)
        run.run(6)
        let loudest = run.played.right.map(abs).max()!
        let after = run.played.right.count - 1024
        let ringOut = run.played.right[after...].map(abs).max()!
        #expect(loudest > 0.01, "control: the right chain plays the sine (\(loudest))")
        #expect(ringOut == 0, "C20 b: the right channel plays \(ringOut) of old audio after the mono period")
    }
}
