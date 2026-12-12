import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C8 (decision 0083 D4): a change of the EQ of a heard track crossfades the next chunk; the same
/// change on a muted track, and an EQ on a track that only one session has, step.
extension PlayerTests {
    /// `session` with `eq` on `track`.
    func with(_ eq: TrackEQ, _ session: Session, on track: TrackID = "t1") -> Session {
        var session = session
        for index in session.tracks.indices where session.tracks[index].id == track { session.tracks[index].eq = eq }
        return session
    }

    /// The Voice preset with one value changed: the mid gain, the high-pass, or the bypass.
    func voiceChanges() throws -> [(String, TrackEQ)] {
        let voice = TrackEQ.Preset.voice.eq
        let (pass, low, high) = (voice.highPass, voice.low, voice.high)
        let mid = try TrackEQ.Peak(hertz: voice.mid.hertz, gain: #require(TrackEQ.Gain(tenths: 21)), q: voice.mid.q)
        return [
            ("a band value", try TrackEQ(highPass: pass, low: low, mid: mid, high: high)),
            ("the high-pass", try TrackEQ(highPass: nil, low: low, mid: voice.mid, high: high)),
            ("the bypass", try TrackEQ(highPass: pass, low: low, mid: voice.mid, high: high, isBypassed: true)),
        ]
    }

    @Test func eqChangeCrossfades() throws {
        let old = with(TrackEQ.Preset.voice.eq, package.session)
        #expect(Player.mixChanged(from: package.session, to: old), "a new EQ")
        #expect(Player.mixChanged(from: old, to: package.session), "a removed EQ")
        for (name, eq) in try voiceChanges() {
            #expect(Player.mixChanged(from: old, to: with(eq, old)), "\(name)")
        }
        #expect(!Player.mixChanged(from: old, to: old))
    }

    @Test func mutedTrackEQSteps() throws {
        var muted = package.session
        try muted.setMuted(true, tracks: ["t1"])
        let old = with(TrackEQ.Preset.voice.eq, muted)
        #expect(!Player.mixChanged(from: muted, to: old), "a new EQ on a muted track")
        for (name, eq) in try voiceChanges() {
            #expect(!Player.mixChanged(from: old, to: with(eq, old)), "\(name) on a muted track")
        }
    }

    @Test func eqOnATrackOfOneSessionSteps() throws {
        var new = package.session
        try new.addTrack("t2", name: "t2", layout: .mono)
        #expect(!Player.mixChanged(from: package.session, to: with(TrackEQ.Preset.voice.eq, new, on: "t2")))
    }
}
