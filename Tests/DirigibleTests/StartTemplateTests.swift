import AppKit
import DirigibleAudio
import DirigibleCore
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The Template pop-up of the New Session form and a create from a template (decision 0079, T9,
/// T15, T19). An extension of `StartWindowTests`, so these tests run serialized with the other start
/// windows.
extension StartWindowTests {
    var templates: URL { sessions.appending(path: "Templates") }

    /// An app with the preferences of the test, so a stored template does not leak into another test.
    func appWithDefaults() -> AppDelegate {
        let app = AppDelegate(recordings: nil, defaults: preferences.defaults, defaultFolder: sessions)
        app.nameFormat = { "Episode \($0)" }
        return app
    }

    /// A template package `name` in `Templates/` with `tracks` tracks.
    @discardableResult
    func makeTemplate(_ name: String, tracks: Int = 2, files: Int = 1) async throws -> URL {
        let stage = try TemporaryFolder(in: folder.url)
        let made = try await timelinePackage(in: stage.url, tracks: tracks, seconds: 1, audio: true)
        try FileManager.default.createDirectory(at: templates, withIntermediateDirectories: true)
        let target = templates.appending(path: "\(name).dirigible")
        try FileManager.default.moveItem(at: made, to: target)
        if files == 2 {
            // A second pool file on track t1, so a copy has a file after the first one.
            let clips = target.appending(path: "Clips")
            try FileManager.default.copyItem(at: clips.appending(path: "f1.wav"), to: clips.appending(path: "f2.wav"))
            var session = try Session(contentsOf: target)
            try session.addFile(AudioFile(id: "f2", path: "f2.wav", layout: .mono, length: 48_000))
            try session.place(Clip(id: ClipID("c-f2"), file: "f2", start: 96_000, offset: 0, length: 48_000), on: "t1")
            try session.write(to: target)
        }
        return target
    }

    func startModel(_ app: AppDelegate) async throws -> StartModel {
        app.showStart()
        let model = try #require(app.start?.model)
        await model.scanTask?.value
        await model.templatesTask?.value
        return model
    }

    func controls(in view: NSView) -> [NSView] {
        view.subviews.flatMap { sub in
            ((sub is NSButton || sub is NSPopUpButton || sub is NSProgressIndicator) ? [sub] : []) + controls(in: sub)
        }
    }

    /// T9: Create with a template opens a session with its tracks.
    @Test func createWithATemplateOpensItsTracks() async throws {
        let app = appWithDefaults()
        let a = try await makeTemplate("Alpha", tracks: 2)
        let model = try await startModel(app)
        model.choose(.template(a))
        model.edit("Ep")

        model.create()
        await model.createTask?.value

        let url = sessions.appending(path: "Ep.dirigible")
        #expect(
            try Session(contentsOf: url).tracks.map(\.id.rawValue) == ["t1", "t2"], "the new package has the tracks")
        #expect(app.windows[packageIdentity(url)] != nil, "Create opens the session window")
        #expect(app.start == nil)
        await closeAll(app)
    }

    /// The start form of `app` with a create from a template of two files, whose copy waits in its
    /// first file until the test opens the gate.
    func heldCreate(
        _ app: AppDelegate, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> (StartModel, Gate) {
        let template = try await makeTemplate("Alpha", files: 2)
        let hold = Gate()
        app.copyJobs.environment.templateBeforeCopy = { _ in hold.waitOnce() }
        let model = try await startModel(app)
        model.choose(.template(template))
        model.edit("Ep")
        model.create()
        await until("the copy holds in its first file", sourceLocation: sourceLocation) { hold.isHeld }
        return (model, hold)
    }

    /// T19: Cancel ends the copy; no package, no window, no alert, and the form shows again.
    @Test func cancelOfATemplateCreateMakesNothing() async throws {
        let app = appWithDefaults()
        var errors: [StudioError] = []
        app.showError = { errors.append($0) }
        let (model, hold) = try await heldCreate(app)
        defer { hold.open() }

        model.cancelCreate()
        hold.open()
        await model.createTask?.value

        let names = try FileManager.default.contentsOfDirectory(atPath: sessions.path).sorted()
        #expect(names == ["Templates"], "no package, staging folder, or lock file: \(names)")
        #expect(app.windows.isEmpty, "no window opens")
        #expect(app.start?.window?.isVisible == true && !model.creating, "the form shows again")
        #expect(errors.isEmpty, "a cancel shows no alert")
        await closeAll(app)
    }

    /// Code gate 1, item 8: a pick that comes while the rescan runs is the choice that stays, also None.
    @Test func aPickDuringARescanWins() async throws {
        let app = appWithDefaults()
        let a = try await makeTemplate("Alpha")
        let b = try await makeTemplate("Bravo")
        let model = try await startModel(app)
        model.choose(.template(a))

        model.scanTemplates()
        model.choose(.template(b))
        await model.templatesTask?.value
        #expect(model.template == b, "the pick of Bravo stays")

        model.scanTemplates()
        model.choose(.none)
        await model.templatesTask?.value
        #expect(model.template == nil, "the pick of None stays")
        await closeAll(app)
    }
}
