import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The end rule of a refused episode draft (code gate 2 of the episode run), as an AppKit
/// formatter: the draft holds the focus until the user corrects it or presses Esc.
extension InspectorTests {
    /// An undo or an MCP edit of the stored value leaves an open draft alone. Its save is one undo entry,
    /// so Undo gives the changed value back.
    @Test func anOpenDraftWinsOverAChangedValue() async throws {
        let (model, studio, window, _) = try await open(try await package())
        model.showEpisodeInfo()
        _ = try await episodeFields(window)
        model.typeEpisode("A", in: .title)
        model.commitEpisode()
        model.typeEpisode("AB", in: .title)
        model.undo()
        #expect(studio.session.episode.title == nil, "the undo removed A")
        model.typeEpisode("ABC", in: .title)
        #expect(model.episodeDraft == EpisodeDraft(field: .title, shown: "A", text: "ABC"), "the same draft")
        model.episodeDraft = EpisodeDraft(field: .title, shown: "A", text: "AB")
        model.commitEpisode()
        #expect(studio.session.episode.title?.text == "AB" && model.episodeDraft == nil, "the draft is saved")
        model.undo()
        #expect(studio.session.episode.title == nil, "one Undo gives the changed value")
        await model.close()
    }

    /// Opens a window whose track records from `duo`, refuses "0" in Number, and starts a take:
    /// the take disables the pane.
    func refusedNumberInATake(_ hal: CountingHAL) async throws -> (SessionWindow, Studio) {
        let (model, studio, window, _) = try await open(try await package(device: "duo"))
        studio.environment = hal.environment
        model.showEpisodeInfo()
        _ = try await episodeFields(window)
        model.typeEpisode("0", in: .number)
        model.commitEpisode()
        await model.record()
        #expect(studio.transport == .recording(take: 1) && !model.canEdit)
        return (model, studio)
    }

    /// Fix check: Stop and Quit during a take stops the take; the refused draft goes.
    @Test func quitDuringATakeDropsTheRefusedDraft() async throws {
        let hal = CountingHAL()
        let (model, studio) = try await refusedNumberInATake(hal)
        app.confirmQuit = { _, _, _ in true }
        // The reply goes to the test, not to AppKit, so the test process does not quit.
        var reply: Bool?
        app.replyToTerminate = { reply = $0 }
        #expect(app.applicationShouldTerminate(NSApp) == .terminateLater)
        await until("Quit replies") { reply != nil }
        #expect(reply == true && studio.transport == .idle, "Quit stops the take and quits")
        #expect(model.episodeDraft == nil)
        await model.close()
        await until("the device is free") { hal.isFree }
    }
}
