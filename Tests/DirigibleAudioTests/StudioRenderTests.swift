import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// `Studio.renderClips` (decision 0054): one undo entry that keeps the WAVs, the blocking run
/// rules, the activity, the cancel and save faults, the render thread, and the capture after a
/// prune.
@MainActor
struct StudioRenderTests {
    let noise = ClipRenderRequest(Treatment(.noise(.standard)))

    /// A studio on `package` with the test environment, and a reason text of its own.
    func open(_ package: MixPackage, hal: TestHAL = TestHAL([])) async throws -> Studio {
        let studio = try await Studio.open(package.url)
        studio.environment = .test(hal)
        studio.environment.blockingRunReason = UUID().uuidString
        return studio
    }

    /// Runs one render of `clips` and gives its error, or nil.
    func run(_ studio: Studio, _ clips: [ClipID] = ["c1"]) -> Task<StudioError?, Never> {
        let noise = noise
        return Task {
            do throws(StudioError) {
                _ = try await studio.renderClips(clips, request: noise) { _ in }
                return nil
            } catch {
                return error
            }
        }
    }

    /// C5: during a play, the amount of the level again gives the clip as unchanged, with no save
    /// and no undo level. It is a blocking run, so the play stops. Undo still goes back to before
    /// the first render.
    @Test func equalAmountRecordsNothing() async throws {
        let fixture = try await StudioSplitTests.make()
        let studio = try await open(fixture.package)
        let source = studio.session
        let first = try await studio.renderClips(["c1"], request: noise) { _ in }
        try #require(first.clips.count == 1, "the first render moves the clip")
        _ = try await studio.play(from: 0, to: nil)
        try #require(studio.playback != .stopped)
        let before = (studio.session, try fixture.package.sessionBytes(), try clipNames(fixture.package.url))

        let report = try await studio.renderClips(["c1"], request: noise) { _ in }

        #expect(report.unchanged == ["c1"] && report.clips.isEmpty)
        #expect(studio.playback == .stopped, "the blocking run stops the play")
        #expect(try studio.session == before.0 && fixture.package.sessionBytes() == before.1)
        #expect(try clipNames(fixture.package.url) == before.2)
        try studio.undo()
        #expect(studio.session == source && !studio.canUndo, "one undo level, of the first render")
        await studio.settle()
    }

    /// C9: a take in another studio yields a render that waits before its save: the render throws
    /// `.clipRenderYielded`, its WAV goes, and its session does not change.
    @Test(.tags(.goodTest)) func takeYieldsTheRender() async throws {
        let a = try await ExportStudioFixture.make()
        let hal = TestHAL([a.mic])
        let studioA = try await a.open(hal)
        let b = try await StudioSplitTests.make()
        let studioB = try await open(b.package)
        let gate = AsyncGate()
        defer { gate.open() }
        studioB.environment.clipRenderWorkDone = { await gate.wait() }
        let before = (studioB.session, try b.package.sessionBytes())
        let render = run(studioB)
        await gate.entered()
        #expect(try clipNames(b.package.url) == ["f1 NR.wav", "f1.wav"], "the render made its WAV")
        studioA.otherStudios = { [studioB] }

        let host = try await StudioExportTests().start(.startTake, studioA, a)
        gate.open()

        #expect(await render.value == .clipRenderYielded)
        #expect(try studioB.session == before.0 && b.package.sessionBytes() == before.1 && !studioB.canUndo)
        #expect(try clipNames(b.package.url) == ["f1.wav"], "the yield removed the WAV")
        try await StudioExportTests().recordAndStop(studioA, hal, from: host)
        await studioB.settle()
    }

    /// C9b: each blocking run holds one activity from its start to its end: a render that the
    /// banner cancels, an import that saves; a run that `.busy` refuses holds none.
    @Test(.tags(.goodTest)) func blockingRunHoldsTheActivity() async throws {
        let fixture = try await StudioSplitTests.make()
        let studio = try await open(fixture.package)
        let reason = studio.environment.blockingRunReason
        let gate = AsyncGate()
        defer { gate.open() }
        studio.environment.clipRenderWorkDone = { await gate.wait() }
        #expect(try namedAssertions(reason).count == 0, "control: none before the run")

        let render = run(studio)
        await gate.entered()
        #expect(try namedAssertions(reason).count == 1, "the render holds the activity")
        #expect(await run(studio).value == .busy)
        #expect(try namedAssertions(reason).count == 1, "the refused run holds none")
        studio.cancelImport()
        gate.open()
        #expect(await render.value == .clipRender(.cancelled))
        #expect(try namedAssertions(reason).count == 0, "the cancelled render ended its activity")

        let source = try await ImportStudioFixture.make()
        let importing = try await source.open()
        let importReason = UUID().uuidString
        importing.environment.blockingRunReason = importReason
        let importGate = AsyncGate()
        defer { importGate.open() }
        importing.environment.importWorkDone = { await importGate.wait() }
        let target = ImportTarget(track: nil, start: 0)
        let task = Task { try await importing.importAudio(source.source, to: target) { _ in } }
        await importGate.entered()
        #expect(try namedAssertions(importReason).count == 1, "the import holds the activity")
        importGate.open()
        _ = try await task.value
        #expect(try namedAssertions(importReason).count == 0, "the saved import ended its activity")
        await studio.settle()
        await importing.settle()
    }

    /// C7: a cancel after the render returns, before the save, removes the renamed WAV.
    @Test(.tags(.goodTest)) func lateCancelRemovesFiles() async throws {
        let fixture = try await StudioSplitTests.make()
        let studio = try await open(fixture.package)
        let gate = AsyncGate()
        defer { gate.open() }
        studio.environment.clipRenderWorkDone = { await gate.wait() }
        let before = (studio.session, try fixture.package.sessionBytes())

        let render = run(studio)
        await gate.entered()
        #expect(try clipNames(fixture.package.url) == ["f1 NR.wav", "f1.wav"], "the render made its WAV")
        studio.cancelImport()
        gate.open()

        #expect(await render.value == .clipRender(.cancelled))
        #expect(try clipNames(fixture.package.url) == ["f1.wav"], "the cancel left the WAV")
        #expect(try studio.session == before.0 && fixture.package.sessionBytes() == before.1 && !studio.canUndo)
        await studio.settle()
    }
}
