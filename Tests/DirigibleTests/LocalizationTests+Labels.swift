import Foundation
import Testing

@testable import DirigibleApp

/// The checks of the labels, the buttons, and the help notes: a button is a verb of one or two words, a
/// form label has sentence case, and a Settings help line holds one fact.
extension LocalizationTests {
    /// ui-audit A4: a button that a sheet, an alert, or a banner shows is a verb of one or two words.
    @Test func buttonTextsHaveAtMostTwoWords() throws {
        let english = try stringsTable("en")
        #expect(buttonKeys.allSatisfy { english[$0] != nil }, "a key of the list is not in the table")
        let long = buttonKeys.filter { (english[$0] ?? "").split(separator: " ").count > 2 }
        #expect(long == [], "buttons of three words or more")
    }

    /// The label of a form row keeps its capitals for the first word and for names only: sentence case.
    @Test func formLabelsUseSentenceCase() throws {
        let english = try stringsTable("en")
        #expect(formLabelKeys.allSatisfy { english[$0] != nil }, "a key of the list is not in the table")
        let values = Dictionary(uniqueKeysWithValues: formLabelKeys.map { ($0, english[$0] ?? "") })
        #expect(caseProblems(values) == [])
    }

    @Test func caseCheckerFindsAnInnerCapitalAndKeepsNames() {
        let values = [
            "a": "Fade In", "b": "Let Agents Edit Open Sessions", "c": "Fade in", "d": "Episode URL",
            "e": "Reference track",
        ]
        #expect(caseProblems(values) == ["a: In", "b: Agents Edit Open Sessions"])
    }

    /// A help line of Settings and the Sync note give one fact in one sentence, with no colon and no
    /// word that a track name can hold.
    @Test func settingsHelpAndSyncNotesHoldOneFact() throws {
        let english = try stringsTable("en")
        #expect(noteKeys.allSatisfy { english[$0] != nil }, "a key of the list is not in the table")
        let values = Dictionary(uniqueKeysWithValues: noteKeys.map { ($0, english[$0] ?? "") })
        #expect(noteProblems(values) == [])
    }

    @Test func noteCheckerFindsEachTellAndKeepsOneSentence() {
        let tells = [
            "a": "Off. Agents can edit only closed sessions.", "b": "No call track: the first track is chosen.",
        ]
        #expect(noteProblems(tells) == ["a: a second sentence", "b: a colon", "b: the word call"])
        #expect(noteProblems(["c": "Paste it in Terminal, then start the agent."]) == [])
    }
}

/// The label of each form row: the Clip form, Settings, and the sheets. A button, a menu item, a tab,
/// and a sheet title keep title case, so none is here.
private let formLabelKeys = [
    "inspector.gain", "inspector.fade.in", "inspector.fade.out", "inspector.gain.playhead",
    "settings.language", "settings.pre.roll", "settings.waveform.range", "settings.agents",
    "sheet.sync.reference", "sheet.sync.drift", "sheet.duck.speech", "sheet.duck.music", "sheet.duck.depth",
    "sheet.take.time.take", "sheet.take.time.field", "panel.stems.group", "panel.export.format",
    "panel.export.bits", "panel.export.rate", "panel.export.bitrate", "episode.url", "episode.feed.url",
    "secondCopy.setting",
]

/// The keys that a button of a sheet, an alert, or a banner shows. A menu item and the Help menu name
/// of a report are not here.
private let buttonKeys = [
    "alert.follow.turn.off", "record.over.disarm", "record.over.show",
    "sheet.transcribe.choose", "sheet.transcribe.download", "sheet.transcribe.start", "sheet.transcribe.replace",
    "banner.sync.choose", "banner.sync.undo", "take.agent.always.ask", "settings.agents.copy",
    "menu.record.leave.unreadable", "menu.record.retry", "alert.microphone.settings", "window.try.again",
    "consent.dont.record", "silences.scan.again", "report.save", "notice.unclean.later", "transcribe.again",
    "export.presets.choose.folder", "start.open.other", "alert.transcribe.locate", "banner.take.sync.show",
    "banner.archived.unarchive", "alert.archive.confirm", "alert.export.replace.confirm", "template.replace.replace",
    "sheet.take.time.go", "secondCopy.choose",
]

/// The help lines of Settings and the note of the Sync sheet. The failed state of the agent server is an
/// error, so `oneFactKeys` has it.
private let noteKeys = [
    "settings.language.restart", "settings.agents.on", "settings.agents.off", "settings.agents.elsewhere",
    "settings.agents.copy.hint", "settings.agents.move.first", "sheet.sync.no.call", "secondCopy.help",
    "secondCopy.help.off", "secondCopy.help.missing",
]

/// One line for each value with a capital after its first word, unless the word is a name in capitals
/// (URL): `<key>: <the words>`, sorted by key.
private func caseProblems(_ values: [String: String]) -> [String] {
    var problems: [String] = []
    for (key, value) in values.sorted(by: { $0.key < $1.key }) {
        let capitals = value.split(separator: " ").dropFirst().filter { word in
            word.first?.isUppercase == true && word.dropFirst().contains { $0.isLowercase }
        }
        if !capitals.isEmpty { problems.append("\(key): " + capitals.joined(separator: " ")) }
    }
    return problems
}

/// One line for each tell of a note: a second sentence, a colon, or the word call.
private func noteProblems(_ values: [String: String]) -> [String] {
    var problems: [String] = []
    for (key, value) in values.sorted(by: { $0.key < $1.key }) {
        if value.firstMatch(of: /[.!?] +\p{Lu}/) != nil { problems.append("\(key): a second sentence") }
        if value.contains(":") { problems.append("\(key): a colon") }
        if value.lowercased().contains("call") { problems.append("\(key): the word call") }
    }
    return problems
}
