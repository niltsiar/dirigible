import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

#if DEBUG
    /// The stop banner after a real take in the same window (decision 0065 D5, C19), on the counting HAL.
    /// The take records on t1, and the job transcribes t2.
    extension TranscribeWindowTests {
        /// A window whose first engine call holds until `hold` opens.
        struct TakeWindow {
            let model: SessionWindow
            let studio: Studio
            let hal: CountingHAL
            let hold: Gate
            let entered: LockedFlag
        }

        func openTake() async throws -> TakeWindow {
            let (hal, hold, entered) = (CountingHAL(), Gate(), LockedFlag())
            let (model, studio) = try await open(Self.engine(hold: hold, entered: entered), hal: hal)
            model.armed = ["t1"]
            return TakeWindow(model: model, studio: studio, hal: hal, hold: hold, entered: entered)
        }

        func startTake(_ window: TakeWindow, _ take: Int) async throws {
            await window.model.record()
            try #require(window.studio.transport == .recording(take: take))
            await window.hal.feed(seconds: 0.2)
            let end = hostNanosNow() + 200_000_000
            await until("the fed audio is not in the past") { hostNanosNow() > end }
        }

        func stopTake(_ window: TakeWindow, _ take: Int) async throws {
            await window.model.stop()
            await until("take \(take) finalizes") { window.studio.transport == .idle }
            try #require(window.studio.clipIDs(ofTake: take).count == 1, "the take is placed")
        }

        /// A job that holds in its engine part, then the start of take `take`, which stops the job. The
        /// take still records at the return.
        func stopJob(_ window: TakeWindow, withTake take: Int) async throws {
            try transcribe(window.model)
            await until("the engine holds") { window.entered.value }
            try await startTake(window, take)
            window.hold.open()
            await until("the job ends") { window.model.transcribe.job == nil }
            try #require(showsStop(window), "the take stopped the job")
        }

        func showsStop(_ window: TakeWindow) -> Bool {
            banners(window.model).contains { $0.text == L10n.transcribeStopped.text }
        }

        @Test(.tags(.goodTest)) func transcribeAgainWorksAfterATakeInTheWindow() async throws {
            let window = try await openTake()
            defer { window.hold.open() }
            try await stopJob(window, withTake: 1)
            try await stopTake(window, 1)
            #expect(showsStop(window) && spoken(window.studio).isEmpty)

            window.model.transcribeAgain()
            #expect(window.model.transcribe.job?.request.tracks.map(\.id) == ["t2"])
            await until("the second job ends") { window.model.transcribe.job == nil }
            #expect(spoken(window.studio) == ["uno", "dos", "tres"] && !showsStop(window))
            await window.model.close()
        }

        @Test func aMarkerDuringTheTakeKeepsTheBanner() async throws {
            let window = try await openTake()
            defer { window.hold.open() }
            try await stopJob(window, withTake: 1)
            _ = try window.studio.addMarkerAtRecordHead(.marker, name: "M1")
            try await stopTake(window, 1)
            #expect(window.studio.session.markers.count == 1 && showsStop(window))
            await window.model.close()
        }

        /// No edit comes between the takes and the job.
        @Test func aTakeBeforeTheJobKeepsTheChain() async throws {
            let window = try await openTake()
            defer { window.hold.open() }
            try await startTake(window, 1)
            try await stopTake(window, 1)
            try await stopJob(window, withTake: 2)
            try await stopTake(window, 2)
            #expect(showsStop(window))

            try await startTake(window, 3)
            try await stopTake(window, 3)
            #expect(showsStop(window), "a third take")
            await window.model.close()
        }

        /// The writer misses the stop limit, so the take ends with no finalize. The edit comes before Retry Finalize.
        @Test func anEditBeforeRetryFinalizeRemovesTheBanner() async throws {
            let window = try await openTake()
            let (model, studio, hal) = (window.model, window.studio, window.hal)
            defer {
                window.hold.open()
                hal.releaseDetach()
            }
            studio.environment.stopLimit = .milliseconds(300)
            try await stopJob(window, withTake: 1)
            hal.holdDetach()
            await model.stop()
            await until("the alert names the late writer") { model.alert == .error(.writerDidNotStop("Duo")) }
            try #require(studio.pendingTake != nil && showsStop(window))

            model.addTrack()
            #expect(!showsStop(window))
            // The default limit: a slow finish after the release does not miss it.
            studio.environment.stopLimit = .seconds(10)
            hal.releaseDetach()
            await model.retry()
            try #require(studio.pendingTake == nil)
            #expect(!showsStop(window))
            await model.close()
        }

        enum LaterEdit: CaseIterable { case edit, place }

        /// Take 1 gives the unplaced segment for the Place: an undo past it, then an edit that clears Redo.
        @Test(arguments: LaterEdit.allCases) func anEditAfterTheTakeRemovesTheBanner(_ later: LaterEdit) async throws {
            let window = try await openTake()
            let (model, studio) = (window.model, window.studio)
            defer { window.hold.open() }
            try await startTake(window, 1)
            try await stopTake(window, 1)
            model.undo()
            model.addTrack()
            let segment = try #require(SegmentName(stem: "take1-1-1"))
            try #require(studio.unplacedSegments == [segment])
            try await stopJob(window, withTake: 2)
            try await stopTake(window, 2)
            try #require(showsStop(window))

            switch later {
            case .edit:
                model.addTrack()
                #expect(studio.session.tracks.count == 4)
            case .place:
                await model.place(segment, atPlayhead: false)
                #expect(studio.unplacedSegments.isEmpty && model.alert == nil)
            }
            #expect(!showsStop(window))
            await model.close()
        }
    }
#endif
