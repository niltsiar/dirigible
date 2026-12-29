import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The tag write of a finished MP3 in the export job slot of the studio (run complete-tags, C16).
@MainActor
struct StudioTagTests {
    /// An MP3 with no tag beside a package.
    struct Target {
        let url: URL
        let file: ConfirmedFile

        init(in folder: URL) throws {
            url = folder.appending(path: "show.mp3")
            try silentMP3.write(to: url)
            file = try #require(ConfirmedFile(at: url))
        }

        /// Checks that a stopped write left the bytes and the inode, and no temporary file.
        func expectNoWrite() throws {
            #expect(try Data(contentsOf: url) == silentMP3, "the bytes changed")
            #expect(ConfirmedFile(at: url) == file, "the file is another one")
            let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
            #expect(!names.contains { $0.hasSuffix(".tmp") }, "\(names)")
        }

        /// The IDs of the frames in the file.
        func frameIDs() throws -> [String] {
            let bytes = [UInt8](try Data(contentsOf: url))
            return try ID3FileTagTests.frames(Array(bytes[..<MP3TagWriterTests.tagEnd(bytes)])).frames.map(\.id)
        }
    }

    /// Starts a write that holds before its first block, when its temporary file exists, until `gate` opens.
    func heldWrite(
        _ studio: Studio, _ target: Target, _ gate: Gate, episode: Episode? = nil
    ) async throws -> Task<TagWriteReport, any Error> {
        let seam = ChunkSeam(at: [2: { gate.waitOnce() }])
        studio.environment.exportChunk = { seam.step() }
        let episode = try episode ?? ID3FileTagTests.episode(title: "New")
        let write = Task { try await studio.writeTags(episode, toMP3: target.url) }
        await gate.entered()
        return write
    }

    @Test func aTakeStartEndsATagWrite() async throws {
        let fixture = try await ExportStudioFixture.make()
        let hal = TestHAL([fixture.mic])
        let studio = try await fixture.open(hal)
        let target = try Target(in: fixture.package.folder.url)
        let gate = Gate()
        defer { gate.open() }
        let write = try await heldWrite(studio, target, gate)
        #expect(try fixture.package.temporaryFiles().count == 1, "the write is not in its copy")

        let start = Task { try await StudioExportTests().start(.startTake, studio, fixture) }
        await until("the take start did not end the write") { studio.exportStop == .take }
        gate.open()

        await #expect(throws: StudioError.tags(.cancelled)) { try await write.value }
        let host = try await start.value
        #expect(studio.exportStop == .take)
        try target.expectNoWrite()
        try await StudioExportTests().recordAndStop(studio, hal, from: host)
    }

    @Test func aTakeInAnotherWindowEndsATagWrite() async throws {
        let a = try await ExportStudioFixture.make()
        let hal = TestHAL([a.mic])
        let studioA = try await a.open(hal)
        let b = try await ExportStudioFixture.make()
        let studioB = try await b.open()
        studioA.otherStudios = { [studioB] }
        let target = try Target(in: b.package.folder.url)
        let gate = Gate()
        defer { gate.open() }
        let write = try await heldWrite(studioB, target, gate)

        let start = Task { try await StudioExportTests().start(.startTake, studioA, a) }
        await until("the take start did not end the write") { studioB.exportStop == .take }
        gate.open()

        await #expect(throws: StudioError.tags(.cancelled)) { try await write.value }
        let host = try await start.value
        try target.expectNoWrite()
        try await StudioExportTests().recordAndStop(studioA, hal, from: host)
    }

    @Test func aCloseEndsATagWrite() async throws {
        let fixture = try await ExportStudioFixture.make()
        let studio = try await fixture.open()
        let target = try Target(in: fixture.package.folder.url)
        let gate = Gate()
        defer { gate.open() }
        let write = try await heldWrite(studio, target, gate)

        let settle = Task { await studio.settle() }
        await until("settle did not end the write") { studio.exportStop == .close }
        gate.open()

        await #expect(throws: StudioError.tags(.cancelled)) { try await write.value }
        await settle.value
        try target.expectNoWrite()
    }

    @Test func aTagWriteShowsNoExport() async throws {
        let fixture = try await ExportStudioFixture.make()
        let studio = try await fixture.open()
        let target = try Target(in: fixture.package.folder.url)
        let gate = Gate()
        defer { gate.open() }
        let write = try await heldWrite(studio, target, gate)

        #expect(studio.writesTags && studio.exportProgress == nil && !studio.savesTemplate)
        await #expect(throws: StudioError.busy, "a second write") {
            try await studio.writeTags(ID3FileTagTests.episode(title: "Two"), toMP3: target.url)
        }
        gate.open()

        #expect(try await write.value == TagWriteReport(endTags: [], replacedTitles: [], replacedNumbers: []))
        #expect(try target.frameIDs() == ["TIT2", "TENC", "TCON", "PCST"])
        #expect(studio.exportJob == nil, "the slot is free")
    }

    /// An archive, an unarchive, and then the close with both jobs held.
    @Test func anArchiveAndAnUnarchiveRunBesideATagWrite() async throws {
        let fixture = try await ArchiveStudioFixture.make()
        let studio = try await fixture.open()
        let episode = try ID3FileTagTests.fullEpisode()
        let image = fixture.url.appending(path: try #require(episode.artwork).path)
        try FileManager.default.createDirectory(
            at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ID3FileTagTests.artwork.write(to: image)
        for archives in [true, false] {
            let target = try Target(in: fixture.package.folder.url)
            let gate = Gate()
            defer { gate.open() }
            let write = try await heldWrite(studio, target, gate, episode: episode)

            let report =
                if archives { try await studio.archive { _ in } } else { try await studio.unarchive { _ in } }

            #expect(report.converted.count == 3 && studio.isArchived == archives)
            #expect(studio.writesTags, "the write ended")
            gate.open()
            _ = try await write.value
            #expect(try target.frameIDs().contains("APIC"))
        }

        let target = try Target(in: fixture.package.folder.url)
        let (writeGate, archiveGate) = (Gate(), Gate())
        defer {
            writeGate.open()
            archiveGate.open()
        }
        let write = try await heldWrite(studio, target, writeGate, episode: episode)
        studio.environment.archiveBlock = { archiveGate.waitOnce() }
        let archive = Task { try await studio.archive { _ in } }
        await archiveGate.entered()

        let settle = Task { await studio.settle() }
        await until("settle did not end the write") { studio.exportStop == .close }
        writeGate.open()
        await until("settle did not stop the archive") { studio.archiveStop == .close }
        archiveGate.open()

        await #expect(throws: StudioError.tags(.cancelled)) { try await write.value }
        await #expect(throws: StudioError.archive(.cancelled)) { try await archive.value }
        await settle.value
        try target.expectNoWrite()
    }
}
