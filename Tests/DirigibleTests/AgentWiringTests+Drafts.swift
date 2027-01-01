import AppKit
import DirigibleCore
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleMCP

/// The sheets of the tools as dialogs for an agent (decision 0049).
extension AgentWiringTests {
    enum Draft: CaseIterable { case noise, repair, bleed, duck, sync, transcribe, takeTime, correctAll }

    /// Sets the draft of a tool as its command does, or clears it.
    private func setDraft(
        _ draft: Draft, _ on: Bool, _ model: SessionWindow, _ session: Session, map: TakeMap
    ) throws {
        switch draft {
        case .noise:
            model.denoiseDraft = on ? DenoiseDraft(clips: ["c1"], in: session, defaults: nil, region: nil) : nil
        case .repair: model.repairDraft = on ? RepairDraft(clips: ["c1"], sampleRate: 48_000, defaults: nil) : nil
        case .bleed: model.debleedDraft = on ? ReduceBleedDraft(clips: ["c1"], in: session, map: map) : nil
        case .duck: model.duckDraft = on ? DuckDraft(roles: session) : nil
        case .sync: model.syncDraft = on ? SyncDraft(clip: "c1", in: session) : nil
        case .transcribe:
            let track = TranscribeDraft.Choice(id: "t1", name: "T1", words: 0)
            model.transcribe.draft =
                on ? TranscribeDraft(tracks: [track], selected: nil, onDisk: [], language: .automatic) : nil
        case .takeTime: model.takeTimeDraft = on ? TakeTimeDraft(takes: [1], take: 1) : nil
        case .correctAll:
            let correction = TranscriptCorrection(track: "t1", occurrences: [], texts: ["cloud"])
            correction.list = try CorrectAllList("cloud", to: "Claude")
            model.transcriptCorrection = on ? correction : nil
        }
    }

    /// A draft refuses an agent edit, export, and take from the turn that sets it: its sheet attaches later,
    /// or waits behind the progress sheet of an unarchive.
    @Test(arguments: Draft.allCases) func aDraftIsADialogBeforeItsSheet(draft: Draft) async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 2, seconds: 1)
        let (model, studio, window, _) = try await openLanes(app, package)
        func causes() throws -> [AgentBusy?] {
            let target = try #require(app.agentTargets().first)
            return [target.editBusy, target.sheetCause()]
        }
        #expect(try causes() == [nil, nil])

        try setDraft(draft, true, model, studio.session, map: studio.takeMap.map)

        try #require(model.draftShowing && window.attachedSheet == nil, "the sheet is there already")
        #expect(try causes() == [.dialog, .dialog])
        try setDraft(draft, false, model, studio.session, map: studio.takeMap.map)
        #expect(try causes() == [nil, nil])
        await model.close()
    }
}
