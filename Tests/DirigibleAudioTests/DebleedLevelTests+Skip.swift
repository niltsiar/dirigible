import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// A new debleed level on a stored level of declip and rumble renders the declip level first. A clip
/// that the debleed level then skips (decision 0087 D4) leaves no file of that render, criterion C11 of
/// run 2026-12-23-release-9-hardening.
extension DebleedLevelTests {
    /// Puts `clip`, which plays its whole take file, on a stored level of declip and rumble, from the
    /// take file frame `first` to its end. No WAV: a render reads the source.
    static func storeRepair(on clip: ClipID, from first: Frames = .zero, in session: inout Session) throws {
        let placed = try #require(session.clip(clip)?.clip)
        let both = try #require(Treatment([.declip(.standard), .rumble(.standard)]))
        let id = FileID("\(clip.rawValue) stored")
        let origin = RenderOrigin(source: placed.file, offset: 0, treatment: both, addedGain: .zero)
        try session.addFile(
            AudioFile(id: id, path: "\(id.rawValue).wav", layout: .mono, length: placed.length, origin: origin))
        try session.removeClips([clip])
        try session.place(
            Clip(id: clip, file: id, start: placed.start + first, offset: first, length: placed.length - first),
            on: "mic")
    }

    /// C11 a: the one clip starts after the end of the reference, so it meets no pair, and the pair of
    /// its take file renders. The render gives the input session and no file.
    @Test func aRenderThatSkipsItsOneClipChangesNothing() throws {
        let made = try Self.package([(Self.bleed.mic, Array(Self.bleed.reference[0..<95 * Self.rate]))])
        var session = made.fixture.session
        try Self.storeRepair(on: "take1-1-1", from: Frames(96 * Self.rate), in: &session)
        let before = try Self.contents(made.package)

        let outcome = try Self.render(["take1-1-1"], of: session, in: made.package)

        #expect(outcome.skipped == ["take1-1-1": .noPair] && outcome.clips.isEmpty)
        let sameSession = outcome.session == session
        #expect(sameSession, "the render changed the session")
        let sameFiles = try Self.contents(made.package) == before
        #expect(sameFiles && outcome.made.isEmpty, "the render left \(outcome.made.map(\.lastPathComponent))")
    }

    /// C11 b: the new declip file of the skipped clip is not in the pool, not in `made`, and not in
    /// `Clips/`. C11 c, the near input: the three new files of the clip that renders, its declip file
    /// under the bleed level too, stay in the three places, each earlier file keeps its bytes, and
    /// Restore Original Audio gives the clip its take file.
    @Test func aSkippedClipLeavesNoFileOfALowerLevel() throws {
        let made = try Self.package([
            (Self.bleed.mic, Self.bleed.reference), (Self.bleed.host, Self.bleed.reference),
        ])
        var session = made.fixture.session
        for clip in ["take1-1-1", "take2-1-1"] as [ClipID] { try Self.storeRepair(on: clip, in: &session) }
        let before = try Self.contents(made.package)

        let outcome = try Self.render(["take1-1-1", "take2-1-1"], of: session, in: made.package)

        #expect(outcome.skipped == ["take2-1-1": .noPair] && outcome.clips.map(\.clip) == ["take1-1-1"])
        let ofSkipped = outcome.session.files.values.filter { $0.origin?.source == "take2-1-1" }.map(\.id)
        #expect(ofSkipped == ["take2-1-1 stored"], "the pool holds \(ofSkipped)")
        let origins = outcome.session.origins(of: "take1-1-1")
        #expect(origins.compactMap(\.treatment.effects.first?.kind) == [.rumble, .debleed, .declip])
        let top = try #require(outcome.session.clip("take1-1-1")?.clip.file)
        let chain = Set([top] + origins.dropLast().map(\.source))
        #expect(Set(outcome.session.files.keys).subtracting(session.files.keys) == chain)
        let names = Set(chain.map { "\($0.rawValue).wav" })
        #expect(Set(outcome.made.map(\.lastPathComponent)) == names)
        let after = try Self.contents(made.package)
        let added = Set(after.keys).subtracting(before.keys).map { URL(filePath: $0).lastPathComponent }
        #expect(Set(added) == names)
        let sameFiles = after.filter { before[$0.key] != nil } == before
        #expect(sameFiles, "the render changed an earlier file")

        var restored = outcome.session
        try restored.restoreOriginals(["take1-1-1"])
        let clip = try #require(restored.clip("take1-1-1")?.clip)
        #expect(clip.file == "take1-1-1" && clip.offset == 0)
    }

    /// C11 d: two clips of one take file are 6 s apart, so their written spans overlap and the declip level
    /// makes one file for both. The debleed level skips the second clip, which meets no pair, and the file
    /// stays under the level of the first clip.
    @Test func aFileThatARenderedClipSharesStays() throws {
        let made = try Self.package([(Self.bleed.mic, Array(Self.bleed.reference[0..<95 * Self.rate]))])
        var session = made.fixture.session
        try Self.storeRepair(on: "take1-1-1", in: &session)
        let whole = try #require(session.clip("take1-1-1")?.clip)
        let (end, next) = (Frames(90 * Self.rate), Frames(96 * Self.rate))
        try session.removeClips(["take1-1-1"])
        try session.place(Clip(id: "take1-1-1", file: whole.file, start: 0, offset: 0, length: end), on: "mic")
        try session.place(
            Clip(id: "b", file: whole.file, start: next, offset: next, length: whole.length - next), on: "mic")

        let outcome = try Self.render(["take1-1-1", "b"], of: session, in: made.package)

        #expect(outcome.skipped == ["b": .noPair] && outcome.clips.map(\.clip) == ["take1-1-1"])
        #expect(outcome.session.clip("b")?.clip == session.clip("b")?.clip)
        let origins = outcome.session.origins(of: "take1-1-1")
        try #require(origins.compactMap(\.treatment.effects.first?.kind) == [.rumble, .debleed, .declip])
        let shared = origins[1].source
        let name = "\(shared.rawValue).wav"
        #expect(outcome.session.files[shared] != nil && outcome.made.map(\.lastPathComponent).contains(name))
        let path = made.package.appending(path: clipsFolderName).appending(path: name).path
        #expect(FileManager.default.fileExists(atPath: path), "\(name) is gone")
    }

    /// C11 b, the near input: a render that skips a clip takes only its own new files out of the pool. An
    /// import that no clip plays stays.
    @Test func aRenderWithASkipKeepsAnUnusedImport() throws {
        var fixture = try Fixture.call()
        try fixture.putClip("b", of: "take1-1-1", on: "mic")
        try Self.store(["take1-1-1"], on: "take1-1-1", in: &fixture.session)
        try fixture.session.addFile(AudioFile(id: "import", path: "import.wav", layout: .mono, length: 48_000))
        let package = try fixture.package(["take1-1-1": Array(Self.bleed.mic[0..<Fixture.length])])

        let outcome = try Self.declipRender(["take1-1-1", "b"], of: fixture.session, in: package)

        #expect(outcome.skipped == ["take1-1-1": .noPair] && outcome.clips.map(\.clip) == ["b"])
        #expect(outcome.session.files["import"] != nil, "the import left the pool")
    }
}
