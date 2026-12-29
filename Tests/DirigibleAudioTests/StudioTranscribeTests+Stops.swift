import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

#if DEBUG
    /// The stops of `Studio.transcribe` (decision 0065 D5): Cancel, window close, task cancel (C10),
    /// a take start in any studio (C11), one job per app (C12), and the activity (C26).
    @MainActor
    struct StudioTranscribeStopTests {
        typealias T = StudioTranscribeTests

        enum Stop: CaseIterable { case banner, close, task }

        /// A loader that gives 1 MB of the model and then holds.
        static func stalled() -> HeldLoader { HeldLoader(Data(count: 2 << 20)) }

        /// Waits until the job wrote the first chunk of its download.
        static func downloading(_ studio: Studio) async {
            let file = studio.environment.modelStore.folder.appending(path: WhisperModel.base.fileName + ".download")
            await until("the download started") { fileSize(file) ?? 0 > 0 }
        }

        /// C10: a window close during a download stall returns before the loader ends the stream, the
        /// engine part never runs, and the model folder holds no file.
        @Test func aWindowCloseDuringADownloadStallReturns() async throws {
            let fixture = try await ExportStudioFixture.make()
            let record = EngineRecord()
            let loader = Self.stalled()
            let studio = try await T.open(
                fixture.package, engine: T.engine(record: record), model: false, load: loader.load)
            let job = T.job(studio)
            await Self.downloading(studio)
            // Other suites hold the main actor that settle needs. So the limit runs off the main actor for
            // the hang bound, and the test ends the stream only when settle waits for that end.
            let endedByTest = Flag()
            let bound = waitBound
            let limit = Task { @concurrent in
                try await Task.sleep(for: bound)
                endedByTest.set()
                loader.end()
            }
            defer { limit.cancel() }

            let start = ContinuousClock.now
            await studio.settle()
            let took = ContinuousClock.now - start

            #expect(!endedByTest.value, "settle returned before the test ended the stream (\(took))")
            #expect(await job.value.failure == .transcriptionCancelled)
            #expect(record.calls == 0)
            #expect(try fileNames(studio.environment.modelStore.folder) == [])
        }

        /// C10: a stub on the GCD thread of the job calls the abort callback of whisper.cpp with the
        /// flag of the job until it returns true; a banner Cancel and a window close each end it.
        @Test(arguments: [Stop.banner, .close])
        func aBannerCancelAndAWindowCloseEndAStubThatReadsTheCallback(stop: Stop) async throws {
            let fixture = try await ExportStudioFixture.make()
            let (record, endedByCallback, endedByTest) = (EngineRecord(), Flag(), Flag())
            let stub: TranscribeEngine = { _, _, _, _, _, flag, _ throws(TranscribeError) in
                record.add(qos: qos_class_self(), samples: 0)
                while !flag.abortCallback(flag.userData) {
                    guard !endedByTest.value else { return Transcription(pieces: [], language: "es") }
                    usleep(1_000)
                }
                endedByCallback.set()
                return nil
            }
            let studio = try await T.open(fixture.package, engine: stub)
            let job = T.job(studio)
            await until("the stub runs") { record.calls == 1 }
            // The limit starts at the stop and runs off the main actor, so only a callback that stays
            // false ends the stub here.
            let bound = waitBound
            let limit = Task { @concurrent in
                try await Task.sleep(for: bound)
                endedByTest.set()
            }
            defer { limit.cancel() }

            switch stop {
            case .banner: studio.cancelTranscription()
            default: await studio.settle()
            }

            #expect(await job.value.failure == .transcriptionCancelled)
            #expect(endedByCallback.value, "the abort callback ended the stub, not its limit")
            await studio.settle()
        }

        /// C11 a and b: a take start in the studio of the job or in a second studio ends the job with
        /// `.transcriptionYielded`, the job writes nothing, and the take records.
        @Test(arguments: [false, true]) func aTakeStartYieldsTheJob(second: Bool) async throws {
            let taking = try await ExportStudioFixture.make()
            let hal = TestHAL([taking.mic])
            let gate = Gate()
            defer { gate.open() }
            let other = try await ExportStudioFixture.make()
            let jobStudio = try await T.open(
                second ? other.package : taking.package, hal: hal, engine: T.engine(gate: gate))
            let takeStudio = second ? try await taking.open(hal) : jobStudio
            if second { takeStudio.otherStudios = { [jobStudio] } }
            let xml = try other.package.sessionBytes()
            let job = T.job(jobStudio)
            await gate.entered()

            let host = try await StudioExportTests().start(.startTake, takeStudio, taking)
            gate.open()

            #expect(await job.value.failure == .transcriptionYielded)
            #expect(jobStudio.session.transcripts.isEmpty)
            if second { #expect(try other.package.sessionBytes() == xml) }
            try await StudioExportTests().recordAndStop(takeStudio, hal, from: host)
            await jobStudio.settle()
            await takeStudio.settle()
        }

        /// The user cancels the job, and a take starts before the job ends: the cause stays the cancel.
        @Test func theFirstStopIsTheCause() async throws {
            let fixture = try await ExportStudioFixture.make()
            let hal = TestHAL([fixture.mic])
            let gate = Gate()
            defer { gate.open() }
            let studio = try await T.open(fixture.package, hal: hal, engine: T.engine(gate: gate))
            let job = T.job(studio)
            await gate.entered()

            studio.cancelTranscription()
            let host = try await StudioExportTests().start(.startTake, studio, fixture)
            gate.open()

            #expect(await job.value.failure == .transcriptionCancelled)
            try await StudioExportTests().recordAndStop(studio, hal, from: host)
            await studio.settle()
        }

        /// C11 d: a job start during a take in this studio or in a second studio throws `.busy` and
        /// starts nothing.
        @Test(arguments: [false, true]) func aJobStartDuringATakeIsBusy(second: Bool) async throws {
            let taking = try await ExportStudioFixture.make()
            let hal = TestHAL([taking.mic])
            let record = EngineRecord()
            let other = try await ExportStudioFixture.make()
            let jobStudio = try await T.open(
                second ? other.package : taking.package, hal: hal, engine: T.engine(record: record))
            let takeStudio = second ? try await taking.open(hal) : jobStudio
            if second { jobStudio.otherStudios = { [takeStudio] } }
            let host = try await StudioExportTests().start(.startTake, takeStudio, taking)

            #expect(await T.job(jobStudio).value.failure == .busy)

            #expect(record.calls == 0 && jobStudio.readRuns.isEmpty)
            try await StudioExportTests().recordAndStop(takeStudio, hal, from: host)
            await jobStudio.settle()
            await takeStudio.settle()
        }

        /// C12: a second job in the same studio or in a second studio throws `.busy` while one runs.
        @Test func aSecondJobAnywhereIsBusy() async throws {
            let (a, b) = (try await ExportStudioFixture.make(), try await ExportStudioFixture.make())
            let gate = Gate()
            defer { gate.open() }
            let record = EngineRecord()
            let first = try await T.open(a.package, engine: T.engine(gate: gate, record: record))
            let second = try await T.open(b.package, engine: T.engine(record: record))
            second.otherStudios = { [first] }
            let job = T.job(first)
            await gate.entered()

            #expect(await T.job(first).value.failure == .busy)
            #expect(await T.job(second).value.failure == .busy)
            gate.open()

            #expect(try await job.value.get().kept == 3)
            #expect(record.calls == 1)
            await first.settle()
            await second.settle()
        }

        /// Gate 1 item 5. A task cancel while the end turn waits for a level stores no transcript; the
        /// level keeps its gain.
        @Test func aCancelDuringTheWaitForIdleWritesNoWord() async throws {
            let fixture = try await ExportStudioFixture.make()
            let gate = Gate()
            defer { gate.open() }
            let studio = try await T.open(fixture.package, engine: T.engine(gate: gate))
            let (saving, done) = (AsyncGate(), AsyncGate())
            defer { saving.open() }
            done.open()
            studio.environment.transcribeWorkDone = { await done.wait() }
            let save = studio.environment.saveSession
            studio.environment.saveSession = { session, lock throws(SessionFileError) in
                await saving.wait()
                return try await save(session, lock)
            }
            let job = T.job(studio)
            await gate.entered()
            let level = Task { try await studio.level(["c1"], .eachClip) }
            await saving.entered()
            gate.open()
            await done.entered()
            try await Task.sleep(for: .milliseconds(50))

            job.cancel()
            saving.open()

            _ = try await level.value
            #expect(await job.value.failure == .transcriptionCancelled)
            #expect(studio.session.transcripts.isEmpty)
            #expect(studio.session.clip("c1")?.clip.gain != .zero, "the level gain stays")
            await studio.settle()
        }
    }

    extension Result {
        /// The error of a failure, else nil.
        var failure: Failure? {
            if case .failure(let error) = self { return error }
            return nil
        }
    }
#endif
