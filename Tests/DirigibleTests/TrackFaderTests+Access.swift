import AppKit
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp

/// Code gate 1 of run track-pan, item 2: a VoiceOver value from outside the app.
extension TrackFaderTests {
    /// A value that is not finite changes nothing, as on the pan dial; a value past the travel
    /// stops at its end.
    @Test func aNotANumberAccessibilityValueKeepsTheGain() async throws {
        let (model, studio) = try await model()
        let (window, view) = fader(model, studio)
        view.slider.setAccessibilityValue(NSNumber(value: FaderScale(start: 0).position(dB: -20)))
        view.update(model: model, track: "t1", name: "T1", dB: -20, enabled: true)
        let revision = studio.sessionRevision

        for refused in [Double.nan, .infinity, -.infinity] {
            view.slider.setAccessibilityValue(NSNumber(value: refused))
            #expect(studio.session.track("t1")?.gain.dB == -20, "\(refused) keeps the gain")
        }
        #expect(studio.sessionRevision == revision, "no edit")
        view.slider.setAccessibilityValue(NSNumber(value: 1e300))
        #expect(studio.session.track("t1")?.gain.dB == FaderScale.ceiling, "1e300 is the top of the travel")
        window.close()
        await model.close()
    }
}
