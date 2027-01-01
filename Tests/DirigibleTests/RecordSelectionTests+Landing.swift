import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The selection after a take of Record over Selection (run record-selection, C11). A take here has sound from just
/// after T on and stops 0.2 s later, before the end of its range.
extension RecordSelectionTests {
    /// The range of `second`, which ends in the pause, as the app selects it after the take.
    private static let landed = Selection.range(Marks(inPoint: 288_000, outPoint: 384_000, tracks: ["t1"]))

    /// Runs the command, and returns the number of the take when it is past T.
    @discardableResult func startPastT(_ model: SessionWindow, _ studio: Studio) async throws -> Int {
        words.app.preRollSeconds = 1
        await model.recordSelection()
        let take = try #require(studio.session.recording?.take, "no take started")
        await until("T comes") { studio.preRollFrame == nil }
        return take
    }

    func feed() async {
        await hal.feed(seconds: 0.2)
        let end = hostNanosNow() + 200_000_000
        await until("the fed audio is not in the past") { hostNanosNow() > end }
    }

    func stop(_ model: SessionWindow, _ studio: Studio) async {
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
    }

    /// From words and from a clip. Each press after the first take is cancelled before T.
    @Test(arguments: [true, false]) func aSecondPressRecordsTheSameRange(fromWords: Bool) async throws {
        let (model, studio, _, _) = try await open()
        model.timeline.selection = fromWords ? Self.second : .clips(try #require(ClipSet(["f2"])))
        let range: Range<Frames> = fromWords ? 288_000..<384_000 : 0..<960_000
        let track: TrackID = fromWords ? "t1" : "t2"
        let landed = Selection.range(Marks(inPoint: range.lowerBound, outPoint: range.upperBound, tracks: [track]))

        try await startPastT(model, studio)
        await feed()
        await stop(model, studio)

        await until("the app selects the range") { model.timeline.selection == landed }
        #expect(model.timeline.rangeTake == 1)
        expect(await press(model, studio), range, [track], "after the take")
        model.undo()
        try #require(studio.clipIDs(ofTake: 1).isEmpty, "the undo removes the take")
        expect(await press(model, studio), range, [track], "after Undo")
        model.redo()
        try #require(!studio.clipIDs(ofTake: 1).isEmpty, "the redo brings the take back")
        expect(await press(model, studio), range, [track], "after Redo")
        #expect(model.timeline.selection == landed && model.timeline.rangeTake == 1)
        await model.close()
    }

    /// The writer misses the stop limit, so the take is pending until the retry. Until then the command beeps.
    @Test func aRetrySelectsTheRange() async throws {
        let (model, studio, _, _) = try await open()
        defer { hal.releaseDetach() }
        model.timeline.selection = Self.second
        studio.environment.stopLimit = .milliseconds(300)
        try await startPastT(model, studio)
        await feed()
        hal.holdDetach()
        await stop(model, studio)
        try #require(studio.pendingTake != nil)
        #expect(model.timeline.selection == Self.second && model.timeline.rangeTake == nil)
        var beeps = 0
        model.beep = { beeps += 1 }
        await model.recordSelection()
        #expect(beeps == 1 && studio.transport == .idle && studio.pendingTake != nil, "a press with a pending take")

        // The default limit: a slow finish after the release does not miss it.
        studio.environment.stopLimit = .seconds(10)
        hal.releaseDetach()
        await model.retry()

        try #require(studio.pendingTake == nil)
        await until("the app selects the range") { model.timeline.selection == Self.landed }
        #expect(model.timeline.rangeTake == 1)
        await model.close()
    }

    /// The first take stops before T, and the second one has no sound. The third one lands, so the window followed each
    /// take to its end.
    @Test func aTakeWithNoClipKeepsTheSelection() async throws {
        let (model, studio, _, _) = try await open()
        model.timeline.selection = Self.second
        words.app.preRollSeconds = 1
        #expect(await press(model, studio) != nil)
        let empty = try await startPastT(model, studio)
        await stop(model, studio)
        try #require(studio.pendingTake == nil && studio.clipIDs(ofTake: empty).isEmpty)

        let take = try await startPastT(model, studio)
        #expect(model.timeline.selection == Self.second && model.timeline.rangeTake == nil)
        await feed()
        await stop(model, studio)
        await until("the app selects the range") { model.timeline.selection == Self.landed }
        #expect(model.timeline.rangeTake == take)
        await model.close()
    }

    /// Host and Guest are armed for the first take, and only Guest for the second one.
    @Test func aRangeByDefaultReadsTheArmedTracksAgain() async throws {
        let (model, studio, _, _) = try await open()
        let range = Selection.range(
            Marks(inPoint: 288_000, outPoint: 336_000, tracks: Self.all, tracksByDefault: true))
        model.timeline.selection = range

        try await startPastT(model, studio)
        #expect(studio.session.recording?.armedTracks == ["t1", "t2"])
        await feed()
        await stop(model, studio)
        await until("the take lands") { model.timeline.rangeTake == 1 }

        #expect(model.timeline.selection == range)
        model.armed = ["t2"]
        expect(await press(model, studio), 288_000..<336_000, ["t2"], "after the disarm")
        await model.close()
    }

    @Test func aSelectionOfTheUserStays() async throws {
        let (model, studio, _, _) = try await open()
        model.timeline.selection = Self.second
        let own = Selection.range(Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t2"]))

        try await startPastT(model, studio)
        model.timeline.selection = own
        await feed()
        await stop(model, studio)

        await until("the take lands") { model.timeline.rangeTake == 1 }
        #expect(model.timeline.selection == own)
        await model.close()
    }
}
