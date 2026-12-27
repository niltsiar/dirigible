import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// A Details value with no Return (record 0083 D7): each command that saves the typed values takes
/// it before it acts. Only Esc drops it.
extension TrackFXPopoverTests {
    /// Types `hertz` in the Low cut field of `t1`, which shows 80, and keeps the field edit open. No
    /// await comes after the key, so the caller gives its command while the value is a draft. The
    /// caller keeps the returned window: a view that goes away saves its draft.
    private func typeLowCut(_ hertz: Int, _ model: SessionWindow) async throws -> NSWindow {
        let (panel, lowCut) = try await details(model, field: "80")
        let editor = try await focus(lowCut, in: panel, model)
        editor.insertText(String(hertz), replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try #require(model.detailsDrafts["t1"]?[.highPass] == .highPass(hertz: hertz), "the typed value is a draft")
        return panel
    }

    private func savedLowCut(_ model: SessionWindow) throws -> Int? {
        try Session(contentsOf: model.url).track("t1")?.eq.highPass?.hertz
    }

    @Test func aTypedValueIsSavedAtTheClose() async throws {
        let (model, _) = try await model()
        let panel = try await typeLowCut(150, model)
        defer { withExtendedLifetime(panel) {} }

        await model.close()

        #expect(try savedLowCut(model) == 150)
    }

    @Test func aTypedValueIsSavedAtTheQuit() async throws {
        let (model, _) = try await model()
        let panel = try await typeLowCut(150, model)
        defer { withExtendedLifetime(panel) {} }

        await model.settle()

        #expect(try savedLowCut(model) == 150)
        await model.close()
    }

    /// A detached popover stays open during the play, so no close ends the field edit.
    @Test func aTypedValueIsSavedBeforeThePlay() async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 1, audio: true)
        let model = await app.open(package)
        let studio = try #require(await model.opened() ? model.studio : nil)
        let panel = try await typeLowCut(150, model)
        defer { withExtendedLifetime(panel) {} }

        model.run(.transport(.playStop))

        #expect(try eq(studio).highPass?.hertz == 150)
        await model.settleTransport()
        await studio.perform(.pause)
        await model.close()
    }

    @Test func aTypedValueIsSavedBeforeTheExportPanel() async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 1, audio: true)
        let model = await app.open(package)
        let studio = try #require(await model.opened() ? model.studio : nil)
        var heard: [Int?] = []
        app.chooseExport = { _, _, _, _, _, _, done in
            heard.append(studio.session.track("t1")?.eq.highPass?.hertz)
            done(nil)
        }
        let panel = try await typeLowCut(150, model)
        defer { withExtendedLifetime(panel) {} }

        model.run(.timeline(.export))

        #expect(try eq(studio).highPass?.hertz == 150)
        await until("the save panel shows") { !heard.isEmpty }
        #expect(heard == [150])
        await model.close()
    }

    /// An Inspector field that loses the focus commits its pane, also when the focus goes to an EQ
    /// field. That commit must keep the new EQ edit.
    @Test func anInspectorCommitKeepsAnOpenEQEdit() async throws {
        let (model, studio) = try await model()
        let panel = try await typeLowCut(150, model)
        defer { withExtendedLifetime(panel) {} }

        model.commitInspector()

        #expect(model.detailsDrafts["t1"]?[.highPass] == .highPass(hertz: 150))
        #expect(try eq(studio).highPass?.hertz == 80)
        await model.close()
    }
}
