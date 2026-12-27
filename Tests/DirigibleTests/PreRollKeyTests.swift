import AppKit
import DirigibleCore
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Criterion P11 (run 2026-10-28-pre-roll): Record > Record with Pre-roll has the key P, a plain
/// key. One case for each start state: the key goes to text first, as the other plain keys do.
@Suite(.serialized) @MainActor struct PreRollKeyTests {
    let folder: TemporaryFolder
    let preferences = TemporaryDefaults()
    var defaults: UserDefaults { preferences.defaults }
    let app: AppDelegate
    let hal = CountingHAL()

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
        app = AppDelegate(recordings: nil, defaults: preferences.defaults)
    }

    func event(repeated: Bool = false, in window: NSWindow? = nil) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window?.windowNumber ?? 0,
            context: nil, characters: "p", charactersIgnoringModifiers: "p", isARepeat: repeated, keyCode: 35)!
    }

    /// A window of a 6 s package with track `t1` on the fake device, armed.
    func open(audio: Bool = false) async throws -> (SessionWindow, Studio, NSWindow) {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 6, audio: audio, device: "duo")
        let (model, studio, window, _) = try await openLanes(app, package)
        studio.environment = hal.environment
        model.armed = ["t1"]
        window.makeFirstResponder(nil)
        return (model, studio, window)
    }

    func end(_ model: SessionWindow, _ studio: Studio) async {
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
        await model.close()
    }

    /// Idle with an armed track: the take starts at the playhead with the pre-roll of the preference.
    @Test func pStartsAPreRollTake() async throws {
        defaults.set(2, forKey: AppDelegate.preRollKey)
        let app = AppDelegate(recordings: nil, defaults: defaults)
        let (model, studio, window, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 1, seconds: 6, device: "duo"))
        studio.environment = hal.environment
        model.armed = ["t1"]
        window.makeFirstResponder(nil)
        await studio.perform(.seek(.frame(240_000)))

        app.recordPreRoll(event: event(in: window), in: window)

        await until("the take starts") { studio.transport == .recording(take: 1) }
        let recording = try #require(studio.session.recording)
        #expect(recording.isPreRoll && recording.playheadFrame == 240_000 && recording.armedTracks == ["t1"])
        let start = try #require(await studio.play.player?.reading().realStart)
        let lead = Double(recording.takeStartHostTimeNanos - start) / 1e9
        #expect((2.0..<2.2).contains(lead), "the pre-roll was \(lead) s, not the 2 s of the preference")
        await end(model, studio)
    }

    /// Negative control: a focused text field gets "p", and no take starts.
    @Test func pInATextFieldTypesAndStartsNoTake() async throws {
        let (model, studio, window) = try await open()
        let editor = try await focusName(in: window)

        app.recordPreRoll(event: event(in: window), in: window)

        #expect(editor.string == "p", "the field got \(editor.string)")
        try await Task.sleep(for: .milliseconds(100))
        #expect(studio.transport == .idle)
        await model.close()
    }
}
