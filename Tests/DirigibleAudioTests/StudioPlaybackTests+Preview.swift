import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Track fader C6: a fader drag previews its gain in the Player with no edit and no autosave.
extension StudioPlaybackTests {
    /// The gain of t1 in the mix of the running feed.
    func playedGain(_ studio: Studio) async -> Double? {
        await studio.play.player?.session.track("t1")?.gain.dB
    }

    /// Waits until the played gain of t1 is `dB`. It fails at the hang bound.
    func untilPlayed(_ studio: Studio, _ dB: Double, _ message: String) async {
        await untilHolds(message, helper: "untilPlayed") { await playedGain(studio) == dB }
    }
}
