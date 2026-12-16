import Foundation
import Testing

@testable import DirigibleCore

/// The stored value of a track de-ess (decision 0086, criterion C1): each range end is a value and
/// the next step is refused, a new track has `off`, a bypass of `off` is `off`, and a change of an
/// `off` de-ess starts from the standard value.
struct TrackDeEssTests {
    /// C1: decibels 1 and 40 and hertz 2,000 and 16,000 are values; 0, 41, 1,999, and 16,001 are not.
    @Test func aValueOutOfRangeIsRefused() throws {
        for (hertz, decibels) in [(6_000, 1), (6_000, 40), (2_000, 10), (16_000, 10)] {
            let deess = try #require(TrackDeEss.off.changed(hertz: hertz, decibels: decibels))
            #expect(deess.value?.hertz == hertz && deess.value?.decibels == decibels, "\(hertz) Hz, \(decibels) dB")
        }
        for (hertz, decibels) in [(6_000, 0), (6_000, 41), (1_999, 10), (16_001, 10)] {
            #expect(TrackDeEss.off.changed(hertz: hertz, decibels: decibels) == nil, "\(hertz) Hz, \(decibels) dB")
        }
    }

    /// C1: a new track has `off`: no value and no bypass.
    @Test func aNewTrackHasNoDeEss() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("a", name: "Host", layout: .mono)
        let deess = try #require(session.track("a")?.deess)
        #expect(deess == .off)
        #expect(deess.value == nil && !deess.isBypassed && deess.played == nil)
    }

    /// C1: a bypass of `off` is `off`; a bypassed value keeps the value and plays none.
    @Test func aBypassOfOffIsOff() throws {
        #expect(TrackDeEss(nil, isBypassed: true) == .off)
        let bypassed = TrackDeEss(.standard, isBypassed: true)
        #expect(bypassed.value == .standard && bypassed.isBypassed && bypassed.played == nil)
        #expect(bypassed != TrackDeEss(.standard))
    }

    /// C1: a change of `off` with no value gives `DeEss.standard` (6,000 Hz, 10 dB); a change of one
    /// value keeps the other value and the bypass.
    @Test func turningOnWithNoValueGivesTheStandard() throws {
        let on = try #require(TrackDeEss.off.changed())
        #expect(on == TrackDeEss(.standard))
        #expect(on.value?.hertz == 6_000 && on.value?.decibels == 10)
        let bypassed = try #require(
            TrackDeEss(DeEss(hertz: 4_000, decibels: 20), isBypassed: true).changed(hertz: 5_000))
        #expect(bypassed.value == DeEss(hertz: 5_000, decibels: 20) && bypassed.isBypassed)
    }
}
