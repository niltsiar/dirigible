import AVFoundation
import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Observation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// Export run criteria 26 to 28: the export items, the media question, the report, and the
/// progress sheet, on a real session window. The save panel is manual check M1: the tests give
/// the app a panel that answers at once.
@Suite(.serialized) @MainActor struct ExportWindowTests {
    static let options = ExportOptions(format: .wav(.bits16), layout: .stereo, rate: .session)
    static let podcast = ExportOptions(format: .wav(.bits16), layout: .stereo, rate: .session, loudness: .podcast)
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let hal = CountingHAL()
    /// Frees the first chunk of a held export. A test that holds opens it in a `defer`.
    let release = Gate()
    /// The calls of the save panel.
    let panels = OSAllocatedUnfairLock(initialState: 0)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
        let (target, panels) = (
            ExportTarget(url: folder.url.appending(path: "mix.wav"), options: Self.options, confirmed: nil), panels
        )
        app.chooseExport = { _, _, _, _, _, _, done in
            panels.withLock { $0 += 1 }
            done(target)
        }
    }

    var out: URL { folder.url.appending(path: "mix.wav") }
    var target: ExportTarget { ExportTarget(url: out, options: Self.options, confirmed: nil) }
    var panelCalls: Int { panels.withLock { $0 } }

    func temporaryFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.url.path).filter { $0.hasSuffix(".tmp") }
    }

    /// A window of a package in `folder` (default: the test folder) with track `t1` on channel 1
    /// of `duo` (the counting HAL), and a clip of `f1`: 10 s of silence, 10 s of noise with `noise`, or
    /// a missing file with `audio: false`.
    func window(audio: Bool = true, noise: Bool = false, in folder: URL? = nil, app: AppDelegate? = nil)
        async throws -> (SessionWindow, Studio, NSWindow)
    {
        let package = try await timelinePackage(
            in: folder ?? self.folder.url, tracks: 1, seconds: 10, audio: audio, noise: noise)
        let model = await (app ?? self.app).open(package)
        let studio = try #require(await model.opened() ? model.studio : nil)
        studio.environment = hal.environment
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t1")
        }
        return (model, studio, try #require(model.window))
    }

    /// The first chunk waits for `release`; the other chunks take 2 s each, so a cancel ends it in a chunk.
    func hold(_ studio: Studio) {
        let (release, chunks) = (release, OSAllocatedUnfairLock(initialState: 0))
        studio.environment.exportChunk = {
            let first = chunks.withLock { count in
                count += 1
                return count == 1
            }
            if first {
                release.waitOnce()
            } else {
                Thread.sleep(forTimeInterval: 2)
            }
        }
    }

    /// Criterion 28 and probe S1 on the production window: the sheet attaches, the close button
    /// is off, and the sheet Cancel ends the export with no file and no alert.
    @Test func theProgressSheetShowsAndCancels() async throws {
        let (model, studio, window) = try await window()
        hold(studio)
        defer { release.open() }
        let (source, target) = (try #require(model.source(of: .session, in: studio)), target)
        let export = Task { await model.run(source, target, studio) }

        await until("the progress sheet shows") { window.attachedSheet != nil }
        #expect(window.standardWindowButton(.closeButton)?.isEnabled == false)
        let sheet = try #require(window.attachedSheet)
        try #require(sheetButton(cancel: true, in: sheet)).performClick(nil)
        release.open()
        await export.value

        #expect(studio.exportProgress == nil)
        #expect(model.alert == nil)
        #expect(!FileManager.default.fileExists(atPath: out.path))
        #expect(try temporaryFiles() == [])
        await until("the sheet goes") { window.attachedSheet == nil }
        await model.close()
    }

    /// Criterion 28: the Record button of the sheet starts a take; the export stops with no file
    /// and no alert, and the sheet goes. The take goes on and gets its clip.
    @Test func recordInTheProgressSheetStartsATake() async throws {
        let (model, studio, window) = try await window()
        hold(studio)
        defer { release.open() }
        let (source, target) = (try #require(model.source(of: .session, in: studio)), target)
        let export = Task { await model.run(source, target, studio) }
        await until("the progress sheet shows") { window.attachedSheet != nil }

        let sheet = try #require(window.attachedSheet)
        try #require(sheetButton(cancel: false, in: sheet)).performClick(nil)
        release.open()
        await export.value
        await until("the take starts") { studio.transport == .recording(take: 1) }

        #expect(studio.exportProgress == nil)
        #expect(model.alert == nil)
        #expect(!FileManager.default.fileExists(atPath: out.path))
        #expect(try temporaryFiles() == [])
        await until("the sheet goes") { window.attachedSheet == nil }
        await hal.feed(seconds: 0.5)
        await model.stop()
        await until("the take finalizes") { studio.transport == .idle }
        #expect(studio.session.track("t1")?.clips.contains { $0.file != "f1" } == true)
        await model.close()
    }

    /// Code gate 1, item 2: Record in window A ends the export of window B before the take
    /// starts, and B tells why. The app gives each studio the studios of the other windows.
    @Test func recordInAnotherWindowEndsTheExport() async throws {
        let (modelA, studioA, _) = try await window()
        let other = folder.url.appending(path: "b")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let (modelB, studioB, _) = try await window(in: other)
        hold(studioB)
        defer { release.open() }
        let targetB = ExportTarget(url: other.appending(path: "mix.wav"), options: Self.options, confirmed: nil)
        let source = try #require(modelB.source(of: .session, in: studioB))
        let export = Task { await modelB.run(source, targetB, studioB) }
        await until("B exports") { studioB.exportProgress != nil }

        let record = Task { await modelA.record() }
        release.open()
        await record.value
        await export.value

        #expect(studioA.transport == .recording(take: 1))
        #expect(modelB.alert == .error(.exportYielded))
        #expect(!FileManager.default.fileExists(atPath: targetB.url.path))
        await hal.feed(seconds: 0.5)
        await modelA.stop()
        await until("the take finalizes") { studioA.transport == .idle }
        await modelA.close()
        await modelB.close()
    }

    /// An export that does not end, as on a disk that hangs, covers the window with its sheet, but not
    /// while a take of that window records (decision 0019).
    @Test func aTakeHidesTheSheetOfAHeldExport() async throws {
        let (model, studio, _) = try await window()
        hold(studio)
        defer { release.open() }
        studio.environment.jobEndLimit = .milliseconds(50)
        let (source, target) = (try #require(model.source(of: .session, in: studio)), target)
        let export = Task { await model.run(source, target, studio) }
        await until("the export runs") { studio.exportProgress != nil }
        #expect(model.showsExportSheet)

        let record = Task { await model.record() }

        await until("the held export holds the take start") { studio.transport == .recording(take: 1) }
        #expect(studio.exportProgress != nil, "the export ended, so nothing was held")
        #expect(!model.showsExportSheet)
        release.open()
        await record.value
        await export.value
        await model.stop()
        await model.close()
    }

    /// A held export that throws during a take shows its alert after Stop, so no modal alert covers the
    /// recording (decision 0019). With no take, the alert shows at once.
    @Test(arguments: [true, false])
    func aHeldExportThatThrowsWaitsForTheEndOfTheTake(records: Bool) async throws {
        let (model, studio, _) = try await window()
        hold(studio)
        defer { release.open() }
        studio.environment.jobEndLimit = .milliseconds(50)
        let (source, target) = (try #require(model.source(of: .session, in: studio)), target)
        let export = Task { await model.run(source, target, studio) }
        await until("the export runs") { studio.exportProgress != nil }
        if records {
            Task { await model.record() }
            await until("the held export holds the take start") { studio.transport == .recording(take: 1) }
        }

        // The end that a take in another window gives this export.
        studio.yieldedExport = studio.exportNumber
        studio.cancelExport()
        release.open()
        await export.value

        #expect(model.alert == (records ? nil : .error(.exportYielded)))
        #expect(studio.transport == (records ? .recording(take: 1) : .idle))
        await model.stop()
        await until("the take finalizes") { studio.transport == .idle }
        #expect(model.alert == .error(.exportYielded))
        model.alert = nil
        #expect(model.alert == nil)
        await model.close()
    }

    /// Two windows record with Input Levels and Monitor Track on, each beside its own export that does
    /// not end. Quit ends both takes, starts no monitor again, and then waits for the exports (decision
    /// 0014). The settle order of the windows is random, so each window holds an export.
    @Test func aQuitEndsEachTakeBeforeAHeldExport() async throws {
        let gates = [Gate(), Gate()]
        defer { for gate in gates { gate.open() } }
        var (models, studios): ([SessionWindow], [Studio]) = ([], [])
        var tasks: [Task<Void, Never>] = []
        for (index, gate) in gates.enumerated() {
            let parent = folder.url.appending(path: "\(index)")
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let (model, studio, _) = try await window(in: parent)
            studio.environment.exportChunk = { gate.waitOnce() }
            studio.environment.jobEndLimit = .milliseconds(50)
            let target = ExportTarget(url: parent.appending(path: "mix.wav"), options: Self.options, confirmed: nil)
            let source = try #require(model.source(of: .session, in: studio))
            tasks.append(Task { await model.run(source, target, studio) })
            await gate.entered()
            models.append(model)
            studios.append(studio)
        }
        for (model, studio) in zip(models, studios) {
            tasks.append(Task { await model.record() })
            await until("a held export holds the take start") { studio.transport == .recording(take: 1) }
            (model.monitoring, model.listened) = (true, ["t1"])
            await until("t1 has no listener") { studio.listeners["duo"] != nil }
        }
        var reply: Bool?
        app.confirmQuit = { _, _, _ in true }
        app.replyToTerminate = { reply = $0 }

        #expect(app.applicationShouldTerminate(NSApp) == .terminateLater)

        await until("a held export holds the end of a take") {
            studios.allSatisfy { $0.lastTake != nil && $0.transport == .idle }
        }
        #expect(studios.allSatisfy { $0.lastTake?.end == .requested })
        for (model, studio) in zip(models, studios) {
            // The round that the end of a take starts.
            await model.updateMonitor()
            #expect(studio.monitors.isEmpty, "the end of the take opened the microphone again")
            #expect(studio.listeners.isEmpty, "Monitor Track plays on")
        }
        #expect(reply == nil, "Quit did not wait for the exports")
        for gate in gates { gate.open() }
        await until("Quit replies") { reply != nil }
        #expect(reply == true)
        for task in tasks { await task.value }
        for model in models { await model.close() }
    }

    /// From the click on Save to the job of the Studio, an agent edit is refused: the file has the session
    /// of the click.
    @Test(arguments: [false, true]) func noEditRunsBetweenSaveAndTheExport(stems: Bool) async throws {
        let (model, studio, _) = try await window()
        let folder = folder.url.appending(path: "Stems")
        let options = StemOptions(format: .wav(.bits16), layout: .mono, rate: .session)
        app.chooseStemsExport = { _, _, _, _, _, done in
            done(StemsTarget(folder: folder, grouping: .track, options: options))
        }

        // The panel of the test answers at once, so this turn is the turn of the click.
        if stems { await model.exportStems() } else { await model.export(.session) }
        #expect(studio.exportProgress == nil, "the export started before the check")
        #expect(app.agentTargets().first { $0.studio === studio }?.editBusy == .dialog)

        await until("the export ends") {
            FileManager.default.fileExists(atPath: stems ? folder.path : out.path) && studio.exportProgress == nil
        }
        #expect(model.exportStep == nil)
        await until("the sheet goes") { model.window?.attachedSheet == nil }
        #expect(app.agentTargets().first { $0.studio === studio }?.editBusy == nil)
        await model.close()
    }

    /// Criterion 27: a file with a fault in the range asks first, with its path. Cancel ends the
    /// flow with no panel. Export opens the panel, and the report names the file.
    @Test func aMissingFileAsksFirst() async throws {
        let (model, studio, _) = try await window(audio: false)

        await model.export(.session)

        guard case .asking(_, let faults, let panel) = model.exportStep else {
            Issue.record("No question: \(String(describing: model.exportStep))")
            return
        }
        #expect(faults == ["f1": .missing] && panel == .mix)
        #expect(model.exportQuestionPaths == ["f1.wav"])
        #expect(panelCalls == 0)
        model.answerExportQuestion(export: false)
        #expect(model.exportStep == nil && panelCalls == 0)

        await model.export(.session)
        model.answerExportQuestion(export: true)
        #expect(panelCalls == 1)
        await until("the report shows") { model.alert != nil }
        #expect(model.alert == .exported(["f1.wav"], nil))
        #expect(FileManager.default.fileExists(atPath: out.path) && studio.exportProgress == nil)
        await model.close()
    }

    /// Criterion 27: with no fault, Export goes to the panel at once, and a clean export shows no
    /// alert.
    @Test func aWholeSessionExportsWithNoQuestion() async throws {
        let (model, studio, _) = try await window()

        await model.export(.session)

        #expect(panelCalls == 1)
        await until("the export ends") {
            FileManager.default.fileExists(atPath: out.path) && studio.exportProgress == nil
        }
        #expect(model.exportStep == nil)
        #expect(model.alert == nil)
        #expect(try #require(model.exportReport).report == nil, "an export with Off has no loudness report")
        let file = try AVAudioFile(forReading: out)
        #expect(file.length == 480_000 && file.fileFormat.channelCount == 2)
        await model.close()
    }
}

/// A button of the progress sheet: Cancel has the Escape key (`.cancelAction`), Record has no
/// key. SwiftUI gives the buttons no accessibility label, so the key tells them apart.
@MainActor func sheetButton(cancel: Bool, in sheet: NSWindow) -> NSButton? {
    func buttons(_ view: NSView) -> [NSButton] {
        (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons)
    }
    sheet.contentView?.layoutSubtreeIfNeeded()
    return sheet.contentView.map(buttons)?.first { !($0 is GrantCheckbox) && ($0.keyEquivalent == "\u{1b}") == cancel }
}
