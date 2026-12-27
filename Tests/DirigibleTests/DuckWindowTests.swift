import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// C17: Tools > Duck Music Under Speech... on a real session window (decision 0060). Tracks t1 to
/// t3 each have a clip of the file f1 at 0..<480 000 (10 s): noise over -40 dBFS, or silence.
@Suite(.serialized) @MainActor struct DuckWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let hal = CountingHAL()

    init() throws { folder = try TemporaryFolder() }

    /// Opens the package with the roles of `roles` and the points of `envelopes` written before the
    /// open, so no undo entry has them.
    func open(
        roles: [TrackID: Track.Role] = ["t1": .dialogue, "t2": .music], envelopes: [ClipID: [Frames: Gain]] = [:],
        silent: Bool = false, device: String = "mic"
    ) async throws -> (SessionWindow, Studio) {
        let url = try await timelinePackage(
            in: folder.url, tracks: 3, seconds: 10, audio: silent, noise: !silent, device: device)
        var session = try Session(contentsOf: url)
        for (track, role) in roles { try session.setRole(role, tracks: [track]) }
        for (clip, points) in envelopes { try session.setEnvelope(points, clip: clip) }
        try session.write(to: url)
        let (model, studio, _, _) = try await openLanes(app, url)
        return (model, studio)
    }

    func sessionBytes(_ studio: Studio) throws -> Data {
        try Data(contentsOf: studio.url.appending(path: "session.xml"))
    }

    /// Apply with a selection range ducks the music inside the range only, in one undo step. The
    /// music has a point before the duck, so an undo that leaves a cleared envelope shows.
    @Test func applyDucksTheSelectionRange() async throws {
        let (model, studio) = try await open(envelopes: ["c2": [48_000: try #require(Gain(dB: -3))]])
        let before = studio.session
        model.timeline.marks = Marks(inPoint: 96_000, outPoint: 192_000, tracks: ["t1"])
        model.run(.duck)
        let draft = try #require(model.duckDraft, "the item opened no sheet")

        await model.duck(draft)

        #expect(model.duckDraft == nil && model.alert == nil, "the sheet stays or an alert shows")
        let envelope = studio.session.clip("c2")?.clip.envelope
        #expect(envelope?.gain(at: 144_000) == -16, "the music does not duck in the range")
        #expect(envelope?.gain(at: 400_000) == -3, "the music ducks outside the range")
        let others =
            studio.session.track("t1") == before.track("t1") && studio.session.track("t3") == before.track("t3")
        #expect(others, "a track that is not in the music list changed")
        model.undo()
        let undone = studio.session == before
        #expect(undone && !studio.canUndo, "the duck is not one undo step")
        await model.close()
    }

    /// A 60 s package with speech on t1 (dialogue) over the whole session. The tracks t2 (music)
    /// and t3 get exactly `clips`: (track, ID, start second, end second).
    func openSixty(in name: String, clips: [(TrackID, ClipID, Int, Int)]) async throws -> (SessionWindow, Studio) {
        let parent = folder.url.appending(path: name)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let url = try await timelinePackage(in: parent, tracks: 3, seconds: 60, noise: true)
        var session = try Session(contentsOf: url)
        try session.setRole(.dialogue, tracks: ["t1"])
        try session.setRole(.music, tracks: ["t2"])
        try session.clear(.zero..<Frames.limit, on: ["t2", "t3"])
        for (track, id, from, to) in clips {
            let (start, length) = (Frames(from * 48_000), Frames((to - from) * 48_000))
            try session.place(Clip(id: id, file: "f1", start: start, offset: start, length: length), on: track)
        }
        try session.write(to: url)
        let (model, studio, _, _) = try await openLanes(app, url)
        return (model, studio)
    }

    /// C17: after a clip click the selection is a clip set, and the duck works from the first set
    /// clip start to the last set clip end only (decision 0060, scope of a set), never on the whole
    /// session. One set clip at 1 s to 3 s on t3 and music over the whole session: the music
    /// changes only inside 1 s to 3 s, with a 500 ms ramp inside it at each edge.
    @Test func aDuckWithOneSetClipRampsInsideItsSpanOnly() async throws {
        let (model, studio) = try await openSixty(in: "one", clips: [("t2", "c2", 0, 60), ("t3", "s1", 1, 3)])
        model.timeline.selection = .clips(try #require(ClipSet(["s1"])))
        model.run(.duck)
        await model.duck(try #require(model.duckDraft, "the item opened no sheet"))
        let envelope = try #require(studio.session.clip("c2")?.clip.envelope, "the music clip is gone")
        #expect(envelope.gain(at: 0) == 0 && envelope.gain(at: 47_999) == 0, "the music changes before 1 s")
        #expect(envelope.gain(at: 48_000) == 0, "the duck has no ramp at 1 s")
        #expect(envelope.gain(at: 60_000) == -8, "no 500 ms ramp inside the start edge")
        #expect(envelope.gain(at: 72_000) == -16 && envelope.gain(at: 96_000) == -16, "the music does not duck inside")
        #expect(envelope.gain(at: 132_000) == -8, "no 500 ms ramp inside the end edge")
        #expect(envelope.gain(at: 144_000) == 0 && envelope.gain(at: 1_440_000) == 0, "the music changes after 3 s")
        await model.close()
    }

    /// C17: a set of the clips at 1 s to 3 s and 50 s to 52 s ducks the music clip at 20 s to 30 s
    /// (inside the hull) and keeps the envelope of the music clip at 55 s to 58 s (outside it). A
    /// per-clip scope fails the first.
    @Test func aDuckWithTwoSetClipsDucksTheMusicInTheirHull() async throws {
        let (model, studio) = try await openSixty(
            in: "hull",
            clips: [
                ("t2", "m1", 1, 3), ("t2", "m2", 20, 30), ("t2", "m3", 50, 52), ("t2", "m4", 55, 58),
                ("t3", "s1", 1, 3), ("t3", "s2", 50, 52),
            ])
        model.timeline.selection = .clips(try #require(ClipSet(["s1", "s2"])))
        model.run(.duck)
        await model.duck(try #require(model.duckDraft, "the item opened no sheet"))
        let ducked = { (id: ClipID) in studio.session.clip(id)?.clip.envelope.isEmpty == false }
        #expect(ducked("m1") && ducked("m2") && ducked("m3"), "a music clip inside the hull has no duck")
        #expect(!ducked("m4"), "a music clip outside the hull ducks")
        await model.close()
    }
}
