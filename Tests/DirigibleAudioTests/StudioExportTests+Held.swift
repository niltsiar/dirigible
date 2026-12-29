import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A job that does not end, as on a disk that hangs (decision 0019, criteria C10 to C12): it holds
/// no take start, no low-disk stop, and no end of a take.
extension StudioExportYieldTests {
    enum HeldJob: CaseIterable { case export, templateCopy, rawSweep }

    /// Starts a take in `studio` while a job is held, and waits until the take records. Await the
    /// task only after the gate of the job is open.
    func startBesideTheJob(_ studio: Studio) async -> Task<Void, any Error> {
        studio.shortenTheJobEndLimit()
        let start = Task { try await studio.startRecording(armed: ["t1"]) }
        await until("the held job holds the take start") { studio.transport == .recording(take: 1) }
        return start
    }

    /// C10. The job ends during the take, clears its slot, and leaves nothing.
    @Test(arguments: HeldJob.allCases)
    func aHeldJobDoesNotHoldATakeStart(job: HeldJob) async throws {
        let a = try await ExportStudioFixture.make()
        let studioA = try await a.open()
        let gate = Gate()
        defer { gate.open() }
        let start: Task<Void, any Error>
        switch job {
        case .export:
            let (studioB, b, export) = try await exportB(gate)
            studioA.otherStudios = { [studioB] }
            start = await startBesideTheJob(studioA)
            gate.open()
            await #expect(throws: StudioError.exportYielded) { try await export.value }
            #expect(studioB.exportJob == nil)
            #expect(try b.package.temporaryFiles() == [])
            #expect(!FileManager.default.fileExists(atPath: b.out.path))
        case .templateCopy:
            let template = try TemplateFixture()
            let jobs = StudioTemplateCreateTests().heldJobs(gate)
            studioA.copyJobs = jobs
            let (target, source) = (template.target, template.template)
            let create = Task { try await Studio.create(target, source: .template(source), copyJobs: jobs) }
            await gate.entered()
            start = await startBesideTheJob(studioA)
            gate.open()
            await #expect(throws: StudioError.templateYielded) { _ = try await create.value }
            #expect(jobs.jobs.isEmpty)
            #expect(template.parentNames == ["Show.dirigible"], "no package, staging folder, or lock file")
        case .rawSweep:
            let (package, _) = try await RawSweepTests.oldTake()
            let (studioB, hold, _) = try await RawSweepTests.held(package, at: .block(2))
            defer { hold.open() }
            studioA.otherStudios = { [weak studioB] in studioB.map { [$0] } ?? [] }
            studioB.otherStudios = { [weak studioA] in studioA.map { [$0] } ?? [] }
            start = await startBesideTheJob(studioA)
            hold.open()
            await studioB.rawSweep
            #expect(RawSweepTests.hasCAF(package), "the sweep removes no CAF during the take")
            await studioB.settle()
        }
        try await start.value
        try await studioA.stopRecording()
        #expect(studioA.lastTake?.end == .requested)
    }

    /// C11: the first low check cancels the export and gives it one more check to free its space. The
    /// second check ends the take. Each of them reads the free space, and the second one also reads it
    /// right before the stop.
    @Test func aHeldExportDoesNotHoldTheDiskLowStop() async throws {
        try await expectTheDiskLowStop(lowReads: 3, exportStop: .take) { studio in
            // The first volume read has the hang bound as its limit, so a loaded Mac does not end it.
            studio.environment.onVolume = { [weak studio] _, _ in
                await studio?.shortenTheJobEndLimit()
                return true
            }
        }
    }

    /// C12: a volume read with no answer counts as another volume, so the first check ends the take and
    /// cancels no export.
    @Test func aHeldVolumeReadDoesNotHoldTheDiskLowStop() async throws {
        let read = AsyncGate()
        defer { read.open() }
        try await expectTheDiskLowStop(lowReads: 2, exportStop: nil) { studio in
            studio.shortenTheJobEndLimit()
            studio.environment.onVolume = { _, _ in
                await read.wait()
                return true
            }
        }
    }

    /// Records in A, holds an export of B, and takes the free space away: the take ends as `.diskLow`
    /// with the export still held, after `lowReads` reads of the free space. `exportStop` is the cause
    /// that the disk check gave the export.
    private func expectTheDiskLowStop(
        lowReads: Int, exportStop: ExportStop?, _ prepare: (Studio) -> Void
    ) async throws {
        let a = try await ExportStudioFixture.make()
        let studioA = try await a.open()
        let (free, reads, readsAtStop) = (FreeBytes(), StepCounter(), LockedBox<Int>())
        studioA.environment.freeBytes = { _ in
            let bytes = free.value
            if bytes == 0 { _ = reads.next() }
            return bytes
        }
        studioA.environment.beforeFinalize = { readsAtStop.value = reads.calls }
        prepare(studioA)
        try await studioA.startRecording(armed: ["t1"])
        let gate = Gate()
        defer { gate.open() }
        let (studioB, b, export) = try await exportB(gate)
        studioA.otherStudios = { [studioB] }

        free.value = 0

        await until("the held job holds the low-disk stop") { studioA.transport == .idle }
        #expect(studioA.lastTake?.end == .diskLow)
        #expect(readsAtStop.value == lowReads)
        #expect(studioB.exportJob != nil, "the export ended, so nothing was held")
        #expect(studioB.exportStop == exportStop)
        studioB.cancelExport()
        gate.open()
        _ = try? await export.value
        withExtendedLifetime(b) {}
    }

    /// C10: a take of the studio records beside its own held export, and the close comes. The take
    /// ends first, and then the close waits for the export in full (decision 0040).
    @Test func aCloseEndsTheTakeBeforeAHeldExport() async throws {
        let gate = Gate()
        defer { gate.open() }
        let (studio, fixture, export) = try await exportB(gate)
        let start = await startBesideTheJob(studio)

        let settle = Task { await studio.settle() }

        await until("the held export holds the end of the take") {
            studio.lastTake != nil && studio.transport == .idle
        }
        #expect(studio.lastTake?.end == .requested)
        #expect(studio.settling, "the close did not wait for the export")
        gate.open()
        try await start.value
        await settle.value
        await #expect(throws: StudioError.export(.cancelled)) { try await export.value }
        withExtendedLifetime(fixture) {}
    }
}

extension Studio {
    /// A limit that a held job passes at once.
    fileprivate func shortenTheJobEndLimit() { environment.jobEndLimit = .milliseconds(50) }
}
