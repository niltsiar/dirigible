import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// `Studio.unusedFiles` and `Studio.removeUnusedFiles` (decision 0047, criteria C6b, C7, and C12
/// of run `2026-10-12-remove-unused-files`). Track t1 has clip A of file "used"; file `spare` has no
/// clip, and a stray WAV is in `Clips/`. The prune uses the real Trash: each test removes only the
/// Trash URLs of its report, and each file has a UUID name.
@MainActor
struct StudioPruneTests {
    let package: MixPackage
    let spare = FileID("spare-\(UUID().uuidString)")
    let stray = "stray-\(UUID().uuidString).wav"
    var clips: URL { package.url.appending(path: clipsFolderName) }

    init() throws {
        package = try MixPackage()
        try package.addFile("used", channels: [sine(seconds: 0.1, rate: 48_000)])
        try package.addFile(spare, channels: [sine(seconds: 0.1, rate: 48_000)])
        try package.addTrack("t1", clip: "A", file: "used", start: 0, offset: 0, length: 4_800)
        try package.session.write(to: package.url)
        try Data(count: 8).write(to: clips.appending(path: stray))
    }

    var spareName: String { "\(spare.rawValue).wav" }

    func open() async throws -> Studio {
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([]))
        return studio
    }

    func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: clips.appending(path: name).path) }

    /// Removes the Trash item of each moved file of `report`, and only those.
    func cleanUp(_ report: PruneReport?) {
        for moved in report?.moved ?? [] { try? FileManager.default.removeItem(at: moved.trashURL) }
    }

    /// C12: busy during an import and a level; nothing moves.
    @Test func busyRefused() async throws {
        let studio = try await open()
        let scan = try await studio.unusedFiles()
        try #require(scan.items.count == 2)

        for state in [
            Studio.Transport.importing(ImportRun(name: "x", kind: .file, flags: ImportFlags())), .leveling, .ducking,
        ] {
            studio.transport = state
            await #expect(throws: StudioError.busy) { try await studio.unusedFiles() }
            await #expect(throws: StudioError.busy) { try await studio.removeUnusedFiles(scan) }
        }
        studio.transport = .idle

        #expect(exists(spareName) && exists(stray) && studio.session.files[spare] != nil)
        await studio.settle()
    }

    /// Review item 2: an edit during the prune save uses the spare file. No file moves, no save
    /// failed, and the autosave of the edit writes it.
    @Test func editDuringSaveMovesNothing() async throws {
        let studio = try await open()
        let scan = try await studio.unusedFiles()
        let clip = Clip(id: "B", file: spare, start: 10_000, offset: 0, length: 4_800)
        studio.environment = .test(
            TestHAL([]),
            saveSession: { session, lock throws(SessionFileError) in
                await MainActor.run {
                    _ = try? studio.edit(ripple: false) { s throws(SessionError) in try s.place(clip, on: "t1") }
                }
                return try session.write(under: lock)
            })

        await #expect(throws: StudioError.unusedFiles(.changedDuringPrune)) { try await studio.removeUnusedFiles(scan) }

        #expect(studio.saveError == nil, "the save did not fail")
        #expect(exists(spareName) && exists(stray) && studio.session.files[spare] != nil)
        await studio.settle()
        let saved = try Session(contentsOf: package.url)
        #expect(saved.files[spare] != nil && saved.track("t1")?.clips.contains { $0.id == "B" } == true)
    }

    /// Review item 8: the new scan reads the clipboard of its turn of the write chain.
    @Test func confirmationReadsClipboardOfItsTurn() async throws {
        let studio = try await open()
        var copied = studio.session
        try copied.place(Clip(id: "B", file: spare, start: 10_000, offset: 0, length: 4_800), on: "t1")
        let own = Clipboard(try copied.excerpt(of: ["B"]), package: package.url, origin: studio.identity)
        let listed = try await studio.unusedFiles()
        let gate = AsyncGate()
        defer { gate.open() }
        studio.environment = .test(
            TestHAL([]),
            saveSession: { session, lock throws(SessionFileError) in
                await gate.wait()
                return try session.write(under: lock)
            })
        try studio.edit(ripple: false) { session throws(SessionError) in try session.renameTrack("t1", to: "Host") }
        await gate.entered()
        let box = ClipboardBox()

        let task = Task { try await studio.removeUnusedFiles(listed, clipboard: box.clipboard) }
        await until("the prune waits for its turn") { studio.writesWaiting > 0 }
        box.clipboard = own
        gate.open()
        let report = try await task.value
        defer { cleanUp(report) }

        #expect(report.moved.map(\.item.path) == [stray] && exists(spareName))
        await studio.settle()
    }

    @MainActor final class ClipboardBox { var clipboard: Clipboard? }
}
