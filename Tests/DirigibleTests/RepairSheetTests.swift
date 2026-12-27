import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// The values of the Repair Sound sheet (decision 0064, criterion C13).
struct RepairSheetTests {
    func draft(
        _ clips: [ClipID] = ["c1"], rate: Int = 48_000, defaults: UserDefaults? = nil
    ) -> RepairDraft {
        RepairDraft(clips: clips, sampleRate: rate, defaults: defaults)
    }

    /// C13: with no box on, Repair is off and the reason is "Turn on at least one repair."; with a
    /// box on, Repair is on with no reason. Fail: a Repair that is always on, and one that is off with
    /// no reason.
    @Test func repairIsOffWithAReasonWithNothingChecked() {
        var draft = draft()
        #expect(!draft.canRepair && draft.reason == .sheetRepairNone && draft.request == nil)
        #expect(L10n.sheetRepairNone.rawValue == "sheet.repair.none")
        draft.declip = true
        #expect(draft.canRepair && draft.reason == nil)
        draft.declip = false
        draft.rumble = true
        #expect(draft.canRepair && draft.request?.treatment.rumble == Rumble.standard)
    }

    /// C13 and C19: the rumble max is min(300, the highest whole Hz under 0.45 x the rate), and the
    /// start is min(the last or the standard value, the max). Fail: 300 Hz at 600 Hz, and a row at
    /// a rate that takes no cutoff.
    @Test func rumbleMaxFollowsTheSessionRate() throws {
        for (rate, max) in [(48_000, 300), (667, 300), (666, 299), (600, 269), (45, 20)] {
            #expect(draft(rate: rate).rumbleMax == max, "rate \(rate)")
        }
        #expect(draft(rate: 44).rumbleMax == nil, "the rumble row is off at 44 Hz")
        let preferences = TemporaryDefaults()
        let defaults = preferences.defaults
        var last = draft()
        (last.rumble, last.rumbleHertz) = (true, 300)
        last.remember(in: defaults)
        #expect(draft(rate: 600, defaults: defaults).rumbleHertz == 269)
        for rate in [600, 666, 45] {
            var edge = draft(rate: rate)
            (edge.rumble, edge.rumbleHertz) = (true, try #require(edge.rumbleMax))
            let treatment = try #require(edge.treatment)
            #expect(throws: Never.self, "the render refuses the top at \(rate) Hz") {
                try RepairSetup.check(treatment, rate: rate)
            }
        }
    }
}
