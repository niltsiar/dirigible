import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Level Over Time through `Studio.levelOverTime` (the envelope ride): the
/// composition cases of a manual lift, a manual cut, and a duck dip, and the job rules.
@MainActor
struct StudioRideTests {
    /// A manual +6 dB lift on a quiet passage (fixture A) is not lifted twice. Passage at
    /// -6 dB: the heard gain at 27.5 s is 6.5 dB or less. Passage at -10 dB: the heard passage and
    /// the loud part are 1 LU or less apart. Also with a whole-clip gain of -6 dB after the lift.
    @Test(arguments: [(-6.0, 0.0), (-10.0, 0.0), (-6.0, -6.0), (-10.0, -6.0)])
    func manualLiftIsNotLiftedTwice(passage: Double, whole: Double) async throws {
        let samples = rideSpeech(seconds: 60) { (20..<35).contains($0) ? passage : 0 }
        let fixture = try await RideFixture(samples) { session in
            try session.changeGain(by: Gain(dB: 6)!, in: 960_000..<1_680_000, on: ["t1"], ramp: session.gainRamp)
            if whole != 0 {
                try session.changeGain(
                    by: Gain(dB: whole)!, in: 0..<Frames(samples.count), on: ["t1"], ramp: session.gainRamp)
            }
        }
        let report = try await fixture.ride()
        let clip = try fixture.clip()
        let gain = clip.layerGain(at: stepCentre(275)) - whole
        #expect(report.leveled == ["c1"] && !clip.ride.isEmpty, "\(report)")
        try await offMainActor {
            let (loud, quiet) = (try heardLoudness(samples, clip, 5, 15), try heardLoudness(samples, clip, 22, 33))
            let numbers = "passage \(passage), whole \(whole): heard gain \(gain), loud \(loud), passage \(quiet)"
            if passage == -6 {
                #expect(gain <= 6.5, "\(numbers)")
            } else {
                #expect(abs(loud - quiet) <= 1, "\(numbers)")
            }
        }
    }

    /// A duck dip (fixture B, music -3 +/- 3 dB, runs 20..40 s and 55..70 s) keeps its depth.
    /// In the dip the ride is at most max(0, b) + 0.1 dB, b the ride of the source alone; the
    /// envelope stays; at 5..15 s the heard music is within 0.1 dB of the ride of the source alone,
    /// with a -16 and a -5 dB duck, also with a whole-clip gain of -3 dB after the duck.
    @Test(arguments: [(-16.0, 0.0), (-5.0, 0.0), (-16.0, -3.0), (-5.0, -3.0)])
    func duckDipKeepsItsDepth(depth: Double, whole: Double) async throws {
        let samples = await Self.dipMusic()
        let defaults = DuckShape.defaults(sampleRate: 48_000)
        let shape = DuckShape(
            depth: Gain(dB: depth)!, attack: defaults.attack, release: defaults.release, threshold: defaults.threshold,
            hold: defaults.hold)
        let fixture = try await RideFixture(samples) { session in
            try session.duck(
                runs: [960_000..<1_920_000, 2_640_000..<3_360_000], shape: shape, music: ["t1"], scope: nil)
            if whole != 0 {
                try session.changeGain(
                    by: Gain(dB: whole)!, in: 0..<Frames(samples.count), on: ["t1"], ramp: session.gainRamp)
            }
        }
        let envelope = try fixture.clip().envelope
        try await fixture.ride()
        let clip = try fixture.clip()
        #expect(clip.envelope == envelope, "the ride changed the envelope")
        try await offMainActor {
            let source = try sourceRide(samples)
            let over = (205..<395).map { clip.ride.gain(at: stepCentre($0)) - max(0, source.dB[$0]) }.largestError()!
            let heard = try heardLoudness(samples, clip, 5, 15)
            let alone = heardLoudness(try heardSteps(samples) { whole + source.layer.gain(at: $0) }, 5, 15)
            let numbers = "depth \(depth), whole \(whole): dip ride - max(0, b) \(over), heard \(heard), alone \(alone)"
            #expect(over <= 0.1, "\(numbers)")
            #expect(abs(heard - alone) <= 0.1, "\(numbers)")
        }
    }

    /// The music of fixture B, made off the main actor.
    @concurrent nonisolated static func dipMusic() async -> [Float] {
        rideMusic(seconds: 90) { -3 + 3 * sin(2 * .pi * $0 / 8) }
    }
}
