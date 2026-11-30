import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A take start ends Save as Template (T7).
extension StudioTemplateTests {
    /// T7: a take start in this window ends the copy, which throws `.template(.cancelled)` and
    /// leaves no package, no staging folder, and no lock file.
    @Test func aTakeStartEndsSaveTemplate() async throws {
        let fixture = try await ExportStudioFixture.make()
        let hal = TestHAL([fixture.mic])
        let gate = Gate()
        defer { gate.open() }
        let studio = try await fixture.open(hal, seam: heldSeam(gate))
        let target = fixture.package.folder.url.appending(path: "Show.dirigible")
        let save = Task { try await studio.saveTemplate(to: target) }
        await gate.entered()

        let start = Task {
            _ = try await studio.startTake(armed: ["t1"], devices: [fixture.mic], hostTimeNanos: takeStart)
        }
        await until("the take start did not end the copy") { studio.exportStop == .take }
        gate.open()

        await #expect(throws: StudioError.template(.cancelled)) { try await save.value }
        try await start.value
        #expect(studio.exportStop == .take)
        #expect(try names(fixture) == ["Mix.dirigible"], "no template, staging folder, or lock file")
        let input = SyntheticInput(hal, "mic")
        input.play(records([sine(seconds: 0.25, rate: 48_000)], layout: [1], rate: 48_000, hostStart: takeStart))
        await input.wait()
        try await studio.stopRecording()
    }

    /// T7: a take start ends the copy inside one file. The file is 34.56 MB and does not clone,
    /// so the copy makes one write for each MiB. The write seam holds write 3 until the take start
    /// has set the cancel flag; after it the copy makes at most one more write.
    @Test func aTakeStartEndsSaveTemplateInsideOneFile() async throws {
        let fixture = try await ExportStudioFixture.make { package in
            try package.addFile("long", channels: [[Float](repeating: 0.25, count: 48_000 * 240)])
            try package.session.place(
                Clip(id: "c2", file: "long", start: 480_000, offset: 0, length: 48_000), on: "t1")
        }
        let hal = TestHAL([fixture.mic])
        let studio = try await fixture.open(hal)
        let writes = LockedBox<Int>()
        let gate = Gate()
        defer { gate.open() }
        studio.environment.templateCanClone = { _, _ in false }
        studio.environment.templateWritten = { path, _ in
            guard path.hasSuffix("long.wav") else { return }
            let count = (writes.value ?? 0) + 1
            writes.value = count
            if count == 3 { gate.waitOnce() }
        }
        let target = fixture.package.folder.url.appending(path: "Show.dirigible")
        let save = Task { try await studio.saveTemplate(to: target) }
        await gate.entered()

        let start = Task {
            _ = try await studio.startTake(armed: ["t1"], devices: [fixture.mic], hostTimeNanos: takeStart)
        }
        // `endExport` sets `exportStop` and cancels the job in one main-actor turn.
        await until("the take start did not end the copy") { studio.exportStop == .take }
        gate.open()

        await #expect(throws: StudioError.template(.cancelled)) { try await save.value }
        try await start.value
        #expect((writes.value ?? 0) <= 4, "at most one write after the cancel flag, of 33")
        #expect(try names(fixture) == ["Mix.dirigible"], "no template, staging folder, or lock file")
        let input = SyntheticInput(hal, "mic")
        input.play(records([sine(seconds: 0.25, rate: 48_000)], layout: [1], rate: 48_000, hostStart: takeStart))
        await input.wait()
        try await studio.stopRecording()
    }

    /// T7: a take start in another window ends the copy of this window.
    @Test func aTakeInAnotherWindowEndsSaveTemplate() async throws {
        let a = try await ExportStudioFixture.make()
        let hal = TestHAL([a.mic])
        let studioA = try await a.open(hal)
        let b = try await ExportStudioFixture.make()
        let gate = Gate()
        defer { gate.open() }
        let studioB = try await b.open(seam: heldSeam(gate))
        let target = b.package.folder.url.appending(path: "Show.dirigible")
        let save = Task { try await studioB.saveTemplate(to: target) }
        await gate.entered()
        studioA.otherStudios = { [studioB] }

        let start = Task { try await StudioExportTests().start(.startTake, studioA, a) }
        await until("the take start did not end the copy") { studioB.exportStop == .take }
        gate.open()

        await #expect(throws: StudioError.templateYielded) { try await save.value }
        let host = try await start.value
        #expect(studioB.exportStop == .take)
        #expect(try names(b) == ["Mix.dirigible"], "no template, staging folder, or lock file")
        try await StudioExportTests().recordAndStop(studioA, hal, from: host)
    }

    /// T7: the disk check of a take in another window ends a copy to its volume, and the take
    /// runs on. The free space is 0 while the folder of the copy has more than the package.
    @Test func aTakeDiskCheckEndsSaveTemplateOnItsVolume() async throws {
        let a = try await ExportStudioFixture.make()
        let studioA = try await a.open()
        let folderB = LockedBox<URL>()
        studioA.environment.freeBytes = { _ in
            let names = folderB.value.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) }
            return (names?.count ?? 0) > 1 ? 0 : 100_000_000_000
        }
        try await studioA.startRecording(armed: ["t1"])
        let b = try await ExportStudioFixture.make()
        let gate = Gate()
        defer { gate.open() }
        let studioB = try await b.open(seam: heldSeam(gate))
        let target = b.package.folder.url.appending(path: "Show.dirigible")
        let save = Task { try await studioB.saveTemplate(to: target) }
        await gate.entered()
        studioA.otherStudios = { [studioB] }
        folderB.value = b.package.folder.url
        await until("the disk check did not end the copy") { studioB.exportStop == .take }
        gate.open()

        await #expect(throws: StudioError.templateYielded) { try await save.value }
        #expect(studioB.exportStop == .take)
        #expect(try names(b) == ["Mix.dirigible"], "no template, staging folder, or lock file")
        try? await Task.sleep(for: .milliseconds(300))
        #expect(studioA.transport == .recording(take: 1))
        try await studioA.stopRecording()
    }
}
