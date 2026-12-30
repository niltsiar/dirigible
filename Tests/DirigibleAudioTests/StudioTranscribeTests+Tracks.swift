import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

#if DEBUG
    /// `Studio.transcribe` over a list of tracks (decision 0065 D5): one job from the first track to the last.
    @MainActor
    struct StudioTranscribeTracksTests {
        typealias T = StudioTranscribeTests

        enum Stop: CaseIterable { case banner, caller, take, close }

        /// "uno" at 0.1 s of piece time: each track of the fixture holds it.
        static let words = [TimedWord(text: "uno", start: 10, end: 20)]

        /// The export fixture with two more tracks, each on a file of its own: `t1` has 10 s, `t2` 1 s,
        /// and `t3` 2 s.
        static func make(_ extra: @escaping @Sendable (MixPackage) throws -> Void = { _ in }) async throws
            -> ExportStudioFixture
        {
            try await ExportStudioFixture.make { package in
                try package.addFile("f2", channels: [ExportTests.tone(frames: 48_000)])
                try package.addTrack("t2", clip: "c2", file: "f2", start: 0, offset: 0, length: 48_000)
                try package.addFile("f3", channels: [ExportTests.tone(frames: 96_000)])
                try package.addTrack("t3", clip: "c3", file: "f3", start: 0, offset: 0, length: 96_000)
                try extra(package)
            }
        }

        /// An engine part that gives its words also after a stop, so only the end turn can drop them. Its
        /// second call gives `second`.
        static func engine(
            gate: Gate? = nil, record: EngineRecord = EngineRecord(),
            second: Result<[TimedWord], TranscribeError> = .success(words)
        ) -> TranscribeEngine {
            let words = Self.words
            return { _, _, count, _, read, _, _ throws(TranscribeError) in
                record.add(qos: qos_class_self(), samples: count == 0 ? 0 : try read(0).count)
                gate?.waitOnce()
                let given = record.calls == 2 ? second : .success(words)
                return Transcription(pieces: [try given.get()], language: "es")
            }
        }

        /// Runs one job on `tracks`, which replaces words only on `replace`, and gives its outcome.
        static func job(
            _ studio: Studio, _ tracks: [TrackID] = ["t1", "t2", "t3"], replace: Set<TrackID> = [],
            model: WhisperModelChoice = .catalog(.base), stages: Stages = Stages()
        ) -> Task<Result<TranscribeOutcome, StudioError>, Never> {
            Task {
                do throws(StudioError) {
                    return .success(
                        try await studio.transcribe(
                            tracks: tracks, replace: replace, language: .code("es"), model: model
                        ) { stages.all.append($0) })
                } catch {
                    return .failure(error)
                }
            }
        }

        /// Deletes the pool file `id` of `studio` and gives its path in the session.
        static func deleteFile(_ id: FileID, _ studio: Studio, _ fixture: ExportStudioFixture) throws -> String {
            let path = try #require(studio.session.files[id]?.path)
            try FileManager.default.removeItem(at: fixture.package.url.appending(path: "\(clipsFolderName)/\(path)"))
            return path
        }

        /// The tracks of `session` that show a word.
        static func spoken(_ session: Session) -> [TrackID] {
            session.tracks.map(\.id).filter { !session.words(on: [$0]).isEmpty }
        }

        /// C4: a stop in track 2 keeps the words of track 1, also when the engine gives words after it.
        /// Track 2 adds none, and track 3 does not start. After a close, the words are on the disk.
        @Test(arguments: Stop.allCases) func aStopInTheSecondTrackKeepsTheFirst(stop: Stop) async throws {
            let fixture = try await Self.make()
            let hal = TestHAL([fixture.mic])
            let (gate, record) = (Gate(at: 2), EngineRecord())
            defer { gate.open() }
            let studio = try await T.open(fixture.package, hal: hal, engine: Self.engine(gate: gate, record: record))
            let job = Self.job(studio)
            await gate.entered()

            var host: UInt64?
            var closing: Task<Void, Never>?
            switch stop {
            case .banner: studio.cancelTranscription()
            case .caller: job.cancel()
            case .take: host = try await StudioExportTests().start(.startTake, studio, fixture)
            case .close:
                closing = Task { await studio.settle() }
                await until("the close did not start") { studio.settling }
            }
            gate.open()

            let outcome = try await job.value.get()
            await closing?.value
            #expect(outcome.end == (stop == .take ? .transcriptionYielded : .transcriptionCancelled))
            #expect(outcome.done.map(\.track) == ["t1"] && outcome.skipped.isEmpty)
            #expect(record.calls == 2)
            #expect(Self.spoken(studio.session) == ["t1"])
            if stop == .close { #expect(try Self.spoken(Session(contentsOf: fixture.package.url)) == ["t1"]) }
            if let host { try await StudioExportTests().recordAndStop(studio, hal, from: host) }
            await studio.settle()
        }

        /// C3: each track gets a transcript with its name, in order, and each one is an undo step of its own.
        @Test func eachTrackIsOneUndoStepWithItsName() async throws {
            let fixture = try await Self.make()
            let studio = try await T.open(fixture.package, engine: Self.engine())

            let outcome = try await Self.job(studio).value.get()

            #expect(outcome.done.map(\.track) == ["t1", "t2", "t3"])
            #expect(outcome.skipped.isEmpty && outcome.end == nil)
            let names = outcome.done.map { $0.id.flatMap { studio.session.transcripts[$0]?.name } }
            #expect(names == ["t1", "t2", "t3"])
            for left: [TrackID] in [["t1", "t2"], ["t1"], []] {
                try studio.undo()
                #expect(Self.spoken(studio.session) == left)
            }
            #expect(!studio.canUndo)
            await studio.settle()
        }

        /// C5: while track 2 is at its end turn, a second job here or in another studio and an archive get
        /// `.busy`. After the last track, a new job runs.
        @Test func aSecondJobIsBusyAfterTheFirstTrack() async throws {
            let (fixture, other) = (try await Self.make(), try await ExportStudioFixture.make())
            let (record, hold) = (EngineRecord(), AsyncGate())
            defer { hold.open() }
            let studio = try await T.open(fixture.package, engine: Self.engine(record: record))
            let second = try await T.open(other.package)
            second.otherStudios = { [studio] }
            studio.environment.transcribeWorkDone = { if record.calls == 2 { await hold.wait() } }
            let job = Self.job(studio)
            await hold.entered()
            #expect(Self.spoken(studio.session) == ["t1"])

            #expect(await T.job(studio).value.failure == .busy)
            #expect(await T.job(second).value.failure == .busy)
            await #expect(throws: StudioError.busy) { try await studio.archive { _ in } }
            hold.open()

            #expect(try await job.value.get().done.count == 3)
            #expect(record.calls == 3)
            #expect(try await T.job(studio).value.get().kept == 1)
            await studio.settle()
            await second.settle()
        }

        /// C5: a take start while track 2 is at its end turn ends the job, and the take records.
        @Test func aTakeAfterTheFirstTrackEndsTheJob() async throws {
            let fixture = try await Self.make()
            let hal = TestHAL([fixture.mic])
            let (record, hold) = (EngineRecord(), AsyncGate())
            defer { hold.open() }
            let studio = try await T.open(fixture.package, hal: hal, engine: Self.engine(record: record))
            studio.environment.transcribeWorkDone = { if record.calls == 2 { await hold.wait() } }
            let job = Self.job(studio)
            await hold.entered()

            let host = try await StudioExportTests().start(.startTake, studio, fixture)
            hold.open()

            let outcome = try await job.value.get()
            #expect(outcome.end == .transcriptionYielded && outcome.done.map(\.track) == ["t1"])
            #expect(record.calls == 2 && Self.spoken(studio.session) == ["t1"])
            try await StudioExportTests().recordAndStop(studio, hal, from: host)
            await studio.settle()
        }

        /// C6: a cut of `t2` during track 1 stays, and the job reads only the audio that the cut left.
        @Test func anEditDuringTheFirstTrackShowsInTheSecond() async throws {
            let fixture = try await Self.make()
            let (gate, record) = (Gate(), EngineRecord())
            defer { gate.open() }
            let studio = try await T.open(fixture.package, engine: Self.engine(gate: gate, record: record))
            let job = Self.job(studio)
            await gate.entered()

            let cut: Range<Frames> = 0..<24_000
            try studio.edit(ripple: false) { session throws(SessionError) in
                try session.rippleDelete(cut, on: ["t2"], naming: [])
            }
            gate.open()

            #expect(try await job.value.get().done.count == 3)
            #expect(studio.session.track("t2")?.clips.map(\.offset) == [24_000], "the cut stays")
            let samples = try #require(record.samples.dropFirst().first)
            #expect(abs(samples - 8_000) <= 32, "the 0.5 s that the cut left, at 16 kHz")
            #expect(studio.session.words(on: ["t2"]).map(\.range.lowerBound) == [4_800])
            await studio.settle()
        }

        /// C6: a track that the user removes before its turn is passed over, and the next track runs.
        @Test func aRemovedTrackIsPassedOver() async throws {
            let fixture = try await Self.make()
            let (gate, record) = (Gate(), EngineRecord())
            defer { gate.open() }
            let studio = try await T.open(fixture.package, engine: Self.engine(gate: gate, record: record))
            let job = Self.job(studio)
            await gate.entered()

            try studio.edit(ripple: false) { session throws(SessionError) in try session.removeTrack("t2") }
            gate.open()

            let outcome = try await job.value.get()
            #expect(outcome.done.map(\.track) == ["t1", "t3"] && outcome.end == nil)
            #expect(outcome.skipped == [SkippedTrack(track: "t2", reason: .gone)])
            #expect(record.calls == 2 && Self.spoken(studio.session) == ["t1", "t3"])
            await studio.settle()
        }

        /// C9: the store takes only a file with the catalog SHA-256, so the loader gives the fetched model.
        @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
        func aMissingModelDownloadsOnce() async throws {
            let fixture = try await Self.make()
            let model = WhisperModel.tinyQ51
            let loader = FileLoader([model.url: try WhisperFixture.model(model).url])
            let studio = try await T.open(fixture.package, engine: Self.engine(), model: false, load: loader.load)

            let outcome = try await Self.job(studio, model: .catalog(model)).value.get()

            #expect(outcome.done.map(\.track) == ["t1", "t2", "t3"] && outcome.end == nil)
            #expect(loader.bytesGiven == model.byteCount)
            await studio.settle()
        }

        /// C9: the record of track 1 passes the model file of the user for the later tracks.
        @Test func aUserFileRunsTheHelperOnce() async throws {
            let fixture = try await Self.make()
            let ran = fixture.package.folder.url.appending(path: "ran")
            let helper = try StudioTranscribeModelFileTests.passing(fixture.package.folder.url, ran: ran)
            let (studio, file) = try await StudioTranscribeModelFileTests.open(
                fixture.package, helper: helper, engine: Self.engine())

            let outcome = try await Self.job(studio, model: .file(file, passed: nil)).value.get()

            #expect(outcome.done.map(\.track) == ["t1", "t2", "t3"] && outcome.end == nil)
            #expect(StudioTranscribeModelFileTests.runs(ran) == 1)
            await studio.settle()
        }

        /// C7, C9: tracks 1 and 3 have no audio file. Tracks 2 and 4 get words, and the record of the check in
        /// track 1 passes the model file for the later tracks.
        @Test func badFilesLetTheOtherTracksRun() async throws {
            let fixture = try await Self.make { package in
                try package.addFile("f4", channels: [ExportTests.tone(frames: 48_000)])
                try package.addTrack("t4", clip: "c4", file: "f4", start: 0, offset: 0, length: 48_000)
            }
            let ran = fixture.package.folder.url.appending(path: "ran")
            let helper = try StudioTranscribeModelFileTests.passing(fixture.package.folder.url, ran: ran)
            let (studio, file) = try await StudioTranscribeModelFileTests.open(
                fixture.package, helper: helper, engine: Self.engine())
            let lost = [
                try Self.deleteFile("f1", studio, fixture), try Self.deleteFile("f3", studio, fixture),
            ]

            let outcome = try await Self.job(studio, ["t1", "t2", "t3", "t4"], model: .file(file, passed: nil))
                .value.get()

            #expect(outcome.done.map(\.track) == ["t2", "t4"] && outcome.skipped.isEmpty && outcome.end == nil)
            #expect(outcome.failed.map(\.track) == ["t1", "t3"])
            let errors = lost.map { StudioError.transcription(.audioRead(file: $0, errno: ENOENT)) }
            #expect(outcome.failed.map(\.error) == errors)
            #expect(Self.spoken(studio.session) == ["t2", "t4"])
            #expect(StudioTranscribeModelFileTests.runs(ran) == 1)
            await studio.settle()
        }

        /// C7: an engine fault on track 2 is the `end` of the job, also after a bad file on track 1.
        @Test(arguments: [false, true]) func anEngineFaultEndsTheJob(badFile: Bool) async throws {
            let fixture = try await Self.make()
            let record = EngineRecord()
            let engine: TranscribeEngine = { _, _, _, _, read, _, _ throws(TranscribeError) in
                let samples = try read(0).count
                record.add(qos: qos_class_self(), samples: samples)
                // Track 2 is the one with 1 s.
                if samples < 20_000 { throw .engine(code: 7) }
                return Transcription(pieces: [[TimedWord(text: "uno", start: 10, end: 20)]], language: "es")
            }
            let studio = try await T.open(fixture.package, engine: engine)
            if badFile { _ = try Self.deleteFile("f1", studio, fixture) }
            let (first, none): ([TrackID], [TrackID]) = (["t1"], [])

            let outcome = try await Self.job(studio).value.get()

            #expect(outcome.end == .transcription(.engine(code: 7)))
            #expect(outcome.failed.map(\.track) == (badFile ? first : none))
            #expect(outcome.done.map(\.track) == (badFile ? none : first))
            #expect(record.calls == (badFile ? 1 : 2), "track 3 does not start")
            #expect(Self.spoken(studio.session) == (badFile ? none : first))
            await studio.settle()
        }

        /// C8: 10 s and 30 s. The engine sends 0.25 after 0.5, as a late main-actor task does.
        @Test(arguments: [false, true]) func theProgressIsWeightedByLengthAndNeverFalls(userFile: Bool) async throws {
            let fixture = try await ExportStudioFixture.make { package in
                try package.addFile("f2", channels: [ExportTests.tone(frames: 1_440_000)])
                try package.addTrack("t2", clip: "c2", file: "f2", start: 0, offset: 0, length: 1_440_000)
            }
            let ran = fixture.package.folder.url.appending(path: "ran")
            let helper = try StudioTranscribeModelFileTests.passing(fixture.package.folder.url, ran: ran)
            let (studio, file) = try await StudioTranscribeModelFileTests.open(fixture.package, helper: helper) {
                _, _, count, _, _, _, progress throws(TranscribeError) in
                for value in [0.5, 0.25, 1] { progress(value) }
                return Transcription(
                    pieces: [[TimedWord(text: "uno", start: 10, end: 20)]] + Array(repeating: [], count: count - 1),
                    language: "es")
            }
            let stages = Stages()

            let outcome = try await Self.job(
                studio, ["t1", "t2"], model: userFile ? .file(file, passed: nil) : .catalog(.base), stages: stages
            ).value.get()

            #expect(outcome.done.map(\.track) == ["t1", "t2"])
            let passed = PassedModelFile(sha256: ModelFileCheckTests.abc, facts: StudioTranscribeModelFileTests.facts)
            let checks: [TranscribeProgress] = userFile ? [.check, .checked(passed)] : []
            #expect(Array(stages.all.prefix(checks.count)) == checks)
            var sent: [(fraction: Double, track: TrackID, number: Int)] = []
            for stage in stages.all.dropFirst(checks.count) {
                guard case .transcribe(let fraction, let track, let number, 2) = stage else {
                    Issue.record("\(stage) comes after the first fraction")
                    continue
                }
                sent.append((fraction, track, number))
            }
            #expect(sent.map(\.fraction) == sent.map(\.fraction).sorted())
            #expect(sent.first?.fraction == 0 && sent.last?.fraction == 1)
            #expect(sent.first { $0.track == "t2" }?.fraction == 0.25, "10 s of 40 s")
            #expect(sent.allSatisfy { $0.track == ($0.number == 1 ? "t1" : "t2") })
            await studio.settle()
        }
    }
#endif
