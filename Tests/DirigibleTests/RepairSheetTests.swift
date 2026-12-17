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

    func defaults() throws -> UserDefaults {
        let name = "RepairSheetTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// C13 and council D1: the first open has the two boxes off with the standard value; after a
    /// Repair press with boxes on, the next open has every box off and the last slider value. Fail:
    /// a box that starts on, and a slider value that the press forgot. The press stores no de-ess
    /// value (record 0086).
    @Test func defaultsAndLastValues() throws {
        let defaults = try defaults()
        let first = draft(defaults: defaults)
        #expect(!first.declip && !first.rumble && first.rumbleHertz == 80, "\(first)")

        var changed = first
        (changed.declip, changed.rumble, changed.rumbleHertz) = (true, true, 120)
        changed.remember(in: defaults)

        let second = draft(defaults: defaults)
        #expect(!second.declip && !second.rumble && second.rumbleHertz == 120, "\(second)")
        let stored = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("repair.") }
        #expect(stored.sorted() == ["repair.rumbleHz"], "\(stored)")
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

    /// C13: the title names the clip count. Fail: a title with no count.
    @Test func titleNamesTheClipCount() throws {
        let table = try stringsTable("en")
        func title(_ clips: [ClipID]) -> String { draft(clips).title { table[$0.rawValue] ?? $0.rawValue } }
        #expect(title(["c1"]) == "Repair Sound for 1 Clip")
        #expect(title(["c1", "c2", "c3"]) == "Repair Sound for 3 Clips")
    }

    /// C13 and C13 of run live-deess: the rows are in chain order, and the sheet has no de-ess row
    /// (record 0086: the De-ess section of the FX popover plays it live). Fail: rows in the order of
    /// the checkboxes of the CLI, and a de-ess row.
    @Test func rowsAreInChainOrder() {
        #expect(RepairDraft.Row.allCases.map(\.kind) == [.declip, .rumble])
        #expect(RepairDraft.Row.allCases.map(\.kind.rawValue) == RepairDraft.Row.allCases.map(\.kind.rawValue).sorted())
    }

    /// C13 and C19: the rumble max is min(300, the highest whole Hz under 0.45 x the rate), and the
    /// start is min(the last or the standard value, the max). Fail: 300 Hz at 600 Hz, and a row at
    /// a rate that takes no cutoff.
    @Test func rumbleMaxFollowsTheSessionRate() throws {
        for (rate, max) in [(48_000, 300), (667, 300), (666, 299), (600, 269), (45, 20)] {
            #expect(draft(rate: rate).rumbleMax == max, "rate \(rate)")
        }
        #expect(draft(rate: 44).rumbleMax == nil, "the rumble row is off at 44 Hz")
        let defaults = try defaults()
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
