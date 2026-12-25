import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// The texts of Reduce Bleed (decision 0087 D8, criterion C19): the name of the call track, the lines of the
/// refusals, and the counts of a render that skips clips.
struct ReduceBleedStringTests {
    let refusals: [DebleedRefusal] = [
        .ownTrack(clip: "c1"), .noAppTrack, .appTracks(["a", "b"]), .noTakeTime(clip: "c1"), .noReferenceTake(take: 1),
        .deviceLead(track: "room"), .noBleed, .noDriftFit, .media(file: "f1", fault: .missing),
        .media(file: "f1", fault: .short(10)), .media(file: "f1", fault: .unreadable), .severalTracks,
        .skipped(clip: "c1", reason: .noPair), .skipped(clip: "c1", reason: .overlap),
        .skipped(clip: "c1", reason: .noDriftFit), .ownRecording(clip: "c1"),
    ]

    /// C19: the texts of D8 read as they are in the record, and no refusal text, in any case of
    /// `DebleedRefusal`, says "failed" or "error": a refusal is a finding, not a fault of the app. Fail:
    /// a refusal that maps to no text, and a text with one of the two words.
    @Test func noRefusalSaysFailedOrError() throws {
        let table = try stringsTable("en")
        #expect(
            table[L10n.sheetDebleedNoBleed.rawValue]
                == "No bleed found. The guest isn't in this microphone track. Nothing changed.")
        #expect(
            table[L10n.sheetDebleedDrift.rawValue] == "The two tracks drift apart too much to align. Nothing changed.")
        #expect(
            table[L10n.sheetDebleedHost.rawValue]
                == "This track holds your voice, so Reduce Bleed would cut it. Choose the call track.")
        #expect(table[L10n.sheetDebleedOneTrack.rawValue] == "Select clips on one track.")
        #expect(
            table[L10n.sheetDebleedOwnRecording.rawValue]
                == "The chosen track holds only the recording of this microphone. Choose the call track.")
        for refusal in refusals {
            let text = try #require(table[L10n.debleedLine(refusal).rawValue], "\(refusal)")
            #expect(text.firstMatch(of: /(?i)\b(failed|error)\b/) == nil, "\(refusal): \(text)")
        }
        let all = L10n.allCases.filter { $0.rawValue.hasPrefix("sheet.debleed.") || $0.rawValue.hasPrefix("debleed.") }
        #expect(all.count == 32, "\(all.count) keys")
        for key in all {
            let text = try #require(table[key.rawValue], "\(key)")
            #expect(text.firstMatch(of: /(?i)\b(failed|error)\b/) == nil, "\(key): \(text)")
        }
    }

    /// C23: the sheet names its pop-up Call track, and no text of Reduce Bleed says "reference". Fail: a
    /// text with the old word.
    @Test func theSheetNamesTheCallTrack() throws {
        let table = try stringsTable("en")
        #expect(table[L10n.sheetDebleedReference.rawValue] == "Call track")
        #expect(table[L10n.sheetDebleedNoReferenceTake.rawValue] == "The call track has no recording of this take.")
        #expect(
            table[L10n.sheetDebleedMedia.rawValue] == "A file of the clip or of the call track is missing or damaged.")
        let named = table.filter { key, value in
            (key.hasPrefix("sheet.debleed.") || key.hasPrefix("debleed."))
                && value.firstMatch(of: /(?i)\breference\b/) != nil
        }
        #expect(named.isEmpty, "\(named.keys.sorted())")
    }

    /// C23: a run that reduced no clip says "Nothing changed." once and then each reason. A run that
    /// reduced a clip keeps its count, and a Repair Sound, with no count, has only the reasons. Fail:
    /// "Reduced bleed in 0 clips.".
    @Test func aRunThatChangedNothingSaysSo() throws {
        let table = try stringsTable("en")
        func result(_ reduced: Int?, noGuest: Int = 0, drift: Int = 0) -> String {
            L10n.debleedResult(reduced: reduced, noGuest: noGuest, overlap: 0, drift: drift) {
                table[$0.rawValue] ?? ""
            }
        }
        let guest = "1 clip had no guest speech."
        let far = "1 clip drifts too far from the call track to align."
        #expect(result(0, noGuest: 1) == "Nothing changed. \(guest)")
        #expect(result(0, drift: 1) == "Nothing changed. \(far)")
        #expect(result(0, noGuest: 1, drift: 1) == "Nothing changed. \(guest) \(far)")
        #expect(result(1, noGuest: 1) == "Reduced bleed in 1 clip. \(guest)")
        #expect(result(nil, noGuest: 1) == guest)
        #expect(result(nil, drift: 1) == far)
    }

    /// C19 and C20: the result names the clips that it reduced, and the clips that it skipped, each
    /// skipped count only when it is more than 0, with "1 clip" for one. A render that skipped each clip
    /// says that nothing changed. Fail: a skipped count of 0, a plural of 1, a second count on a render
    /// that skipped no clip, and a count of 0 reduced clips.
    @Test func resultCountsSkippedClips() throws {
        let table = try stringsTable("en")
        func result(_ reduced: Int, _ noGuest: Int, _ overlap: Int) -> String {
            L10n.debleedResult(reduced: reduced, noGuest: noGuest, overlap: overlap) { table[$0.rawValue] ?? "" }
        }
        #expect(result(2, 1, 0) == "Reduced bleed in 2 clips. 1 clip had no guest speech.")
        #expect(result(2, 0, 0) == "Reduced bleed in 2 clips.")
        #expect(result(1, 0, 0) == "Reduced bleed in 1 clip.")
        #expect(result(3, 2, 0) == "Reduced bleed in 3 clips. 2 clips had no guest speech.")
        #expect(result(2, 0, 1) == "Reduced bleed in 2 clips. 1 clip overlaps another clip with a different repair.")
        #expect(result(0, 2, 0) == "Nothing changed. 2 clips had no guest speech.")
        #expect(result(0, 0, 1) == "Nothing changed. 1 clip overlaps another clip with a different repair.")
        #expect(
            result(1, 1, 2)
                == "Reduced bleed in 1 clip. 1 clip had no guest speech. 2 clips overlap another clip with a different repair."
        )
    }

    /// A clip that a run skips for its drift has a text of its own, in the sheet and in the counts, for one
    /// clip and for more. Fail: "1 clip had no guest speech.", a false reason.
    @Test func aDriftSkipNamesTheDrift() throws {
        let table = try stringsTable("en")
        func result(_ reduced: Int?, noGuest: Int = 0, drift: Int) -> String {
            L10n.debleedResult(reduced: reduced, noGuest: noGuest, overlap: 0, drift: drift) {
                table[$0.rawValue] ?? ""
            }
        }
        let one = "1 clip drifts too far from the call track to align."
        let line = L10n.debleedLine(.skipped(clip: "c1", reason: .noDriftFit))
        #expect(table[line.rawValue] == one)
        #expect(result(nil, drift: 1) == one)
        #expect(result(nil, drift: 2) == "2 clips drift too far from the call track to align.")
        #expect(result(2, noGuest: 1, drift: 1) == "Reduced bleed in 2 clips. 1 clip had no guest speech. \(one)")
    }
}
