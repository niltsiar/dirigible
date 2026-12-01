import CoreAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Pushes a constant input through a playing listen ring at 48 kHz, one push and one pull of
/// `block` frames at a time: 0.5 on device channel 1 and 0.25 on channel 2, or `signal`.
struct MixRun {
    let ring: ListenRing
    let block: Int
    let signal: DeviceSignal
    var played = Played()

    init(block: Int = 512, signal: DeviceSignal? = nil) {
        self.block = block
        self.signal =
            signal
            ?? DeviceSignal(
                channels: [[Float](repeating: 0.5, count: block), [Float](repeating: 0.25, count: block)],
                layout: [1, 1])
        ring = ListenRing(rate: 48_000, inputBlock: block, pull: block)
        ring.storeSpeakers(false, ticket: 1)
    }

    mutating func run(_ blocks: Int) {
        for _ in 0..<blocks {
            withPaddedList(signal, 0..<block) { ring.push($0) }
            played.pull(ring, frames: block)
        }
    }

    /// The last left and right frame: the level after a ramp.
    var level: (left: Float, right: Float) { (played.left.last ?? -1, played.right.last ?? -1) }

    /// The left frames from the last frame before the next `run`.
    func left(from count: Int) -> [Float] { Array(played.left[(count - 1)...]) }
}

/// The largest difference of two adjacent frames.
func largestStep(_ frames: [Float]) -> Float { zip(frames, frames.dropFirst()).map { abs($1 - $0) }.max() ?? 0 }

/// The bytes of each buffer header and each declared buffer of `list`.
func listBytes(_ list: UnsafePointer<AudioBufferList>) -> [UInt8] {
    UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list)).flatMap { buffer in
        withUnsafeBytes(of: buffer) { Array($0) }
            + Array(UnsafeRawBufferPointer(start: buffer.mData, count: Int(buffer.mDataByteSize)))
    }
}

/// C1, C3, C6, C9, and C17 of run record-monitor-fader: the gain of each listened track in the
/// listen push. The ramp lasts 5 ms: 240 frames at 48 kHz.
struct ListenRingMixTests {
    static let minus6 = Float(pow(10, -6.0 / 20))
    static let minus12 = Float(pow(10, -12.0 / 20))

    static func track(_ id: TrackID, _ channels: Route.Channels, _ gain: Float = 1) -> ListenTrack {
        ListenTrack(id: id, channels: channels, gain: gain)
    }

    /// Tracks t1 to t8, mono on device channels 1 to 8.
    static func eightTracks(_ gain: Float) -> [ListenTrack] {
        (1...8).map { track(TrackID("t\($0)"), .mono($0), gain) }
    }

    @Test func twoTracksOfOneDeviceKeepTheirOwnGains() {
        let cases: [(t1: Float, t2: Float, level: Float)] = [(Self.minus6, 0, 0.2506), (1, Self.minus6, 0.6253)]
        for (t1, t2, expected) in cases {
            var run = MixRun()
            defer { run.ring.deallocate() }
            run.ring.setMix([Self.track("t1", .mono(1), t1), Self.track("t2", .mono(2), t2)])
            run.run(8)
            let (left, right) = run.level
            #expect(
                abs(left - expected) < 1e-4 && abs(right - expected) < 1e-4,
                "C6: t1 at \(t1) and t2 at \(t2) play \(left), \(right), not \(expected)")
        }
    }

    @Test func twoTracksOnOneChannelSum() {
        var run = MixRun()
        defer { run.ring.deallocate() }
        run.ring.setMix([Self.track("t1", .mono(1)), Self.track("t2", .mono(1))])
        run.run(8)
        let (left, right) = run.level
        #expect(abs(left - 1) < 1e-4 && abs(right - 1) < 1e-4, "C6: each track adds channel 1: \(left), \(right)")
    }

    @Test func aTrackPlaysAtItsGain() {
        let cases: [(gain: Float, level: Float)] = [(Self.minus6, 0.2506), (1, 0.5)]
        for (gain, expected) in cases {
            var run = MixRun()
            defer { run.ring.deallocate() }
            run.ring.setMix([Self.track("t1", .mono(1), gain)])
            run.run(8)
            let (left, right) = run.level
            #expect(
                abs(left - expected) < 1e-4 && abs(right - expected) < 1e-4,
                "C1: a gain of \(gain) plays \(left), \(right), not \(expected)")
        }
    }

    /// Code gate 1 item 1: a stereo track at +20 dB on a full-scale input plays at full scale in
    /// each channel, never above.
    @Test func theSumStaysWithinFullScale() {
        let signal = DeviceSignal(
            channels: [[Float](repeating: 1, count: 512), [Float](repeating: -1, count: 512)], layout: [1, 1])
        var run = MixRun(signal: signal)
        defer { run.ring.deallocate() }
        run.ring.setMix([Self.track("t1", .stereo(1, 2), 10)])
        run.run(8)
        let peak = (run.played.left + run.played.right).map(abs).max() ?? 0
        #expect(peak <= 1, "C1: the monitor plays a peak of \(peak), over full scale")
        #expect(run.level.left == 1 && run.level.right == -1, "C1: +20 dB plays \(run.level), not (1, -1)")
    }

    /// The change of t1 from 0 dB to -12 dB, and to a mute, with pushes of `block` frames: the
    /// level moves linearly over 240 frames, and frame 240 after the change is at the new level.
    func expectRamps(block: Int) {
        let changes: [(gain: Float, level: Float)] = [(Self.minus12, 0.12559432), (0, 0)]
        for (gain, level) in changes {
            var run = MixRun(block: block)
            defer { run.ring.deallocate() }
            run.ring.setMix([Self.track("t1", .mono(1))])
            run.run(4096 / block)
            let before = run.played.left.count
            run.ring.setMix([Self.track("t1", .mono(1), gain)])
            run.run(2048 / block)
            let frames = run.left(from: before)
            let bound = (0.5 - level) / 240 + 1e-6
            #expect(largestStep(frames) <= bound, "C3: a step of \(largestStep(frames)) over \(bound) at \(block)")
            guard let first = frames.firstIndex(where: { abs($0 - 0.5) > 1e-6 }) else {
                Issue.record("C3: the change to \(gain) never reached the output at \(block)")
                continue
            }
            let at240 = frames[first - 1 + 240]
            #expect(abs(at240 - level) < 1e-6, "C3: frame 240 after the change is \(at240), not \(level) at \(block)")
            #expect(abs(frames[first - 1 + 239] - level) > 1e-6, "C3: the ramp ends before frame 240 at \(block)")
        }
    }

    @Test func aGainChangeRampsOverFiveMilliseconds() { expectRamps(block: 512) }

    @Test func theRampLengthDoesNotDependOnThePushSize() { expectRamps(block: 128) }

    /// t2 joins at 0 dB and ramps in from 0. Then t3 replaces t2 on the index that t2 freed, and
    /// ramps in from 0, not from the applied gain of t2.
    @Test func aNewTrackRampsInFromSilence() {
        var run = MixRun()
        defer { run.ring.deallocate() }
        run.ring.setMix([Self.track("t1", .mono(1))])
        run.run(8)
        let joins: [(second: TrackID, removed: String)] = [("t2", "none"), ("t3", "t2")]
        for (second, removed) in joins {
            let before = run.played.left.count
            run.ring.setMix([Self.track("t1", .mono(1)), Self.track(second, .mono(2))])
            run.run(4)
            let frames = run.left(from: before)
            guard let first = frames.firstIndex(where: { abs($0 - frames[0]) > 1e-6 }) else {
                Issue.record("C3: \(second) never reached the output (removed: \(removed))")
                continue
            }
            let start = frames[first]
            #expect(abs(start - (0.5 + 0.25 / 240)) < 1e-6, "C3: \(second) starts at \(start), not from 0")
            let at240 = frames[first - 1 + 240]
            #expect(abs(at240 - 0.75) < 1e-6, "C3: frame 240 after \(second) joins is \(at240), not 0.75")
            #expect(largestStep(Array(frames[first...])) <= 0.25 / 240 + 1e-6, "C3: \(second) ramps in with no step")
        }
    }

    /// One pushed list, with a track at -12 dB and a muted track in the mix, has the same bytes
    /// before and after the push, and the ring gets the scaled frames of that push. With a match on
    /// both tracks, the ring gets the scaled frames of the cascade (C7, C17).
    @Test(arguments: [false, true]) func thePushLeavesTheInputBufferUntouched(matched: Bool) throws {
        let ring = MixRun().ring
        defer { ring.deallocate() }
        let cascade = MatchCascade(gains: try MatchCorpus.gains(MatchCorpus.p7Older, amount: 75), sampleRate: 48_000)
        ring.setMix(
            [Self.track("t1", .mono(1), Self.minus12), Self.track("t2", .mono(2), 0)],
            cascades: matched ? ["t1": cascade, "t2": cascade] : [:])
        let signal = DeviceSignal.sines(seconds: 0.1, layout: [1, 1])
        withPaddedList(signal, 0..<512) { ring.push($0) }
        let (before, after) = withPaddedList(signal, 512..<1024) { list in
            let before = listBytes(list)
            ring.push(list)
            return (before, listBytes(list))
        }
        let untouched = before == after
        #expect(untouched, "C17: the push never writes the input buffer list")
        withPaddedList(signal, 1024..<1536) { ring.push($0) }
        var played = Played()
        played.pull(ring, frames: 512)
        var input = signal.channels[0][0..<1536].map(Double.init)
        var right: [Double]? = nil
        if matched { CascadeRun(cascade).run(&input, &right, chunk: 512) }
        // The prime skips 416 frames, so pulled frame 96 is the first frame of the second push.
        let scaled = (96..<512).allSatisfy { abs(played.left[$0] - Float(input[416 + $0]) * Self.minus12) < 1e-6 }
        #expect(scaled, "C17: the ring has the frames of the push at -12 dB")
    }

    /// t1 is muted, then leaves the mix: t2 keeps its index and its applied gain, so it plays on
    /// with no step.
    @Test func aRemovedTrackLeavesTheOthersWithoutAStep() {
        var run = MixRun()
        defer { run.ring.deallocate() }
        run.ring.setMix([Self.track("t1", .mono(1)), Self.track("t2", .mono(2), Self.minus6)])
        run.run(8)
        run.ring.setMix([Self.track("t1", .mono(1), 0), Self.track("t2", .mono(2), Self.minus6)])
        run.run(8)
        let before = run.played.left.count
        run.ring.setMix([Self.track("t2", .mono(2), Self.minus6)])
        run.run(8)
        let frames = run.left(from: before)
        #expect(largestStep(frames) <= 1e-6, "C17: t2 steps by \(largestStep(frames)) when t1 leaves")
        #expect(abs(run.level.left - 0.1253) < 1e-4, "C17: t2 plays at \(run.level.left), not 0.1253")
    }

    /// One thread writes mixes while another pushes and pulls. `scripts/sanitize.sh thread` runs
    /// it: an exchange with no acquire on one side is a reported data race. After the last mix,
    /// the push plays its level: 8 tracks of 0.0625 at 0.25.
    @Test func aMixChangeRacingThePushIsHandedOver() {
        let signal = DeviceSignal(
            channels: Array(repeating: [Float](repeating: 0.0625, count: 512), count: 8), layout: [8])
        var run = MixRun(signal: signal)
        defer { run.ring.deallocate() }
        let ring = run.ring
        DispatchQueue.concurrentPerform(iterations: 2) { worker in
            if worker == 0 {
                for change in 0..<2000 { ring.setMix(Self.eightTracks(change % 2 == 0 ? 1 : 0.5)) }
                ring.setMix(Self.eightTracks(0.25))
            } else {
                var played = Played()
                for _ in 0..<2000 {
                    withPaddedList(signal, 0..<512) { ring.push($0) }
                    played.left = []
                    played.right = []
                    played.pull(ring, frames: 512)
                }
            }
        }
        run.run(8)
        #expect(abs(run.level.left - 0.125) < 1e-4, "C9: the last mix plays \(run.level.left), not 0.125")
    }
}
