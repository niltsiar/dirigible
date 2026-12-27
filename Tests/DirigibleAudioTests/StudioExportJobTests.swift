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
}
