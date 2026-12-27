import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// `Studio.importSession` (decision 0075, C12): one undo step that keeps the copied WAVs, the
/// busy refusal under a pending take, and the yield to a take in another studio.
@MainActor
struct StudioSessionImportTests {
    let target: MixPackage
    let source: MixPackage

    init() throws {
        target = try MixPackage(name: "Host")
        try target.addFile("take1-mic", channels: [sine(seconds: 1, rate: 48_000)])
        try target.addTrack("t1", clip: "A", file: "take1-mic", start: 0, offset: 0, length: 48_000)
        try target.session.write(to: target.url)
        source = try SessionImportTests.package("Guest")
        try source.addFile("take1-mic", channels: [sine(seconds: 2, rate: 48_000)])
        try source.addTrack("g1", clip: "G", file: "take1-mic", start: 24_000, offset: 0, length: 48_000)
        try source.session.write(to: source.url)
    }

    func open(step: ChunkSeam = ChunkSeam()) async throws -> Studio {
        let studio = try await Studio.open(target.url)
        studio.environment = .test(TestHAL([]))
        studio.environment.importStep = { step.step() }
        return studio
    }

    func names() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: target.url.appending(path: clipsFolderName).path)) ?? [])
            .sorted()
    }

    /// The import is one undo entry named for the Undo title; Undo removes the track and keeps
    /// the WAV, and Redo copies nothing.
    @Test func aSessionImportIsOneUndoStep() async throws {
        let studio = try await open()

        let imported = try await studio.importSession(source.url, markers: false) { _ in }

        let track = try #require(imported.tracks.first)
        #expect(studio.session.tracks.map(\.name) == ["t1", "g1"] && studio.session.tracks.last?.id == track)
        #expect(studio.session.track(track)?.clips.map(\.start) == [24_000])
        let saved = try Session(contentsOf: target.url)
        #expect(saved == studio.session, "session.xml has the import")
        #expect(names() == ["take1-mic 2.wav", "take1-mic.wav"], "\(names())")
        #expect(studio.undoName == .importSession && studio.undoAgent == nil)
        try studio.undo()
        #expect(studio.session.tracks.count == 1 && !studio.canUndo, "one undo step removes the new track")
        #expect(studio.redoName == .importSession && studio.undoName == nil)
        #expect(names() == ["take1-mic 2.wav", "take1-mic.wav"], "the WAV stays after Undo")
        try studio.redo()
        #expect(studio.session == saved, "Redo brings the import back")
        #expect(names() == ["take1-mic 2.wav", "take1-mic.wav"], "Redo copies nothing")
        try studio.edit(ripple: false) { session throws(SessionError) in try session.renameTrack("t1", to: "Host") }
        #expect(studio.undoName == nil, "a later edit has the plain title")
        await studio.settle()
    }
}
