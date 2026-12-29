import AppKit
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// The New Session form of the start window (decision 0027). An extension of `StartWindowTests`,
/// so these tests run serialized with the other start windows.
extension StartWindowTests {
    /// The default folder of `app`: `<temp>/Music/Dirigible`.
    var sessions: URL { folder.url.appending(path: "Music/Dirigible") }

    /// A scan result after a user edit keeps the typed name. The folder text shows that the
    /// result came.
    @Test func aTypedNameIsNotReplacedByTheFreeName() async throws {
        app.nameFormat = { "Episode \($0)" }
        app.showStart()
        let model = try #require(app.start?.model)

        model.edit("My show")
        await model.scanTask?.value

        #expect(model.folderText == "Music › Dirigible")
        #expect(model.name == "My show", "a scan result keeps the typed name")
        await closeAll(app)
    }

    /// Criterion C10: the first Create in the default folder makes that folder, and a Create in a
    /// missing chosen folder makes nothing. Each file check runs off the main actor (plan gate,
    /// item 4).
    @Test(arguments: [false, true])
    func createMakesOnlyTheDefaultFolder(chosen: Bool) async throws {
        try FileManager.default.createDirectory(
            at: sessions.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Its parent exists, so a one-level make of the chosen folder would work.
        let gone = folder.url.appending(path: "gone", directoryHint: .isDirectory)
        let onMain = OSAllocatedUnfairLock(initialState: [Bool]())
        app.exists = { url in
            onMain.withLock { $0.append(Thread.isMainThread) }
            return FileManager.default.fileExists(atPath: url.path)
        }
        let errors = OSAllocatedUnfairLock(initialState: [StudioError]())
        app.showError = { error in errors.withLock { $0.append(error) } }
        app.chooseFolder = { _, done in done(gone) }
        app.nameFormat = { "Episode \($0)" }
        app.showStart()
        let model = try #require(app.start?.model)
        await model.scanTask?.value
        if chosen {
            model.changeFolder()
            await model.scanTask?.value
            model.edit("typed")
        }

        model.create()
        await model.createTask?.value

        if chosen {
            let missing = errors.withLock { $0 }.contains {
                if case .file(.writeFailed(_, let code)) = $0 { code == ENOENT } else { false }
            }
            #expect(missing, "a Create in a missing chosen folder fails with ENOENT")
            #expect(
                !FileManager.default.fileExists(atPath: folder.url.appending(path: "gone").path),
                "the app makes no chosen folder")
            #expect(app.start?.window?.isVisible == true)
            #expect(model.name == "typed", "a failed Create keeps the typed name")
        } else {
            #expect(FileManager.default.fileExists(atPath: sessions.appending(path: "Episode 1.dirigible").path))
        }
        let calls = onMain.withLock { $0 }
        #expect(!calls.isEmpty && !calls.contains(true), "a file check runs off the main actor")
        await closeAll(app)
    }
}

/// The field editor of the name field when it has the focus.
@MainActor func nameEditor(in window: NSWindow) -> NSTextView? {
    window.contentView?.layoutSubtreeIfNeeded()
    guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor, editor.delegate is NSTextField
    else { return nil }
    return editor
}

/// Waits until the app gives the name field the focus, then takes the focus again when a field of a parallel
/// suite has the shared field editor. No await comes between the return and the keys of the caller.
@MainActor func waitForStartNameFocus(in window: NSWindow) async throws {
    var hadFocus = false
    let observation = watchFieldFocus(in: window) { _, _ in hadFocus = true }
    defer { observation.invalidate() }
    await until("the name field has the focus") { nameEditor(in: window) != nil || hadFocus }
    if nameEditor(in: window) == nil {
        // The name field is the only text field of the start window.
        window.makeFirstResponder(window.contentView.flatMap(firstEditableField))
    }
    try #require(nameEditor(in: window) != nil, "the name field takes the focus again")
}
