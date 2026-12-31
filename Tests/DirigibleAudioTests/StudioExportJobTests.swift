import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The export job of Studio (export run criteria 18, 22 to 25): the snapshot, settle, the files
/// and descriptors, the media question and report, the thread, the QoS, and the progress.
@MainActor
struct StudioExportJobTests {
    /// An edit at chunk 2 is saved; the file has the audio of the start (no track gain).
    @Test func anEditDuringAnExportKeepsTheSnapshot() async throws {
        let fixture = try await ExportStudioFixture.make()
        let gate = Gate()
        defer { gate.open() }
        let studio = try await fixture.open(seam: ChunkSeam(at: [2: { gate.waitOnce() }]))
        let (source, options, out, url) = (fixture.source, fixture.options, fixture.out, fixture.package.url)
        let export = Task { try await studio.export(source, options, to: out, replacing: nil) }
        await gate.entered()

        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setGain(Gain(dB: -20)!, track: "t1")
        }
        await until("the edit was not saved") {
            (try? Session(contentsOf: url))?.track("t1")?.gain == Gain(dB: -20)
        }
        gate.open()

        _ = try await export.value
        try await ExportStudioFixture.expectTheExport(at: fixture.out)
        withExtendedLifetime(fixture) {}
    }

    /// Starts an export and settles the studio during it. The export holds its second chunk in a gate
    /// until the settle ends it, so a slow settle cannot meet an export that ended.
    func settleDuringAnExport(
        _ fixture: ExportStudioFixture
    ) async throws -> (studio: Studio, export: Task<ExportResult, any Error>) {
        let gate = Gate()
        defer { gate.open() }
        let studio = try await fixture.open(seam: ChunkSeam(at: [2: { gate.waitOnce() }]))
        let (source, options, out) = (fixture.source, fixture.options, fixture.out)
        let export = Task { try await studio.export(source, options, to: out, replacing: nil) }
        await gate.entered()
        let settle = Task { await studio.settle() }
        await until("the settle did not end the export") { studio.exportStop == .close }
        gate.open()
        await settle.value
        return (studio, export)
    }

    /// The checks before the await of the export prove that the settle waits for its end.
    @Test func settleCancelsTheExport() async throws {
        let fixture = try await ExportStudioFixture.make()

        let (studio, export) = try await settleDuringAnExport(fixture)

        #expect(studio.exportProgress == nil)
        #expect(try fixture.package.temporaryFiles() == [])
        #expect(!FileManager.default.fileExists(atPath: fixture.out.path))
        await #expect(throws: StudioError.export(.cancelled)) { try await export.value }
    }

    /// Both tasks are in the main queue before the first one runs, so the second one runs at the first
    /// suspension of the export.
    @Test func theJobHasItsSlotBeforeTheFirstSuspension() async throws {
        let fixture = try await ExportStudioFixture.make()
        let studio = try await fixture.open()
        let (source, options, out) = (fixture.source, fixture.options, fixture.out)

        let export = Task { try await studio.export(source, options, to: out, replacing: nil) }
        let progress = Task { studio.exportProgress }

        #expect(await progress.value != nil, "another call ran before the job was in its slot")
        _ = try await export.value
        withExtendedLifetime(fixture) {}
    }

    /// `endExport` frees the slot, and a second export takes it, before the first call goes on. A wait for
    /// the end of a task goes on through the task executor of the caller, so the suspended `queue` holds the
    /// first call.
    @available(macOS 15.4, *) @Test func aLateEndOfAnExportKeepsTheSlotOfTheNextExport() async throws {
        let fixture = try await ExportStudioFixture.make()
        let (gate, nextGate) = (Gate(), Gate())
        defer {
            gate.open()
            nextGate.open()
        }
        let studio = try await fixture.open(seam: ChunkSeam(at: [1: { gate.waitOnce() }]))
        let (source, options, out) = (fixture.source, fixture.options, fixture.out)
        let nextOut = fixture.package.folder.url.appending(path: "next.wav")
        let queue = DispatchQueue(label: "first export")
        let firstEnded = LockedBox<Bool>()
        let first = Task(executorPreference: queue) { @MainActor @Sendable in
            defer { firstEnded.value = true }
            return try await studio.export(source, options, to: out, replacing: nil)
        }
        await gate.entered()

        // No throw between `suspend` and `resume`: the release of a suspended queue is a crash.
        queue.suspend()
        studio.cancelExport()
        gate.open()
        await studio.endExport(.close)
        studio.environment.exportChunk = { nextGate.waitOnce() }
        let next = Task { try await studio.export(source, options, to: nextOut, replacing: nil) }
        await nextGate.entered()
        #expect(firstEnded.value == nil, "the first call ended before the second export started")
        queue.resume()

        await #expect(throws: StudioError.export(.cancelled)) { try await first.value }
        #expect(studio.exportJob != nil, "the late end cleared the slot of the second export")
        nextGate.open()
        _ = try await next.value
        #expect(studio.exportJob == nil)
        withExtendedLifetime(fixture) {}
    }
}
