import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// File > Revert To (decision 0043, criteria C18 and C19 of run 14). The menu shows `RevertMenu`
/// of the key window. The submenu itself is an on-screen check (`ax.swift dump`).
@Suite(.serialized) @MainActor struct RevertMenuTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let hal = CountingHAL()

    init() throws {
        folder = try TemporaryFolder()
        let source = try voiceFile(in: folder.url)
        app.chooseImport = { _, done in done(source) }
    }

    /// The bytes of `session` as a backup named for `seconds` in `package`.
    func plant(_ session: Session, at seconds: Int, in package: URL) throws -> Backup {
        let scratch = folder.url.appending(path: "backup-\(seconds).dirigible")
        try session.write(to: scratch)
        let backup = Backup(saved: Date(timeIntervalSince1970: TimeInterval(seconds)))
        let backups = package.appending(path: "Backups")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: scratch.appending(path: "session.xml"), to: backups.appending(path: backup.fileName))
        return backup
    }

    /// A key window of track `t1` on channel 1 of `duo`, with 3 backups planted before the open:
    /// a session with no track (oldest), with `t1` only, and with `t1` and `t9` (newest).
    func window() async throws -> (SessionWindow, Studio, [Backup]) {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 2, audio: true, device: "duo")
        var one = Session(sampleRate: 48_000)
        try one.addTrack("t1", name: "T1", layout: .mono)
        var two = one
        try two.addTrack("t9", name: "T9", layout: .mono)
        let planted = [
            try plant(Session(sampleRate: 48_000), at: 1_000_000_000, in: package),
            try plant(one, at: 1_000_000_600, in: package), try plant(two, at: 1_000_001_200, in: package),
        ]
        let (model, studio, _, _) = try await openLanes(app, package)
        studio.environment = hal.environment
        return (model, studio, planted)
    }

    /// C18: the items are on only while the window takes an edit.
    @Test func theItemsAreOffWhileBusy() async throws {
        #expect(!RevertMenu(nil).enabled, "no window")
        let (model, studio, _) = try await window()
        #expect(RevertMenu(model).enabled, "idle")

        model.armed = ["t1"]
        await model.record()
        #expect(studio.transport == .recording(take: 1))
        #expect(!RevertMenu(model).enabled, "recording")
        await model.stop()
        await until("the take ends") { studio.isIdle }
        #expect(RevertMenu(model).enabled, "idle after the take")

        let hold = Gate()
        defer { hold.open() }
        studio.environment.importStep = { hold.waitOnce() }
        model.run(TimelineCommand.importAudio)
        await until("the import holds") { hold.isHeld }
        #expect(!RevertMenu(model).enabled, "importing")
        hold.open()
        await until("the import ends") { model.importJob == nil }
        await model.close()
    }

    /// C18: a click reverts the key window as one undo entry, and VoiceOver hears the backup.
    @Test func aClickReverts() async throws {
        let (model, studio, planted) = try await window()
        let before = studio.session
        var heard: [String] = []
        model.chrome?.announce = { text, _ in heard.append(text) }

        model.revert(to: planted[0])
        // The window announces after the media check of the revert, so wait for the words too.
        await until("the revert ends") { studio.session.tracks.isEmpty && !heard.isEmpty }

        #expect(heard == [L10n.revertedTo.format(backupTitle(planted[0].saved))])
        #expect(model.alert == nil && model.canUndo)
        model.undo()
        #expect(studio.session == before, "Undo gives the state before the revert")
        await model.close()
    }
}
