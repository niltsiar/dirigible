import AppKit
import DirigibleCore
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// An archived session refuses each edit (decision 0072).
extension TrackFXPopoverTests {
    /// The test reads the sliders, the two menus, and the rule of the chain switch. The on-screen check
    /// covers the power switches.
    @Test func anArchivedSessionTurnsEachEffectControlOff() async throws {
        // An archive converts only a WAV that exists.
        let package = try await timelinePackage(in: folder.url, tracks: 2, seconds: 1, audio: true)
        let (model, studio) = try await timelineModel(package, app: app)
        try turnOnEachEffect(studio)
        let (window, host) = await hosted(model)
        func expectControls(on: Bool, _ state: String) async throws {
            await settle(window)
            let sliders = Self.views(host).compactMap { $0 as? EffectSliderView }
            try #require(sliders.count == 9, "\(state): \(sliders.count) sliders")
            let wrong = sliders.filter { $0.isEnabled != on }.compactMap { $0.accessibilityLabel() }
            #expect(wrong.isEmpty, "\(state): these sliders are \(on ? "off" : "on"): \(wrong)")
            // The Match menu is above the EQ preset menu, and a hosting view is flipped.
            let menus = Self.views(host).compactMap { $0 as? NSPopUpButton }
                .sorted { $0.convert($0.bounds, to: host).minY < $1.convert($1.bounds, to: host).minY }
            try #require(menus.count == 2, "\(state): \(menus.count) menus")
            #expect(menus[0].isEnabled, "\(state): the Match menu is off")
            #expect(menus[1].isEnabled == on, "\(state): the EQ preset menu is \(on ? "off" : "on")")
            #expect(model.canBypassFX("t1") == on, "\(state): the chain switch is \(on ? "off" : "on")")
        }
        try await expectControls(on: true, "before the archive")

        _ = try await studio.archive { _ in }
        try #require(studio.isArchived)
        try await expectControls(on: false, "archived")

        _ = try await studio.unarchive { _ in }
        try await expectControls(on: true, "after Unarchive")
        window.close()
        await model.close()
    }
}
