import AppKit
import DirigibleCore
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Vari-speed criteria V8 and V10 (run 2026-10-13-preroll-varispeed): Transport > Playback Speed,
/// its plain keys in each start state, and the last-speed preference, which the app owns. A play
/// at a speed is `StudioSpeedTests` (the same `Studio.changeSpeed` path).
@Suite(.serialized) @MainActor struct SpeedKeyTests {
    let folder: TemporaryFolder
    let preferences = TemporaryDefaults()
    var defaults: UserDefaults { preferences.defaults }
    let app: AppDelegate

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
        app = AppDelegate(recordings: nil, defaults: preferences.defaults)
    }

    /// A Period, ">", or "<" key-down: the characters and the key code of the layout.
    func event(
        _ characters: String, code: UInt16, shift: Bool = false, repeated: Bool = false, in window: NSWindow? = nil
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: shift ? .shift : [], timestamp: 0,
            windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: repeated, keyCode: code)!
    }

    /// The studio after the task of the menu action ran.
    func settle(_ studio: Studio, _ expected: Speed) async {
        await until("the speed is \(expected)") { studio.speed == expected }
    }

    /// V8 and V10: with no text focus Period turns on the last speed (the preference), Faster
    /// steps from it, and the window writes the new last speed to the preference.
    @Test func periodTurnsOnTheLastSpeed() async throws {
        defaults.set(1.75, forKey: AppDelegate.speedKey)
        let app = AppDelegate(recordings: nil, defaults: defaults)
        let (model, studio, window, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 1, seconds: 2))
        window.makeFirstResponder(nil)

        app.speed(.toggle, event: event(".", code: 47, in: window), in: window)
        await settle(studio, .x175)
        app.speed(.slower, event: event("<", code: 43, shift: true, in: window), in: window)
        await settle(studio, .x150)
        #expect(app.lastSpeed == .x150 && defaults.double(forKey: AppDelegate.speedKey) == 1.5)
        #expect(studio.playback == .stopped, "a speed key while stopped starts no play")
        await model.close()
    }

    /// Code gate 1 item 2: during a 1x play, ">" (a new play that awaits) and then Period at once.
    /// The preference keeps 1.25, the last speed that the user picked.
    @Test func overlappingSpeedKeysKeepTheLastPick() async throws {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 1, seconds: 2, audio: true), app: app)
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        #expect(studio.playback != .stopped)
        model.speed(.faster)
        let faster = model.transportWork
        model.speed(.toggle)
        await faster?.value
        await model.settleTransport()
        #expect(studio.speed == .one)
        #expect(app.lastSpeed == .x125, "the preference has \(app.lastSpeed), not the last pick 1.25")
        await studio.perform(.playStop)
        await model.close()
    }

    /// V8: during a take the speed keys do nothing, and the preference stays.
    @Test func aTakeIgnoresTheSpeedKeys() async throws {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 1, seconds: 2), app: app)
        studio.transport = .recording(take: 1)
        defer { studio.transport = .idle }

        model.speed(.toggle)
        model.speed(.faster)
        await model.settleTransport()

        #expect(studio.speed == .one)
        #expect(app.lastSpeed == .x150, "a refused change wrote the preference")
        await model.close()
    }
}
