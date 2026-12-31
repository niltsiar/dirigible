import DirigibleTimeline
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

#if DEBUG
    /// A job over several tracks in the session window (decision 0065 D5, C7, C15): the banner, the requests
    /// after a take and a model fault, the banner at the end, and the alert.
    extension TranscribeWindowTests {
        typealias EngineResults = [Int: Result<[TimedWord], TranscribeError>]

        /// An engine part whose call n gives `results[n]`, else `words`, or nil when the stop flag is set.
        static func engine(calls: EngineCalls, results: EngineResults = [:], hold: Gate? = nil) -> TranscribeEngine {
            let words = Self.words
            return { _, language, count, _, _, stop, _ throws(TranscribeError) in
                let call = calls.withLock { seen in
                    seen.append(language)
                    return seen.count
                }
                hold?.waitOnce()
                if stop.isSet { return nil }
                let given = try (results[call] ?? .success(words)).get()
                return Transcription(pieces: [given] + Array(repeating: [], count: max(0, count - 1)), language: "es")
            }
        }

        /// The words of t1 in the part of f1 that t2 also plays (`threeTracks`).
        static let sharedWords = ["tres"]

        /// t1 plays 0 s to 2 s of the recording f1, t2 plays 1 s to 3 s of it, and t3 has a file of its own.
        nonisolated static func threeTracks(_ package: URL) throws {
            var session = try Session(contentsOf: package)
            try session.removeClips(["c1", "c2"])
            try session.place(Clip(id: "c1", file: "f1", start: 0, offset: 0, length: 96_000), on: "t1")
            try session.place(Clip(id: "c2", file: "f1", start: 0, offset: 48_000, length: 96_000), on: "t2")
            try writeClip("f2.wav", Array(repeating: 0, count: 144_000), in: package)
            try session.addFile(AudioFile(id: "f2", path: "f2.wav", layout: .mono, length: 144_000))
            try session.addTrack("t3", name: "T3", layout: .mono)
            try session.place(Clip(id: "c3", file: "f2", start: 0, offset: 0, length: 144_000), on: "t3")
            try session.write(to: package)
        }

        /// A request on `tracks`, "T1" for t1, with Replace off.
        static func request(_ tracks: [TrackID], model: WhisperModelChoice = .catalog(.base)) -> TranscribeRequest {
            TranscribeRequest(
                tracks: tracks.map { TranscribeRequest.Item(id: $0, name: $0.rawValue.uppercased()) }, replace: [],
                language: .code("es"), choice: .code("es"), model: model)
        }

        func jobEnds(_ model: SessionWindow) async {
            await until("the job ends") { model.transcribe.job == nil }
        }

        /// C15: the take stops track 2. Transcribe Again runs tracks 2 and 3, also with the words that track 1
        /// has in the shared part of the recording.
        @Test(.tags(.goodTest)) func aTakeInTheSecondTrackLeavesTheRestForTranscribeAgain() async throws {
            let (hal, hold, calls) = (CountingHAL(), Gate(at: 2), EngineCalls(initialState: []))
            defer { hold.open() }
            let (model, studio) = try await open(
                Self.engine(calls: calls, hold: hold), hal: hal, change: Self.threeTracks)
            model.armed = ["t1"]
            let window = TakeWindow(model: model, studio: studio, hal: hal, hold: hold, entered: LockedFlag())
            model.start(Self.request(["t1", "t2", "t3"]))
            await until("the engine holds in track 2") { hold.isHeld }
            try await startTake(window, 1)
            hold.open()
            await jobEnds(model)
            try await stopTake(window, 1)
            try #require(showsStop(window))
            #expect(spoken(studio, "t1") == ["uno", "dos", "tres"] && spoken(studio, "t2") == Self.sharedWords)

            model.transcribeAgain()
            #expect(model.transcribe.job?.request.tracks.map(\.id) == ["t2", "t3"])
            await jobEnds(model)
            #expect(calls.withLock { $0 }.count == 4)
            #expect(spoken(studio, "t2") == ["uno", "dos", "tres"] && spoken(studio, "t3") == ["uno", "dos", "tres"])
            #expect(model.alert == nil && banners(model).contains { $0.text == L10n.transcribeDone.text })
            await model.close()
        }

        /// Words that come to T3 under the open sheet take it out of All Tracks, and Replace existing words then
        /// takes it.
        @Test func newWordsUnderTheSheetSkipTheirTrack() async throws {
            let (model, studio) = try await open(change: Self.threeTracks)
            model.run(.transcribe)
            #expect(model.transcribe.draft?.target == .all)
            #expect(model.transcribe.draft?.request?.tracks.map(\.id) == ["t1", "t2", "t3"])
            await until("the sheet shows") { model.window?.attachedSheet != nil }

            let file = try TranscriptFile(data: Data(#"{"words":[{"word":"cue","start":0.5,"end":0.6}]}"#.utf8))
            try studio.edit(ripple: false) { session throws(SessionError) in
                _ = try session.importTranscript(file, name: "import", track: "t3", at: 0)
            }

            await until("the sheet skips T3") { model.transcribe.draft?.request?.tracks.map(\.id) == ["t1", "t2"] }
            #expect(model.transcribe.draft?.offersReplace == true)
            model.transcribe.draft?.replace = true
            let request = model.transcribe.draft?.request
            #expect(request?.tracks.map(\.id) == ["t1", "t2", "t3"] && request?.replace == ["t3"])
            model.cancelTranscribeSheet()
            await model.close()
        }

        /// C15: the name, the number, and the percent of the whole job; a job on one track has no number.
        @Test func theBannerNamesTheTrackAndItsNumber() throws {
            let table = try stringsTable("en")
            func text(_ tracks: [TrackID], _ stage: TranscribeProgress) -> String {
                TranscribeJobShown(request: Self.request(tracks), stage: stage, since: .now)
                    .row { table[$0.rawValue] ?? $0.rawValue }.text
            }
            #expect(
                text(["t1", "t2", "t3"], .transcribe(0.5, track: "t2", number: 2, count: 3))
                    == "Transcribing T2 (2 of 3)\u{2026} 50 %")
            #expect(text(["t2"], .transcribe(0.5, track: "t2", number: 1, count: 1)) == "Transcribing T2\u{2026} 50 %")
        }

        /// A job that the window did not start, as the tool `transcribe` runs it, over one track and over two. Its
        /// banner has the progress, its Cancel ends the job, and the end removes the banner.
        @Test(arguments: [["t2"], ["t1", "t2"]] as [[TrackID]])
        func theJobOfAnAgentShowsTheBannerWithCancel(tracks: [TrackID]) async throws {
            let hold = Gate(at: tracks.count)
            defer { hold.open() }
            let words = Self.words
            let engine: TranscribeEngine = { _, _, _, _, _, stop, progress throws(TranscribeError) in
                progress(0.5)
                hold.waitOnce()
                return stop.isSet ? nil : Transcription(pieces: [words], language: "es")
            }
            let (model, studio) = try await open(engine, change: Self.threeTracks)
            #expect(model.transcribeRow() == nil)
            let job = Task {
                try await studio.transcribe(
                    tracks: tracks, replace: [], language: .code("es"), model: .catalog(.base))
            }
            let half = tracks.count == 1 ? 0.5 : 0.75
            await until("the banner shows half of the last track") { model.transcribeRow()?.fraction == half }

            let table = try stringsTable("en")
            let text = model.transcribeRow { table[$0.rawValue] ?? $0.rawValue }?.text
            let expected =
                tracks.count == 1
                ? "Transcribing T2\u{2026} 50 %" : "Transcribing T2 (2 of 2)\u{2026} 75 %"
            #expect(text == expected && model.transcribe.job == nil)
            model.cancelTranscribe()
            hold.open()

            #expect(try await job.value.end == .transcriptionCancelled)
            #expect(model.transcribeRow() == nil && spoken(studio, "t2") == (tracks.count == 1 ? [] : Self.sharedWords))
            await model.close()
        }

        /// The menu item, the header item, and Transcribe Again read `canTranscribe`.
        @Test func theCommandsAreOffDuringTheJobOfAnAgent() async throws {
            let hold = Gate()
            defer { hold.open() }
            let (model, studio) = try await open(Self.engine(hold: hold))
            #expect(model.canTranscribe)
            let job = Task {
                try await studio.transcribe(
                    tracks: ["t2"], replace: [], language: .code("es"), model: .catalog(.base))
            }
            await until("the engine holds") { hold.isHeld }

            model.run(.transcribe)
            #expect(!model.canTranscribe && model.transcribe.draft == nil)
            hold.open()
            #expect(try await job.value.end == nil)
            #expect(model.canTranscribe)
            await model.close()
        }

        /// C15: track 2 has no words, and track 3 gets an import while track 1 runs. One banner names both.
        @Test(.tags(.goodTest)) func oneBannerNamesTheTracksWithNoNewWords() async throws {
            let (hold, calls) = (Gate(), EngineCalls(initialState: []))
            defer { hold.open() }
            let (model, studio) = try await open(
                Self.engine(calls: calls, results: [2: .success([])], hold: hold), change: Self.threeTracks)
            model.start(Self.request(["t1", "t2", "t3"]))
            await until("the engine holds in track 1") { hold.isHeld }
            let file = try TranscriptFile(data: Data(#"{"words":[{"word":"cue","start":0.5,"end":0.6}]}"#.utf8))
            try studio.edit(ripple: false) { session throws(SessionError) in
                _ = try session.importTranscript(file, name: "import", track: "t3", at: 0)
            }
            hold.open()
            await jobEnds(model)

            #expect(spoken(studio, "t3") == ["cue"] && calls.withLock { $0 }.count == 2 && model.alert == nil)
            guard case .result(let result, _, _)? = model.transcribe.notice else {
                Issue.record("notice \(String(describing: model.transcribe.notice))")
                return
            }
            let table = try stringsTable("en")
            let lines = result.lines(locale: Locale(identifier: "en")) { table[$0.rawValue] ?? $0.rawValue }
            let expected = ["1 of 3 tracks transcribed.", "No words found on T2.", "Skipped (already has words): T3"]
            #expect(lines == expected)
            let rows = banners(model)
            let detail = L10n.transcribeNoWordsTracks.text + "\n" + L10n.sheetTranscribeNoteSkipped.text
            #expect(rows.count == 1 && rows.first?.detail == detail)
            await model.close()
        }

        /// C6: during track 1, track 2 loses its clips, as after Split Stereo to Mono, and track 3 goes.
        @Test func theBannerNamesATrackThatLostItsClips() async throws {
            let (hold, calls) = (Gate(), EngineCalls(initialState: []))
            defer { hold.open() }
            let (model, studio) = try await open(Self.engine(calls: calls, hold: hold), change: Self.threeTracks)
            model.start(Self.request(["t1", "t2", "t3"]))
            await until("the engine holds in track 1") { hold.isHeld }
            try studio.edit(ripple: false) { session throws(SessionError) in
                try session.removeClips(["c2"])
                try session.removeTrack("t3")
            }
            hold.open()
            await jobEnds(model)

            guard case .result(let result, _, _)? = model.transcribe.notice else {
                Issue.record("notice \(String(describing: model.transcribe.notice))")
                return
            }
            #expect(result.noWords == ["T2"] && result.skipped.isEmpty)
            await model.close()
        }

        /// C15: the model file changes before track 2. The picked file runs track 2 only, whose audio has the
        /// words of track 1.
        @Test(.tags(.goodTest)) func chooseFileRunsTheTracksThatAreNotDone() async throws {
            let ran = folder.url.appending(path: "ran-\(UUID().uuidString)")
            let (calls, picks) = (EngineCalls(initialState: []), Picks([]))
            let window = try await openFile(
                { try Self.passing($0, ran: ran) }, picks: picks,
                engine: Self.engine(calls: calls, results: [2: .failure(.modelChanged)]))
            picks.urls = [window.file]
            window.model.start(Self.request(["t1", "t2"], model: .file(window.file, passed: nil)))
            let alert = try await jobAlert(window)
            let request = try #require(Self.pickRequest(of: alert))
            #expect(request.tracks.map(\.id) == ["t2"] && calls.withLock { $0 }.count == 2)
            await press(window, request, picks: picks)

            #expect(calls.withLock { $0 }.count == 3 && spoken(window.studio) == Self.words.map(\.text))
            #expect(window.model.alert == nil)
            #expect(banners(window.model).map(\.text) == [L10n.transcribeDone.text])
            await window.model.close()
        }

        nonisolated static let badFile = TranscribeError.audioRead(file: "a.wav", errno: 5)
        nonisolated static let otherFile = TranscribeError.audioRead(file: "b.wav", errno: 2)

        /// C7: the results of the engine calls, the count of the calls, the errors of the alert in order, and its
        /// last line after a fault.
        struct Faults: Sendable {
            let results: EngineResults
            let calls: Int
            let errors: [TranscribeError]
            var stopLine: String?
        }

        nonisolated static let faultCases = [
            Faults(results: [1: .failure(badFile), 2: .failure(otherFile)], calls: 3, errors: [badFile, otherFile]),
            Faults(
                results: [1: .failure(badFile), 2: .failure(.engine(code: 7))], calls: 2,
                errors: [.engine(code: 7), badFile], stopLine: "Not transcribed: T1, T2, and T3"),
            Faults(
                results: [2: .failure(.engine(code: 7))], calls: 2, errors: [.engine(code: 7)],
                stopLine: "Finished tracks keep their words. Not transcribed: T2 and T3"),
            Faults(results: [2: .failure(badFile)], calls: 3, errors: [badFile]),
        ]

        @Test(arguments: Self.faultCases) func oneAlertHasEachError(_ faults: Faults) async throws {
            let calls = EngineCalls(initialState: [])
            let (model, _) = try await open(
                Self.engine(calls: calls, results: faults.results), change: Self.threeTracks)
            model.start(Self.request(["t1", "t2", "t3"]))
            await jobEnds(model)

            let errors = faults.errors.map { StudioError.transcription($0) }
            let alert = try #require(model.alert)
            if errors.count == 1, faults.stopLine == nil {
                #expect(alert == .error(errors[0]))
            } else {
                guard case .transcribeTracks(errors, let rest, let kept) = alert else {
                    Issue.record("alert \(alert)")
                    return
                }
                let table = try stringsTable("en")
                let stopLine = kept.map {
                    rest.stopLine(kept: $0, locale: Locale(identifier: "en")) { table[$0.rawValue] ?? $0.rawValue }
                }
                #expect(stopLine == faults.stopLine)
                let title = errors.count > 1 ? [L10n.alertTranscribeTracks.text] : []
                let last = kept.map { [rest.stopLine(kept: $0)] } ?? []
                let lines = title + errors.map { L10n.message(for: $0) } + last
                #expect(alert.text(session: nil) == lines.joined(separator: "\n") && alert.pickButton == nil)
            }
            #expect(calls.withLock { $0 }.count == faults.calls)
            await model.close()
        }

        /// C7, C15: a Cancel in track 2 gives the alert of the file that did not read, or no alert.
        @Test(arguments: [true, false]) func aCancelKeepsTheErrorOfABadFile(bad: Bool) async throws {
            let (hold, calls, heard) = (Gate(at: 2), EngineCalls(initialState: []), Heard())
            defer { hold.open() }
            let (model, studio) = try await open(
                Self.engine(calls: calls, results: bad ? [1: .failure(Self.badFile)] : [:], hold: hold),
                change: Self.threeTracks)
            model.chrome?.announce = { text, _ in heard.texts.append(text) }
            model.start(Self.request(["t1", "t2", "t3"]))
            await until("the engine holds in track 2") { hold.isHeld }
            model.cancelTranscribe()
            hold.open()
            await jobEnds(model)

            #expect(model.alert == (bad ? .error(.transcription(Self.badFile)) : nil))
            #expect(heard.texts.contains(L10n.transcribeCanceledTracks.text))
            #expect(spoken(studio, "t1").isEmpty == bad && spoken(studio, "t2") == (bad ? [] : Self.sharedWords))
            await model.close()
        }
    }
#endif
