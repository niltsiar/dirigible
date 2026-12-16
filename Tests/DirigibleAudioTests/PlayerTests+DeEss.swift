import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C7 (decision 0086): a change of the de-ess of a heard track crossfades the next chunk; the same
/// change on a muted track steps.
extension PlayerTests {
    /// The standard de-ess with one value changed: the cut, the corner, or the bypass, or off.
    func deessChanges() throws -> [(String, TrackDeEss)] {
        [
            ("the cut", try #require(TrackDeEss(.standard).changed(decibels: 11))),
            ("the corner", try #require(TrackDeEss(.standard).changed(hertz: 6_001))),
            ("the bypass", TrackDeEss(.standard, isBypassed: true)),
            ("off", .off),
        ]
    }

    func with(_ deess: TrackDeEss, _ session: Session) -> Session {
        MixReaderDeEssTests.with(deess, session, tracks: ["t1"])
    }

    @Test func deessChangeCrossfades() throws {
        let old = with(TrackDeEss(.standard), package.session)
        #expect(Player.mixChanged(from: package.session, to: old), "a new de-ess")
        for (name, deess) in try deessChanges() {
            #expect(Player.mixChanged(from: old, to: with(deess, old)), "\(name)")
        }
        #expect(!Player.mixChanged(from: old, to: old))
    }

    @Test func mutedTrackDeEssSteps() throws {
        var muted = package.session
        try muted.setMuted(true, tracks: ["t1"])
        let old = with(TrackDeEss(.standard), muted)
        #expect(!Player.mixChanged(from: muted, to: old), "a new de-ess on a muted track")
        for (name, deess) in try deessChanges() {
            #expect(!Player.mixChanged(from: old, to: with(deess, old)), "\(name) on a muted track")
        }
    }
}
