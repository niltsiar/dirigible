import Foundation
import Testing

@testable import DirigibleCore

/// The stored value of a track noise gate (decision 0088, criterion C1): each range end is a value
/// and the next step is refused, a new track has `off`, a bypass of `off` is `off`, and a change of
/// an `off` noise gate starts from the standard value.
struct TrackNoiseGateTests {
    /// C1: thresholds -80 and -20 and ranges 1 and 20 are values; -81, -19, 0, and 21 are not.
    @Test func aValueOutOfRangeIsRefused() throws {
        for (threshold, range) in [(-80, 20), (-20, 20), (-55, 1), (-55, 20)] {
            let gate = try #require(TrackNoiseGate.off.changed(threshold: threshold, range: range))
            #expect(gate.value?.threshold == threshold && gate.value?.range == range, "\(threshold) dBFS, \(range) dB")
        }
        for (threshold, range) in [(-81, 20), (-19, 20), (-55, 0), (-55, 21)] {
            #expect(TrackNoiseGate.off.changed(threshold: threshold, range: range) == nil, "\(threshold), \(range)")
            #expect(NoiseGate(threshold: threshold, range: range) == nil, "\(threshold) dBFS, \(range) dB")
        }
    }

    /// C1: a new track has `off`: no value and no bypass.
    @Test func aNewTrackHasNoNoiseGate() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("a", name: "Host", layout: .mono)
        let gate = try #require(session.track("a")?.noiseGate)
        #expect(gate == .off)
        #expect(gate.value == nil && !gate.isBypassed && gate.played == nil)
    }

    /// C1: a bypass of `off` is `off`; a bypassed value keeps the value and plays none.
    @Test func aBypassOfOffIsOff() throws {
        #expect(TrackNoiseGate(nil, isBypassed: true) == .off)
        let bypassed = TrackNoiseGate(.standard, isBypassed: true)
        #expect(bypassed.value == .standard && bypassed.isBypassed && bypassed.played == nil)
        #expect(bypassed != TrackNoiseGate(.standard))
    }

    /// C1: a change of `off` with no value gives `NoiseGate.standard` (-55 dBFS, 20 dB); a change of
    /// one value keeps the other value and the bypass.
    @Test func turningOnWithNoValueGivesTheStandard() throws {
        let on = try #require(TrackNoiseGate.off.changed())
        #expect(on == TrackNoiseGate(.standard))
        #expect(on.value?.threshold == -55 && on.value?.range == 20)
        let bypassed = try #require(
            TrackNoiseGate(NoiseGate(threshold: -60, range: 12), isBypassed: true).changed(threshold: -50))
        #expect(bypassed.value == NoiseGate(threshold: -50, range: 12) && bypassed.isBypassed)
    }
}
