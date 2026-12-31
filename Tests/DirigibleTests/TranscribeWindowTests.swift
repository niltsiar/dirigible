import AppKit
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

#if DEBUG
    /// Tools > Transcribe... in the session window (decision 0065, C20): the item, the sheet,
    /// the job banner, and the notices. The engine part is scripted, and the model folder is in the
    /// test folder. Two tracks, t1 and t2, each hold 3 s of audio.
    @Suite(.serialized) @MainActor struct TranscribeWindowTests {
        let folder: TemporaryFolder
        let app = AppDelegate(recordings: nil)

        init() throws { folder = try TemporaryFolder() }

        static let words = [
            TimedWord(text: "uno", start: 20, end: 60), TimedWord(text: "dos", start: 70, end: 110),
            TimedWord(text: "tres", start: 120, end: 160),
        ]

        /// An engine part that holds on `hold` after it sets `entered`, then gives `words` as piece 0,
        /// or fails with `error`, or gives nil when the stop flag is set.
        static func engine(
            _ words: [TimedWord] = words, hold: Gate? = nil, entered: LockedFlag = LockedFlag(),
            error: TranscribeError? = nil
        ) -> TranscribeEngine {
            { _, _, count, _, _, stop, _ throws(TranscribeError) in
                entered.value = true
                hold?.waitOnce()
                if let error { throw error }
                if stop.isSet { return nil }
                return Transcription(pieces: [words] + Array(repeating: [], count: max(0, count - 1)), language: "es")
            }
        }

        /// With `hal`, the tracks have its device, so a real take can record. `change` edits the session on
        /// the disk before the window opens.
        func open(
            _ engine: @escaping TranscribeEngine = engine(), withModel: Bool = true, hal: CountingHAL? = nil,
            change: @escaping @Sendable (URL) throws -> Void = { _ in }
        ) async throws -> (SessionWindow, Studio) {
            let package = try await timelinePackage(
                in: folder.url, tracks: 2, seconds: 3, audio: true, device: hal == nil ? "mic" : "duo")
            try await Task.detached { try change(package) }.value
            let (model, studio, _, _) = try await openLanes(app, package)
            if let hal { studio.environment = hal.environment }
            let models = folder.url.appending(path: "Models")
            try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
            if withModel {
                FileManager.default.createFile(
                    atPath: models.appending(path: WhisperModel.base.fileName).path, contents: Data([1]))
            }
            model.transcribe.modelFolder = { models }
            studio.environment.transcribe = engine
            studio.environment.transcribeReason = UUID().uuidString
            studio.environment.modelStore = WhisperModelStore(
                folder: models, load: { _ in AsyncThrowingStream { _ in } })
            studio.environment.checkModel = { model, folder in
                CheckedModel.unchecked(model, at: folder.appending(path: model.fileName))
            }
            return (model, studio)
        }

        /// The sheet on `track`, with the language Spanish, started.
        func transcribe(_ model: SessionWindow, track: TrackID = "t2") throws {
            model.timeline.selection = .range(Marks(tracks: [track]))
            model.run(.transcribe)
            var draft = try #require(model.transcribe.draft)
            draft.language = .code("es")
            model.startTranscribe(draft)
        }

        func banners(_ model: SessionWindow) -> [WindowBanner] { ChromeState(model: model).shown.banners }

        func spoken(_ studio: Studio, _ track: TrackID = "t2") -> [String] {
            studio.session.words(on: [track]).map(\.text)
        }

        /// C20: the sheet starts at the selected track; the job shows its request and its banner state;
        /// the words land on that track; a second sheet on it offers Replace with the word count.
        @Test(.tags(.goodTest)) func aJobGivesTheWordsAndTheNextSheetOffersReplace() async throws {
            let hold = Gate()
            defer { hold.open() }
            let entered = LockedFlag()
            let (model, studio) = try await open(Self.engine(hold: hold, entered: entered))
            model.timeline.selection = .range(Marks(tracks: ["t2"]))
            model.run(.transcribe)
            let first = try #require(model.transcribe.draft)
            #expect(first.target == .one("t2") && first.buttonTitle == .sheetTranscribeStart)
            model.cancelTranscribeSheet()

            try transcribe(model)
            await until("the engine holds") { entered.value }
            let job = try #require(model.transcribe.job)
            #expect(
                model.transcribe.draft == nil && job.request.tracks.map(\.id) == ["t2"]
                    && job.request.language == .code("es"))
            #expect(spoken(studio).isEmpty, "the words come at the end")
            hold.open()
            await until("the job ends") { model.transcribe.job == nil }
            #expect(spoken(studio) == ["uno", "dos", "tres"])
            #expect(model.alert == nil && studio.canUndo)
            #expect(banners(model).map(\.text) == [L10n.transcribeDone.text])

            model.run(.transcribe)
            let again = try #require(model.transcribe.draft)
            #expect(again.words == 3 && again.buttonTitle == .sheetTranscribeReplace)
            model.cancelTranscribeSheet()
            await model.close()
        }

        /// A job that keeps no word leaves the old words and the session, and shows the banner.
        @Test(.tags(.goodTest)) func noWordsShowTheBannerAndKeepTheOldWords() async throws {
            let (model, studio) = try await open()
            try transcribe(model)
            await until("the first job ends") { model.transcribe.job == nil }
            let (before, revision) = (studio.session, studio.sessionRevision)

            studio.environment.transcribe = Self.engine([])
            try transcribe(model)
            await until("the second job ends") { model.transcribe.job == nil }
            #expect(studio.session == before && studio.sessionRevision == revision && model.alert == nil)
            let rows = banners(model)
            #expect(rows.map(\.text) == [L10n.transcribeNoWords.text], "\(rows.map(\.text))")
            #expect(rows.first?.kind == .info && rows.first?.announcement != nil)
            await model.close()
        }

        /// C-7: a take start ends the job with the stop banner and no alert. Transcribe Again is off while
        /// a take records, and then runs the same request. The take start is `endReads(.take)`, as
        /// `Studio.record` calls it.
        @Test(.tags(.goodTest)) func aTakeStartShowsTheStopBannerWithTranscribeAgain() async throws {
            let hold = Gate()
            defer { hold.open() }
            let entered = LockedFlag()
            let (model, studio) = try await open(Self.engine(hold: hold, entered: entered))
            try transcribe(model)
            await until("the engine holds") { entered.value }
            studio.endReads(.take)
            hold.open()
            await until("the job ends") { model.transcribe.job == nil }

            let rows = banners(model)
            #expect(rows.map(\.text) == [L10n.transcribeStopped.text] && rows.first?.kind == .warning)
            #expect(model.alert == nil && spoken(studio).isEmpty)
            guard case .stopped(let request, _, _)? = model.transcribe.notice else {
                Issue.record("notice \(String(describing: model.transcribe.notice))")
                return
            }
            #expect(request.tracks.map(\.id) == ["t2"] && request.language == .code("es"))
            #expect(request.model == .catalog(.base))

            studio.transport = .recording(take: 1)
            model.transcribeAgain()
            #expect(!model.canTranscribe && model.transcribe.job == nil, "off while a take records")
            studio.transport = .idle
            studio.environment.transcribe = Self.engine()
            model.transcribeAgain()
            #expect(model.transcribe.job?.request == request, "the same job again")
            await until("the second job ends") { model.transcribe.job == nil }
            #expect(spoken(studio) == ["uno", "dos", "tres"])
            #expect(banners(model).map(\.text) == [L10n.transcribeDone.text])
            await model.close()
        }

        /// An edit under the open sheet adds words to its track: the button then says that it replaces words.
        /// Both tracks play the file of the words, so both counts change.
        @Test func newWordsUnderTheSheetShowReplace() async throws {
            let (model, studio) = try await open()
            model.timeline.selection = .range(Marks(tracks: ["t2"]))
            model.run(.transcribe)
            #expect(model.transcribe.draft?.buttonTitle == .sheetTranscribeStart)
            await until("the sheet shows") { model.window?.attachedSheet != nil }

            let words = try TranscriptSelectionTests.transcript([(0.5, 1, "uno"), (1, 1.5, "dos")])
            try studio.edit(ripple: false) { s throws(SessionError) in
                _ = try s.importTranscript(words, name: "Agent", track: "t2", at: 0)
            }

            await until("the button says Replace") {
                model.transcribe.draft?.buttonTitle == .sheetTranscribeReplace
            }
            #expect(model.transcribe.draft?.words == 2)
            #expect(model.transcribe.draft?.tracks.map(\.words) == [2, 2])
            model.cancelTranscribeSheet()
            await model.close()
        }

        /// C-4: the banner Cancel ends the job with no alert, no word, and no notice.
        @Test func theBannerCancelEndsTheJob() async throws {
            let hold = Gate()
            defer { hold.open() }
            let entered = LockedFlag()
            let (model, studio) = try await open(Self.engine(hold: hold, entered: entered))
            let before = studio.session
            try transcribe(model)
            await until("the engine holds") { entered.value }
            model.cancelTranscribe()
            hold.open()
            await until("the job ends") { model.transcribe.job == nil }
            #expect(studio.session == before && model.alert == nil && model.transcribe.notice == nil)
            #expect(banners(model).isEmpty)
            await model.close()
        }

        /// A failed job shows an alert, never a banner, and the track is unchanged.
        @Test func anEngineFaultShowsAnAlert() async throws {
            let (model, studio) = try await open(Self.engine(error: .engine(code: 7)))
            let before = studio.session
            try transcribe(model)
            await until("the job ends") { model.transcribe.job == nil }
            #expect(model.alert == .error(.transcription(.engine(code: 7))) && studio.session == before)
            #expect(
                L10n.message(for: StudioError.transcription(.engine(code: 7))) == L10n.errorTranscribeEngine.format(7))
            await model.close()
        }

        /// 0.1 % of the base model: a chunk that does not raise the whole percent after the first.
        static let small = Data(count: WhisperModel.base.byteCount / 1000)

        /// A window with no model file, a download that the test feeds, and hint waits that the
        /// test resumes.
        func openDownload(withModel: Bool = false) async throws -> (
            SessionWindow, Studio, AsyncThrowingStream<Data, any Error>.Continuation, HintWaits
        ) {
            let (model, studio) = try await open(withModel: withModel)
            let (chunks, loader) = AsyncThrowingStream<Data, any Error>.makeStream()
            studio.environment.modelStore = WhisperModelStore(
                folder: studio.environment.modelStore.folder, load: { _ in chunks })
            let waits = HintWaits()
            model.transcribe.hintWait = { await waits.wait($0) }
            return (model, studio, loader, waits)
        }

        /// C20: a model on disk never starts the wait; a cancel during the wait ends it with the job.
        @Test(.tags(.goodTest)) func noDownloadStartsNoWaitAndACancelEndsTheWait() async throws {
            let (model, studio, _, waits) = try await openDownload(withModel: true)
            try transcribe(model)
            await until("the job ends") { model.transcribe.job == nil }
            #expect(spoken(studio) == ["uno", "dos", "tres"] && waits.started == 0)

            try FileManager.default.removeItem(at: studio.environment.modelStore.folder)
            try transcribe(model)
            await until("the first wait") { waits.started == 1 }
            model.cancelTranscribe()
            await until("the job ends") { model.transcribe.job == nil }
            await until("the job end ends the wait") { waits.ended == 1 }
            #expect(waits.started == 1 && model.alert == nil)
            await model.close()
        }
    }

    /// The hint waits of a window. Wait n holds until `resumed` reaches n or its task is cancelled,
    /// as the sleep of the live wait.
    @MainActor final class HintWaits {
        var started = 0
        var ended = 0
        var resumed = 0

        func wait(_: ContinuousClock.Instant) async {
            started += 1
            let number = started
            defer { ended += 1 }
            await until("wait \(number) is resumed") { resumed >= number || Task.isCancelled }
        }
    }
#endif
