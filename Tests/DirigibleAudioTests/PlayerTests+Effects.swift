import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// A change of the EQ (decision 0083 D4), the de-ess (0086), the compressor (0084 D4), or the noise
/// gate (0088) of a heard track crossfades the next chunk; the same change on a muted track, and an
/// EQ on a track that only one session has, step.
extension PlayerTests {
    /// Sets the effect at `path` of `t1` to `start`, then changes it to each value of `changes`.
    func expectCrossfades<Effect>(
        _ path: WritableKeyPath<Track, Effect>, from start: Effect, to changes: [(String, Effect)], muted: Bool
    ) throws {
        var session = package.session
        try session.setMuted(muted, tracks: ["t1"])
        var old = session
        old.tracks[0][keyPath: path] = start
        #expect(Player.mixChanged(from: session, to: old) == !muted, "a new effect")
        #expect(Player.mixChanged(from: old, to: session) == !muted, "a removed effect")
        #expect(!Player.mixChanged(from: old, to: old), "no change")
        for (name, effect) in changes {
            var new = old
            new.tracks[0][keyPath: path] = effect
            #expect(Player.mixChanged(from: old, to: new) == !muted, "\(name)")
        }
    }

    @Test(arguments: [false, true]) func eqChangeCrossfades(muted: Bool) throws {
        let voice = TrackEQ.Preset.voice.eq
        let (pass, low, high) = (voice.highPass, voice.low, voice.high)
        let mid = try TrackEQ.Peak(hertz: voice.mid.hertz, gain: #require(TrackEQ.Gain(tenths: 21)), q: voice.mid.q)
        let changes: [(String, TrackEQ)] = [
            ("a band value", try TrackEQ(highPass: pass, low: low, mid: mid, high: high)),
            ("the high-pass", try TrackEQ(highPass: nil, low: low, mid: voice.mid, high: high)),
            ("the bypass", try TrackEQ(highPass: pass, low: low, mid: voice.mid, high: high, isBypassed: true)),
        ]
        try expectCrossfades(\.eq, from: voice, to: changes, muted: muted)
    }

    @Test(arguments: [false, true]) func deessChangeCrossfades(muted: Bool) throws {
        let standard = TrackDeEss(.standard)
        let changes: [(String, TrackDeEss)] = [
            ("the cut", try #require(standard.changed(decibels: 11))),
            ("the corner", try #require(standard.changed(hertz: 6_001))),
            ("the bypass", TrackDeEss(.standard, isBypassed: true)),
            ("off", .off),
        ]
        try expectCrossfades(\.deess, from: standard, to: changes, muted: muted)
    }

    @Test(arguments: [false, true]) func compressorChangeCrossfades(muted: Bool) throws {
        let amount = try TrackCompressor.Amount(50)
        let changes: [(String, TrackCompressor)] = [
            ("the amount", TrackCompressor(amount: try TrackCompressor.Amount(51))),
            ("the bypass", TrackCompressor(amount: amount, isBypassed: true)),
            ("off", .off),
        ]
        try expectCrossfades(\.compressor, from: TrackCompressor(amount: amount), to: changes, muted: muted)
    }

    @Test(arguments: [false, true]) func noiseGateChangeCrossfades(muted: Bool) throws {
        let standard = TrackNoiseGate(.standard)
        let changes: [(String, TrackNoiseGate)] = [
            ("the threshold", try #require(standard.changed(threshold: -54))),
            ("the range", try #require(standard.changed(range: 19))),
            ("the bypass", TrackNoiseGate(.standard, isBypassed: true)),
            ("off", .off),
        ]
        try expectCrossfades(\.noiseGate, from: standard, to: changes, muted: muted)
    }

    @Test func eqOnATrackOfOneSessionSteps() throws {
        var new = package.session
        try new.addTrack("t2", name: "t2", layout: .mono)
        new.tracks[1].eq = TrackEQ.Preset.voice.eq
        #expect(!Player.mixChanged(from: package.session, to: new))
    }
}
