import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// VoiceOver says each fault of a track once each time that it comes (run first-episode, C7). Only
/// the test writes `liveTracks`: no monitor and no take runs.
extension MonitorWindowTests {
    /// Each fault, with the key of its text and the names that the text has.
    private static let faults: [(state: LiveTrack.State, key: String, names: [String])] = [
        (.deviceLost, "announce.track.device.lost", ["Guest"]),
        (.retryStopped, "track.state.retry.stopped", []),
        (.waitingForApp, "announce.track.waiting", ["Guest", "Zoom"]),
        (.noSound, "track.state.no.sound", ["Zoom"]),
        (.noAccess, "track.state.no.access", ["Zoom"]),
        (.notStarted, "announce.track.not.started", ["Guest"]),
        (.writeFailed, "announce.track.write.failed", ["Guest"]),
        (.noSignal, "announce.track.no.signal", ["Guest"]),
    ]

    /// Sets the state of `track`, and waits for the chrome turn that shows it.
    private func set(
        _ state: LiveTrack.State, peak: Float = 0, hasInput: Bool = false, of track: TrackID, in window: SessionWindow,
        _ studio: Studio
    ) async {
        studio.liveTracks[track] = LiveTrack(state: state, droppedFrames: 0, peak: peak, hasInput: hasInput)
        let fault = state == .recording || state == .monitoring ? nil : state
        await until("the chrome does not follow \(state)") { window.shown.faults[track] == fault }
    }

    @Test func eachTrackFaultIsAnnouncedOnce() async throws {
        let (window, studio) = try await appWindow(OSAllocatedUnfairLock(initialState: 0))
        let announced = Announced()
        try #require(window.chrome).announce = { text, _ in announced.texts.append(text) }
        let table = try stringsTable("en")

        for (state, key, names) in Self.faults {
            announced.texts = []
            await set(state, of: "guest", in: window, studio)
            await set(.recording, of: "guest", in: window, studio)
            await set(state, of: "guest", in: window, studio)
            await set(.monitoring, of: "guest", in: window, studio)
            #expect(announced.texts == [key], "\(state)")
            let text = trackFaultText(state, track: "Guest", source: "Zoom") { table[$0.rawValue] ?? "" }
            #expect(["Guest", "Zoom"].filter { text?.contains($0) == true } == names, "\(state): \(text ?? "nil")")
        }

        // Only a record makes the next loss a new one, not a state with no input.
        announced.texts = []
        await set(.deviceLost, hasInput: true, of: "host", in: window, studio)
        await set(.recording, of: "host", in: window, studio)
        await set(.deviceLost, of: "host", in: window, studio)
        #expect(announced.texts.count == 1, "an attach with no record is the same loss")
        await set(.recording, of: "host", in: window, studio)
        await set(.deviceLost, hasInput: true, of: "host", in: window, studio)
        #expect(announced.texts.count == 2, "a loss after a record of zeros is a new one")

        // Two tracks fail at one time. The next announcement can cut off the last one.
        await set(.recording, hasInput: true, of: "host", in: window, studio)
        announced.texts = []
        studio.liveTracks.merge([
            "host": LiveTrack(state: .deviceLost, droppedFrames: 0, peak: 0, hasInput: true),
            "guest": LiveTrack(state: .notStarted, droppedFrames: 0, peak: 0, hasInput: true),
        ]) { $1 }
        await until("the chrome does not show the two faults") { window.shown.faults.count == 2 }
        #expect(announced.texts == ["announce.track.device.lost announce.track.not.started"])

        // A replug of a microphone with no signal. The come back starts its check again.
        announced.texts = []
        for state in [LiveTrack.State.noSignal, .deviceLost, .recording, .noSignal] {
            await set(state, hasInput: true, of: "host", in: window, studio)
        }
        let texts = ["announce.track.no.signal", "announce.track.device.lost", "announce.track.no.signal"]
        #expect(announced.texts == texts, "a warning after a loss is a new one")

        // Another input, which is dead too: silence would sound like a repair.
        announced.texts = []
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setRoute(Route.device(uid: "duo", channels: .mono(2)), track: "host")
        }
        await set(.recording, of: "host", in: window, studio)
        await set(.noSignal, hasInput: true, of: "host", in: window, studio)
        #expect(announced.texts == ["announce.track.no.signal"], "the warning of another input is a new one")
        await window.close()
    }

    /// The writer opens a file again 1 s after each write error, and it reports a recording track.
    @Test func aWriteErrorIsSaidOnceInATake() async throws {
        let (window, studio) = try await appWindow(OSAllocatedUnfairLock(initialState: 0))
        let announced = Announced()
        try #require(window.chrome).announce = { text, _ in announced.texts.append(text) }

        await set(.writeFailed, hasInput: true, of: "host", in: window, studio)
        await set(.recording, peak: 0.5, hasInput: true, of: "host", in: window, studio)
        await set(.writeFailed, hasInput: true, of: "host", in: window, studio)
        #expect(announced.texts == ["announce.track.write.failed"])
        await set(.deviceLost, hasInput: true, of: "host", in: window, studio)
        await set(.recording, peak: 0.5, hasInput: true, of: "host", in: window, studio)
        await set(.writeFailed, hasInput: true, of: "host", in: window, studio)
        #expect(announced.texts == ["announce.track.write.failed", "announce.track.device.lost"])

        // A disk that fails again and again, with a microphone that has no signal.
        announced.texts = []
        for state in [LiveTrack.State.noSignal, .writeFailed, .noSignal, .writeFailed] {
            await set(state, hasInput: true, of: "guest", in: window, studio)
        }
        #expect(announced.texts == ["announce.track.no.signal", "announce.track.write.failed"])
        await window.close()
    }
}
