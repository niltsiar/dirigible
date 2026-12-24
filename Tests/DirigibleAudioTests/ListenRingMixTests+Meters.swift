import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C13 of run release-9-hardening (decision 0084 D8): the monitor gives a reduction only for a track
/// that it plays over a gain of 0. `t1` has a compressor on a loud sine, `t2` a noise gate on quiet
/// noise, and `t3` a de-ess on a 10 kHz sine, so each part cuts by over 6 dB. A ramp lasts 240 frames,
/// under one push of 512 frames.
struct ListenRingMixMetersTests {
    static func run() -> SignalRun {
        let frames = 24 * 512
        let sine = { (amplitude: Double, hertz: Double) in
            (0..<frames).map { Float(amplitude * sin(2 * Double.pi * hertz * Double($0) / 48_000)) }
        }
        let noise = MixReaderNoiseGateTests.noise(-70, frames: frames)
        return SignalRun(DeviceSignal(channels: [sine(0.45, 1_000), noise, sine(0.1, 10_000)], layout: [1, 1, 1]))
    }

    /// Gives `ring` the three tracks at `gain`, each side times its factor of `pan`.
    static func set(_ gain: Float, pan: (left: Double, right: Double)? = nil, on ring: ListenRing) throws {
        let tracks = (1...3).map { ListenTrack(id: TrackID("t\($0)"), channels: .mono($0), gain: gain, pan: pan) }
        ring.setMix(
            tracks,
            compressors: ["t1": try ListenPushTests.compressor(100), "t2": try ListenPushTests.noiseGate(-55, 20)],
            deesses: ["t3": try ListenPushTests.deess(6_000, 10)])
    }

    /// The compressor reduction of `t1`, the noise gate cut of `t2`, and the de-ess cut of `t3`.
    static func cuts(_ ring: ListenRing) -> [Float?] {
        [ring.reductions["t1"], ring.gateReductions["t2"], ring.deessReductions["t3"]]
    }

    /// C13 a: a gain of 0 from the first push gives no value.
    @Test func aTrackThatStartsSilentGivesNoReduction() throws {
        var run = Self.run()
        defer { run.ring.deallocate() }
        try Self.set(0, on: run.ring)
        run.run(20)
        let cuts = Self.cuts(run.ring)
        #expect(cuts.allSatisfy { $0 == nil }, "C13 a: a silent track gives \(cuts)")
    }

    /// C13 b: from the first push after its ramp to 0, a track gives no value. The near inputs: before
    /// the mute, and from the first push after the unmute, each value is over 6 dB.
    @Test func aMuteTakesTheReductionAway() throws {
        var run = Self.run()
        defer { run.ring.deallocate() }
        try Self.set(1, on: run.ring)
        run.run(20)
        let before = Self.cuts(run.ring)
        #expect(before.allSatisfy { $0 ?? 0 > 6 }, "control: the tracks give \(before)")

        try Self.set(0, on: run.ring)
        run.run(2)
        let muted = Self.cuts(run.ring)
        #expect(muted.allSatisfy { $0 == nil }, "C13 b: after the mute, the tracks give \(muted)")

        try Self.set(1, on: run.ring)
        run.run(1)
        let after = Self.cuts(run.ring)
        #expect(after.allSatisfy { $0 ?? 0 > 6 }, "after the unmute, the tracks give \(after)")
    }

    /// C13 c, near input: a track that plays on one side only keeps its value.
    @Test func aTrackOnOneSideKeepsItsReduction() throws {
        for pan in [(left: 1.0, right: 0.0), (left: 0.0, right: 1.0)] {
            var run = Self.run()
            defer { run.ring.deallocate() }
            try Self.set(1, pan: pan, on: run.ring)
            run.run(20)
            let cuts = Self.cuts(run.ring)
            #expect(cuts.allSatisfy { $0 ?? 0 > 6 }, "C13 c: the pan factors \(pan) give \(cuts)")
        }
    }
}
