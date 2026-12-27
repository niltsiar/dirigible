import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The public start (criteria 14, 15, and 24): the lookup, the microphone access, and the file
/// work run off the main actor, and a start that throws changes nothing.
@MainActor
struct StartRecordingTests {
    let folder: TemporaryFolder
    let url: URL
    var sessionXML: URL { url.appending(path: "session.xml") }
    var capture: URL { url.appending(path: "Capture") }
    let mic = usbMic

    /// Track `t1` on channel 1 of `mic`.
    init() throws {
        folder = try TemporaryFolder()
        url = try writeShow(in: folder)
    }

    func studio(_ hal: TestHAL, access: MicrophoneAccess? = nil) async throws -> Studio {
        let studio = try await Studio.open(url)
        studio.environment = .test(hal, access: access)
        return studio
    }

    // MARK: Criterion 24

    /// The lookup waits on the gate while the main actor runs the test. Control: after the
    /// stop, an edit and a new start succeed.
    @Test func theStartWaitsOffTheMainActorAndEverythingElseIsBusy() async throws {
        let hal = TestHAL([mic])
        hal.holdLookUps()
        defer { hal.releaseLookUps() }
        let studio = try await studio(hal)

        let first = Task { try await studio.startRecording(armed: ["t1"], playhead: 0) }
        await hal.lookUpHeld()
        await #expect(throws: StudioError.busy) { try await studio.startRecording(armed: ["t1"], playhead: 0) }
        #expect(throws: StudioError.busy) {
            try studio.edit(ripple: false) { session throws(SessionError) in
                try session.addTrack("t2", name: "Guest", layout: .mono)
            }
        }
        await #expect(throws: StudioError.busy) { try await studio.stopRecording() }
        hal.releaseLookUps()
        try await first.value

        #expect(studio.transport == .recording(take: 1))
        try await studio.stopRecording()
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.addTrack("t2", name: "Guest", layout: .mono)
        }
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        #expect(studio.transport == .recording(take: 2))
        try await studio.stopRecording()
    }

    // MARK: A folder that does not list

    /// The mode changes after the open, which refuses such a `Capture/`. Control: with read access
    /// again, the start gives take 2.
    @Test func aCaptureFolderThatDoesNotListRefusesTheTakeAndChangesNothing() async throws {
        let caf = capture.appending(path: "take1-1-1.caf")
        let audio = Data("the audio of take 1".utf8)
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        try audio.write(to: caf)
        let before = try Data(contentsOf: sessionXML)
        let studio = try await studio(TestHAL([mic]))
        try #require(chmod(capture.path, 0o300) == 0)
        defer { chmod(capture.path, 0o755) }

        await #expect(throws: StudioError.file(.unreadableItem("Capture", errno: EACCES))) {
            try await studio.startRecording(armed: ["t1"], playhead: 0)
        }
        #expect(studio.transport == .idle)
        #expect(try Data(contentsOf: sessionXML) == before)
        #expect(try Data(contentsOf: caf) == audio)

        try #require(chmod(capture.path, 0o755) == 0)
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        #expect(studio.transport == .recording(take: 2))
        try await studio.stopRecording()
    }

    /// The take keeps its audio in `Capture/`, so only that folder refuses a start.
    @Test func aClipsFolderThatDoesNotListStartsTheTake() async throws {
        let clips = url.appending(path: "Clips")
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        let studio = try await studio(TestHAL([mic]))
        try #require(chmod(clips.path, 0o300) == 0)
        defer { chmod(clips.path, 0o755) }

        try await studio.startRecording(armed: ["t1"], playhead: 0)

        #expect(studio.transport == .recording(take: 1))
        // The finalize opens `Clips/` to flush it.
        try #require(chmod(clips.path, 0o755) == 0)
        try await studio.stopRecording()
    }
}
