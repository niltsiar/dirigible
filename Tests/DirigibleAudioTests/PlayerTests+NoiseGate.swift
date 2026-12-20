import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C7 (decision 0088): a change of the noise gate of a heard track crossfades the next chunk; the
/// same change on a muted track steps.
extension PlayerTests {
    /// The standard noise gate with one value changed: the threshold, the range, or the bypass, or off.
    func noiseGateChanges() throws -> [(String, TrackNoiseGate)] {
        [
            ("the threshold", try #require(TrackNoiseGate(.standard).changed(threshold: -54))),
            ("the range", try #require(TrackNoiseGate(.standard).changed(range: 19))),
            ("the bypass", TrackNoiseGate(.standard, isBypassed: true)),
            ("off", .off),
        ]
    }

    func with(_ gate: TrackNoiseGate, _ session: Session) -> Session {
        MixReaderNoiseGateTests.with(gate, session, tracks: ["t1"])
    }

    @Test func noiseGateChangeCrossfades() throws {
        let old = with(TrackNoiseGate(.standard), package.session)
        let added = Player.mixChanged(from: package.session, to: old)
        #expect(added, "a new noise gate")
        for (name, gate) in try noiseGateChanges() {
            let changed = Player.mixChanged(from: old, to: with(gate, old))
            #expect(changed, "\(name)")
        }
        #expect(!Player.mixChanged(from: old, to: old))
    }

    @Test func mutedTrackNoiseGateSteps() throws {
        var muted = package.session
        try muted.setMuted(true, tracks: ["t1"])
        let old = with(TrackNoiseGate(.standard), muted)
        let added = Player.mixChanged(from: muted, to: old)
        #expect(!added, "a new noise gate on a muted track")
        for (name, gate) in try noiseGateChanges() {
            let changed = Player.mixChanged(from: old, to: with(gate, old))
            #expect(!changed, "\(name) on a muted track")
        }
    }
}
