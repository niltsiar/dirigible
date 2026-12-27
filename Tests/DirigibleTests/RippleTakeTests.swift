import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleTimeline

/// The commands that ripple the timeline (decision 0037).
let rippleCommands: [TimelineCommand] = [
    .cut, .deleteCloseGap, .cutSelectedTracks, .deleteCloseGapSelectedTracks, .insert,
]

/// C20: no ripple under a split take; a wholly unplaced take allows one.
extension UnplacedBannerTests {
    /// Control: a ripple that runs with a split take changes the session.
    @Test func aSplitTakeRefusesEveryRipple() async throws {
        let (model, studio) = try await open()
        _ = try await unplacedTake(model, studio)
        await model.place(Self.first, atPlayhead: false)
        try #require(studio.unplacedSegments == [Self.second])
        model.timeline.marks = Marks(inPoint: 0, outPoint: 4_800, tracks: ["t1"])
        model.run(.copy)
        let before = studio.session
        var beeps = 0
        model.beep = { beeps += 1 }
        for command in rippleCommands { model.run(command) }
        #expect(studio.session == before, "RIPPLE-W1 a ripple ran with a split take")
        #expect(beeps == rippleCommands.count, "each refused ripple beeps")
        #expect(model.alert == nil)
        await model.close()
    }

    /// Plan gate 1: an Insert from another package beeps before the paste commits the typed names.
    @Test func aCrossPackageInsertUnderASplitTakeBeeps() async throws {
        let source = folder.url.appending(path: "source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let (other, _) = try await timelineModel(
            try await timelinePackage(in: source, tracks: 1, seconds: 1, audio: true), app: app)
        other.timeline.marks = Marks(inPoint: 0, outPoint: 4_800, tracks: ["t1"])
        other.run(.copy)
        await other.close()
        try #require(app.clipboard != nil)
        let (model, studio) = try await open()
        _ = try await unplacedTake(model, studio)
        await model.place(Self.first, atPlayhead: false)
        try #require(studio.unplacedSegments == [Self.second])
        model.timeline.marks = Marks(inPoint: 0, outPoint: 4_800, tracks: ["t1"])
        model.drafts["t1"] = "Guest"
        let before = studio.session
        var beeps = 0
        model.beep = { beeps += 1 }

        model.run(.insert)

        #expect(
            beeps == 1 && model.alert == nil && model.importJob == nil && studio.session == before
                && model.drafts["t1"] == "Guest",
            "RIPPLE-W8 a cross-package Insert under a split take beeps and changes nothing")
        await model.close()
    }

    /// Code gate 1 item 1: the commit of a ripple trim declares its ripple, so Studio refuses it
    /// under a split take also past the press check. A plain gesture commit still applies.
    /// Controls m17 and m18.
    @Test func aRippleTrimCommitUnderASplitTakeBeeps() async throws {
        let (model, studio) = try await open()
        _ = try await unplacedTake(model, studio)
        await model.place(Self.first, atPlayhead: false)
        try #require(studio.unplacedSegments == [Self.second])
        let base = studio.session
        var rippled = base
        try rippled.rippleDelete(0..<4_800, on: base.tracks.map(\.id), naming: [])
        var renamed = base
        try renamed.renameTrack("t2", to: "Guest")
        var beeps = 0
        model.beep = { beeps += 1 }

        model.apply([.commit(GestureCommit(base: base, result: rippled, selection: nil, marker: nil, ripple: true))])

        #expect(
            beeps == 1 && model.alert == nil && studio.session == base,
            "RIPPLE-W9 a ripple trim commit under a split take changed the session")
        model.apply([.commit(GestureCommit(base: base, result: renamed, selection: nil, marker: nil, ripple: false))])
        #expect(
            studio.session == renamed && beeps == 1, "RIPPLE-W10 a plain gesture commit under a split take was refused")
        await model.close()
    }
}

/// C20: no ripple under a pending take.
extension EditTakeTests {
    /// Control: a ripple that runs with a pending take changes the session.
    @Test func aPendingTakeRefusesEveryRipple() async throws {
        let model = await app.open(try await package())
        let studio = try #require(await model.opened() ? model.studio : nil)
        model.timeline.marks = Marks(inPoint: 0, outPoint: 48_000, tracks: ["t1"])
        model.run(.copy)
        try await pendingTake(model, studio)
        model.timeline.marks = Marks(inPoint: 0, outPoint: 48_000, tracks: ["t1", "t2"])
        let before = studio.session
        var beeps = 0
        model.beep = { beeps += 1 }
        for command in rippleCommands { model.run(command) }
        #expect(studio.session == before, "RIPPLE-W3 a ripple ran with a pending take")
        #expect(beeps == rippleCommands.count, "RIPPLE-W3b each refused ripple beeps")
        #expect(model.alert == nil)
        model.run(.paste)
        #expect(studio.session != before, "RIPPLE-W3c a paste under a pending take pastes")
        await model.close()
    }
}
