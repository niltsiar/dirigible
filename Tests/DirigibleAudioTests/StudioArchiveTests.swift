import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A package with tracks t1 and t2 and three 24-bit pool WAVs: f1 and f2 on the tracks, f3 in the
/// pool only. The archive converts each of them.
struct ArchiveStudioFixture {
    let package: MixPackage
    var url: URL { package.url }

    @concurrent nonisolated static func make() async throws -> sending ArchiveStudioFixture {
        let package = try MixPackage()
        for (index, id) in (["f1", "f2", "f3"] as [FileID]).enumerated() {
            try package.addFile(id, channels: [sine(seconds: 1, rate: 48_000, frequency: 440 * Double(index + 1))])
        }
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 48_000)
        try package.addTrack("t2", clip: "c2", file: "f2", start: 0, offset: 0, length: 48_000)
        try package.session.write(to: package.url)
        return ArchiveStudioFixture(package: package)
    }

    @MainActor func open(_ hal: TestHAL = TestHAL([])) async throws -> Studio {
        let studio = try await Studio.open(url)
        studio.environment = .test(hal)
        return studio
    }

    /// The names in `Clips/`, also the hidden ones (a temporary file of a conversion).
    var clipsNames: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.appending(path: clipsFolderName).path)) ?? [])
            .sorted()
    }

    /// The names in `Backups/`.
    var backupNames: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.appending(path: "Backups").path)) ?? []).sorted()
    }

    /// The bytes of `session.xml` and of each file of `Clips/`.
    func contents() throws -> [String: Data] {
        var files = ["session.xml": try Data(contentsOf: url.appending(path: "session.xml"))]
        for name in clipsNames {
            files["Clips/\(name)"] = try Data(contentsOf: url.appending(path: "\(clipsFolderName)/\(name)"))
        }
        return files
    }

    /// The session on disk.
    func stored() throws -> Session { try Session(contentsOf: url) }
}

/// The studio archive job and the write gate of decision 0072 (run criteria C7, C14, C16, C19,
/// C21 (e), and C23 (window part)).
@MainActor
struct StudioArchiveTests {
    let gain = Gain(dB: -6)!

    @Test func anArchivedPackageOpensWithNoUnarchive() async throws {
        let fixture = try await ArchiveStudioFixture.make()
        try await Self.archiveOffMain(fixture.url, clearAttribute: false)
        let files = try fixture.contents()

        let studio = try await fixture.open()
        await studio.checkMedia()

        #expect(studio.isArchived)
        #expect(studio.missingMedia == [:])
        #expect(try fixture.contents() == files, "the open changed a file")
    }

    /// On exFAT, a crash in the rename of an unarchive leaves an empty WAV beside the FLAC. The open
    /// removes it, so the clip has its media, and the unarchive gives its samples.
    @Test func anEmptyWAVOfACrashDoesNotHideTheFLAC() async throws {
        let fixture = try await ArchiveStudioFixture.make()
        let wav = fixture.url.appending(path: "Clips/f1.wav")
        let data = try wavData(wav)
        try await Self.archiveOffMain(fixture.url, clearAttribute: false)
        try Data().write(to: wav)

        let studio = try await fixture.open()
        await studio.checkMedia()
        #expect(studio.missingMedia == [:])
        let report = try await studio.unarchive { _ in }

        #expect(report.converted == ["f1.wav", "f2.wav", "f3.wav"] && report.kept.isEmpty, "\(report)")
        #expect((try? wavData(wav)) == data, "the samples of the first WAV")
        #expect(try fixture.stored().archive == nil)
    }

    /// U41: a FLAC that an unarchive kept as damaged has no attribute, so the edits run.
    @Test func aFLACWithNoAttributeOpensAsAWorkingPackage() async throws {
        let fixture = try await ArchiveStudioFixture.make()
        try await Self.archiveOffMain(fixture.url, clearAttribute: true)
        let studio = try await fixture.open()
        let gain = gain

        #expect(!studio.isArchived)
        try studio.edit(ripple: false) { session throws(SessionError) in try session.setGain(gain, track: "t1") }
        #expect(fixture.clipsNames == ["f1.flac", "f2.flac", "f3.flac"])
    }

    /// C19 negative control: with no other job, the archive converts each file, and the unarchive
    /// gives each WAV back. Neither save keeps a backup (U19).
    @Test func theArchiveConvertsEachFileAndTheUnarchiveGivesThemBack() async throws {
        let fixture = try await ArchiveStudioFixture.make()
        let studio = try await fixture.open()
        let backups = fixture.backupNames
        let progress = ProgressValues()

        let report = try await studio.archive { progress.list.append($0) }

        #expect(report.converted == ["f1.wav", "f2.wav", "f3.wav"])
        #expect(fixture.clipsNames == ["f1.flac", "f2.flac", "f3.flac"])
        #expect(try fixture.stored().archive == .flac)
        #expect(studio.session.archive == .flac)
        #expect(studio.transport == .idle)
        await until("the last progress hop did not arrive") { progress.list.last == 1 }
        #expect(progress.list == progress.list.sorted(), "the progress goes down")

        let back = try await studio.unarchive { _ in }

        #expect(back.converted == ["f1.wav", "f2.wav", "f3.wav"])
        #expect(fixture.clipsNames == ["f1.wav", "f2.wav", "f3.wav"])
        #expect(try fixture.stored().archive == nil)
        #expect(fixture.backupNames == backups, "a package job kept a backup")
    }

    /// C19 (a): an export of this studio and a take of another studio make the archive busy.
    @Test func anArchiveIsBusyDuringAnExportOrATakeOfAnotherStudio() async throws {
        let a = try await ExportStudioFixture.make()
        let hal = TestHAL([a.mic])
        let gate = Gate()
        defer { gate.open() }
        let studioA = try await a.open(hal, seam: ChunkSeam(at: [1: { gate.waitOnce() }]))
        let export = Task { try await studioA.export(a.source, a.options, to: a.out, replacing: nil) }
        await gate.entered()

        await #expect(throws: StudioError.busy, "during an export") { try await studioA.archive { _ in } }
        gate.open()
        _ = try await export.value

        let b = try await ArchiveStudioFixture.make()
        let studioB = try await b.open()
        studioB.otherStudios = { [studioA] }
        let files = try b.contents()
        let host = try await StudioExportTests().start(.startTake, studioA, a)

        await #expect(throws: StudioError.busy, "during a take of another studio") {
            try await studioB.archive { _ in }
        }
        #expect(try b.contents() == files, "a refused archive changed a file")
        try await StudioExportTests().recordAndStop(studioA, hal, from: host)
    }

    /// C19 (d): `settle()` ends the job after the file in hand, starts no other file, and returns
    /// after the job ended. The package stays archived in part, and the next archive ends it.
    @Test func settleStopsTheArchiveAfterItsCurrentFile() async throws {
        let fixture = try await ArchiveStudioFixture.make()
        let studio = try await fixture.open()
        let backups = fixture.backupNames
        let gate = Gate()
        defer { gate.open() }
        let hold = ChunkSeam(at: [1: { gate.waitOnce() }])
        studio.environment.archiveBlock = { hold.step() }
        let job = Task { try await studio.archive { _ in } }
        await gate.entered()

        let settle = Task { await studio.settle() }
        await until("settle did not stop the job") { studio.archiveStop == .close }
        gate.open()
        await settle.value

        await #expect(throws: StudioError.archive(.cancelled)) { try await job.value }
        #expect(fixture.clipsNames == ["f1.flac", "f2.wav", "f3.wav"], "the job did not stop after its file")
        #expect(needsUnarchive(try fixture.stored()), "the package lost its attribute")
        #expect(studio.isArchived)
        #expect(fixture.backupNames == backups, "the close kept a backup of the archived session")

        _ = try await studio.archive { _ in }

        #expect(fixture.clipsNames == ["f1.flac", "f2.flac", "f3.flac"])
    }

    /// C19 (b): a take start in another studio ends the job at its next block check: the file in
    /// hand keeps its WAV, no temporary file stays, and the take starts.
    @Test func aTakeInAnotherStudioStopsTheArchiveAtItsNextBlock() async throws {
        let a = try await ExportStudioFixture.make()
        let hal = TestHAL([a.mic])
        let studioA = try await a.open(hal)
        let b = try await ArchiveStudioFixture.make()
        let studioB = try await b.open()
        let gate = Gate()
        defer { gate.open() }
        let hold = ChunkSeam(at: [1: { gate.waitOnce() }])
        studioB.environment.archiveBlock = { hold.step() }
        let job = Task { try await studioB.archive { _ in } }
        await gate.entered()
        studioA.otherStudios = { [studioB] }

        let start = Task { try await studioA.startTake(armed: ["t1"], devices: [a.mic], hostTimeNanos: takeStart) }
        await until("the take start waits for the archive thread") {
            studioA.transport == .recording(take: 1)
        }
        gate.open()

        await #expect(throws: StudioError.archive(.cancelled)) { try await job.value }
        #expect(studioB.archiveStop == .take)
        #expect(b.clipsNames == ["f1.wav", "f2.wav", "f3.wav"], "the file in hand changed its form")
        #expect(needsUnarchive(try b.stored()), "the package lost its attribute")
        _ = try await start.value
        try await StudioExportTests().recordAndStop(studioA, hal, from: takeStart)
    }

    /// C21 (e): the close of an archived window keeps no backup; after the unarchive it keeps one,
    /// with no attribute.
    @Test func theCloseOfAnArchivedWindowKeepsNoBackup() async throws {
        let fixture = try await ArchiveStudioFixture.make()
        let studio = try await fixture.open()
        let backups = fixture.backupNames
        _ = try await studio.archive { _ in }

        await studio.settle()

        #expect(fixture.backupNames == backups, "the close kept a backup of the archived session")

        _ = try await studio.unarchive { _ in }
        await studio.settle()

        let names = fixture.backupNames
        #expect(names.count == backups.count + 1, "the close of the working session kept no backup")
        for name in names {
            let text = try String(contentsOf: fixture.url.appending(path: "Backups/\(name)"), encoding: .utf8)
            #expect(!text.contains("archive="), "a backup holds the archive state")
        }
    }

    /// C23 window part: Save as Template copies out of an archived window with no unarchive.
    @Test func saveAsTemplateRunsOnAnArchivedStudio() async throws {
        let fixture = try await ArchiveStudioFixture.make()
        let studio = try await fixture.open()
        _ = try await studio.archive { _ in }
        let files = try fixture.contents()
        let target = fixture.package.folder.url.appending(path: "Show.dirigible")

        try await studio.saveTemplate(to: target)

        #expect(studio.isArchived)
        #expect(try fixture.contents() == files, "the copy changed a file of the window")
        let copied = try FileManager.default.contentsOfDirectory(atPath: target.appending(path: clipsFolderName).path)
        #expect(copied.allSatisfy { $0.hasSuffix(".wav") } && !copied.isEmpty, "the template holds a FLAC")
    }

    /// Archives the package with the library job off the main actor; with `clearAttribute`, saves
    /// the session again with no attribute (the state after an unarchive that kept a FLAC).
    @concurrent nonisolated static func archiveOffMain(_ url: URL, clearAttribute: Bool) async throws {
        var session = try Session(contentsOf: url)
        _ = try archivePackage(
            &session, in: url,
            save: { saved throws(SessionFileError) in
                try saved.write(to: url)
                return url
            })
        if clearAttribute {
            session.archive = nil
            try session.write(to: url)
        }
    }
}
