import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The row after a take over a range (run record-selection, C24), in the banners of a window. A take here has sound
/// for 0.2 s from just after T.
@Suite(.serialized) @MainActor struct TakePlaysRowTests {
    let base: RecordSelectionTests

    init() throws { base = try RecordSelectionTests() }

    private func row(_ model: SessionWindow) -> WindowBanner? {
        ChromeState(model: model).shown.banners.first { $0.key.hasPrefix("takePlays") }
    }

    private func chosen(_ tracks: Set<TrackID>) -> Selection {
        .range(Marks(inPoint: 288_000, outPoint: 336_000, tracks: tracks))
    }

    /// A take over `selection` that lands. Returns its number.
    private func land(_ selection: Selection, _ model: SessionWindow, _ studio: Studio) async throws -> Int {
        model.timeline.selection = selection
        let take = try await base.startPastT(model, studio)
        await base.feed()
        await base.stop(model, studio)
        await until("take \(take) lands") { model.timeline.rangeTake == take }
        return take
    }

    /// A take with Command-R at 15 s, on the armed tracks.
    private func record(_ model: SessionWindow, _ studio: Studio) async throws {
        await base.words.base.seek(studio, to: 720_000)
        await model.record()
        let take = try #require(studio.session.recording?.take)
        await base.feed()
        await base.stop(model, studio)
        try #require(!studio.clipIDs(ofTake: take).isEmpty)
    }

    /// Host has a transcript, and Music has none.
    @Test func theRowNamesTheTracksOfTheTake() async throws {
        let (model, studio, _, _) = try await base.open()
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t3")
        }

        let first = try await land(RecordSelectionTests.second, model, studio)
        #expect(row(model) == .takePlays(take: first, tracks: ["Host"], lacksWords: true))
        let second = try await land(chosen(["t3"]), model, studio)
        #expect(row(model) == .takePlays(take: second, tracks: ["Music"], lacksWords: false))
        let third = try await land(chosen(["t1", "t3"]), model, studio)
        #expect(row(model) == .takePlays(take: third, tracks: ["Host", "Music"], lacksWords: true))
        await model.close()
    }

    /// The take replaced the one clip of Host, so only the old reading has the word.
    @Test func aTakeOverAllTheWordsAsksForThem() throws {
        var before = Session(sampleRate: 48_000)
        for file in ["f1", "take1-1-1"] {
            try before.addFile(AudioFile(id: FileID(file), path: file + ".wav", layout: .mono, length: 48_000))
        }
        try before.addTrack("t1", name: "Host", layout: .mono)
        try before.place(Clip(id: "f1", file: "f1", start: 0, offset: 0, length: 48_000), on: "t1")
        try before.importTranscript(
            try TranscriptSelectionTests.transcript([(0.2, 0.6, "Second")]), name: "Host", track: "t1", at: 0)
        var session = before
        try session.removeClips(["f1"])
        try session.place(Clip(id: "take1-1-1", file: "take1-1-1", start: 0, offset: 0, length: 48_000), on: "t1")
        try session.storeReading(of: before, replaced: 0..<48_000, movedBy: 0, on: "t1", id: "take1-1")

        #expect(takePlaysBanner(1, in: session) == .takePlays(take: 1, tracks: ["Host"], lacksWords: true))
    }

    /// The last change of the session is then a take with Command-R, or an older take over a range.
    @Test func aTakeWithNoClipGetsNoRow() async throws {
        let (model, studio, _, _) = try await base.open()
        func noSound() async throws {
            model.timeline.selection = RecordSelectionTests.second
            let take = try await base.startPastT(model, studio)
            await base.stop(model, studio)
            try #require(studio.clipIDs(ofTake: take).isEmpty && studio.undoName == .record)
            // The landing follows the end of the take in a task that waits for the main actor.
            await Task {}.value
        }
        try await record(model, studio)
        model.timeline.selection = RecordSelectionTests.second
        #expect(await base.press(model, studio) != nil)
        #expect(row(model) == nil, "a cancel after Command-R")
        try await noSound()
        #expect(row(model) == nil, "no sound after Command-R")

        _ = try await land(RecordSelectionTests.second, model, studio)
        try await noSound()
        #expect(row(model) == nil, "no sound after a take over a range")
        try await record(model, studio)
        #expect(row(model) == nil, "Command-R after a take over a range")
        #expect(await base.press(model, studio) != nil)
        #expect(row(model) == nil, "a cancel after that Command-R")
        await model.close()
    }

    /// The files of this session have no audio to measure, so an edit with the name of the automatic level takes its
    /// place. `Studio.apply` makes the same two entries.
    @Test(arguments: [false, true]) func theRowFollowsUndoAndRedo(leveled: Bool) async throws {
        let (model, studio, _, _) = try await base.open()
        let take = try await land(RecordSelectionTests.second, model, studio)
        let shown = WindowBanner.takePlays(take: take, tracks: ["Host"], lacksWords: true)
        let gain = try #require(Gain(dB: -6))
        if leveled {
            let clips = studio.clipIDs(ofTake: take)
            try studio.edit(ripple: false, name: .autoLevel) { s throws(SessionError) in
                for clip in clips { try s.setGain(gain, clip: clip) }
            }
        }
        #expect(row(model) == shown, "after the take")
        #expect(await base.press(model, studio) != nil)
        #expect(row(model) == shown, "after a cancel")
        if leveled {
            model.undo()
            #expect(row(model) == shown, "after Undo of the level")
        }
        model.undo()
        #expect(row(model) == nil, "after Undo of the take")
        model.redo()
        #expect(row(model) == shown, "after Redo")
        model.timeline.selection = .none
        #expect(row(model) == shown, "after a click")
        try studio.edit(ripple: false) { s throws(SessionError) in try s.setGain(gain, clip: "f3") }
        #expect(row(model) == nil, "after an edit")
        await model.close()
    }

    /// The writer misses the stop limit, so the take is pending until the retry.
    @Test func aRetryShowsTheRow() async throws {
        let (model, studio, _, _) = try await base.open()
        defer { base.hal.releaseDetach() }
        model.timeline.selection = RecordSelectionTests.second
        studio.environment.stopLimit = .milliseconds(300)
        let take = try await base.startPastT(model, studio)
        await base.feed()
        base.hal.holdDetach()
        await base.stop(model, studio)
        try #require(studio.pendingTake != nil)
        #expect(row(model) == nil)

        // The default limit: a slow finish after the release does not miss it.
        studio.environment.stopLimit = .seconds(10)
        base.hal.releaseDetach()
        await model.retry()

        await until("the take lands") { model.timeline.rangeTake == take }
        #expect(row(model) == .takePlays(take: take, tracks: ["Host"], lacksWords: true))
        await model.close()
    }
}
