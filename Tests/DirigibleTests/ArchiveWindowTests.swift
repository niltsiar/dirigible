import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// The archive in the app (decision 0072, criteria C8 and C20 of run 2026-11-04-flac-archive). The
/// package has track t1 with a clip of f1, a 24-bit integer WAV (`ClipWriter`). The fixture with
/// `second` adds the unused pool file f2, so a Cancel after the first file leaves a mixed state.
@Suite(.serialized) @MainActor struct ArchiveWindowTests {
    let folder: TemporaryFolder
    let socketFolder: SocketFolder
    let app: AppDelegate

    init() throws {
        (folder, socketFolder) = (try TemporaryFolder(), try SocketFolder())
        app = AppDelegate(recordings: nil, agentSocket: socketFolder.socket)
    }

    func window(archived: Bool, second: Bool = false) async throws -> (SessionWindow, Studio, NSWindow) {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 1, audio: true)
        let (model, studio, window, _) = try await openLanes(app, package)
        if second {
            try FileManager.default.copyItem(
                at: package.appending(path: "Clips/f1.wav"), to: package.appending(path: "Clips/f2.wav"))
            try studio.edit(ripple: false) { (session: inout Session) throws(SessionError) in
                try session.addFile(AudioFile(id: "f2", path: "f2.wav", layout: .mono, length: 48_000))
            }
        }
        if archived { _ = try await studio.archive { _ in } }
        return (model, studio, window)
    }

    func clipNames(_ studio: Studio) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: studio.url.appending(path: "Clips").path)
            .filter { !$0.hasPrefix(".") }.sorted()
    }

    func buttons(_ view: NSView?) -> [NSButton] {
        guard let view else { return [] }
        return (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons)
    }

    /// Presses the button of the confirm sheet with `title`.
    func press(_ title: L10n, in window: NSWindow) async throws {
        try await confirm(in: window, title: title)
        await until("the confirm sheet closes") { window.attachedSheet == nil }
    }

    /// C8: Cancel during the sheet drops the edit, and the session stays archived (partly).
    @Test func cancelDuringTheSheetDropsTheEdit() async throws {
        let (model, studio, window) = try await window(archived: true, second: true)
        let hold = Gate()
        defer { hold.open() }
        studio.environment.archiveBlock = { hold.waitOnce() }

        app.timeline(.addMarker, event: nil, in: window)
        await until("the unarchive holds") { hold.isHeld }
        model.cancelPackageJob()
        hold.open()

        await until("the unarchive ends") { studio.archiveRun == nil }
        #expect(studio.session.markers.isEmpty && studio.isArchived)
        #expect(try clipNames(studio).filter { $0.hasSuffix(".flac") }.count == 1)
        let part = String(format: L10n.subtitleArchivedPart.text, 1, 2)
        await until("the subtitle gives the mixed state") { window.subtitle.contains(part) }
        await model.close()
    }

    /// C8: Record runs the unarchive and starts no take.
    @Test func recordUnarchivesAndStartsNoTake() async throws {
        let (model, studio, _) = try await window(archived: true)

        model.run(.record)

        await until("the unarchive ends") { !studio.isArchived && studio.archiveRun == nil }
        #expect(studio.session.recording == nil && !model.isTakeRunning)
        await model.close()
    }

    /// A second run after the unarchive shows the alert of an empty selection.
    @Test func recordOverSelectionUnarchivesAndRunsNoMore() async throws {
        let (model, studio, window) = try await window(archived: true)

        app.timeline(.recordSelection, event: nil, in: window)

        await until("the unarchive ends") { model.archiveShown?.kind == .unarchive }
        // A run that the unarchive started is before this task.
        await Task {}.value
        #expect(!studio.isArchived && studio.session.recording == nil && model.alert == nil)
        await model.close()
    }

    /// C8: a direct `Studio.edit` on an archived window gets the archived alert.
    @Test func aDirectEditGetsTheArchivedAlert() async throws {
        let (model, studio, _) = try await window(archived: true)

        model.edit(ripple: false) { (session: inout Session) throws(SessionError) in
            try session.renameTrack(TrackID("t1"), to: "New")
        }

        #expect(model.alert == .error(.archived))
        #expect(studio.session.tracks.first?.name == "T1" && studio.isArchived)
        await model.close()
    }

    /// C20 negative control: Cancel of the confirm sheet changes no file and keeps the menu title.
    @Test func cancelOfTheConfirmSheetChangesNoFile() async throws {
        let (model, studio, window) = try await window(archived: false)

        model.toggleArchive()
        try await press(.alertCancel, in: window)

        #expect(try clipNames(studio) == ["f1.wav"])
        #expect(!studio.isArchived && model.archiveMenuTitle == .menuFileArchive)
        await model.close()
    }

    /// A full disk has the text that says so, with no code. Another disk fault keeps its file and code.
    @Test func aFullDiskGetsItsOwnText() {
        let full = L10n.message(for: ArchiveFault.clip(.write(file: "a.wav", errno: ENOSPC)))
        let lost = L10n.message(for: ArchiveFault.clip(.write(file: "a.wav", errno: EIO)))

        #expect(full == L10n.errorSplitSpace.text)
        #expect(lost == L10n.errorArchiveClip.format("a.wav", 5))
    }

    /// C20 (d): Unarchive refuses at the need minus 1 with an alert that names both numbers, and runs
    /// at the need.
    @Test func unarchiveRefusesUnderTheNeed() async throws {
        let (model, studio, _) = try await window(archived: true)
        studio.environment.freeBytes = { _ in 0 }
        model.toggleArchive()
        await until("the refusal shows") { model.alert != nil }
        guard case .error(.archive(.space(let need, 0))) = model.alert else {
            Issue.record("no space refusal: \(String(describing: model.alert))")
            return
        }
        model.alert = nil

        studio.environment.freeBytes = { _ in need - 1 }
        model.toggleArchive()
        await until("the refusal shows") { model.alert != nil }
        #expect(model.alert == .error(.archive(.space(need: need, free: need - 1))))
        #expect(studio.isArchived)
        #expect(try clipNames(studio) == ["f1.flac"])
        model.alert = nil

        studio.environment.freeBytes = { _ in need }
        model.toggleArchive()
        await until("the unarchive ends") { !studio.isArchived && studio.archiveRun == nil }
        #expect(model.alert == nil)
        await model.close()
    }
}
