import Foundation
import Testing

@testable import DirigibleApp

/// The Voice clause of decision 0010 for the English message texts: no count after a colon, no
/// uncontracted negation, under 100 characters unless the text lists file names, at most
/// `sentenceBudget` texts with two sentences or more, and in each message no join of two facts and
/// at most `sentenceLimit` sentences.
extension LocalizationTests {
    @Test func messageTextsFollowTheVoiceClause() throws {
        let english = try stringsTable("en")
        let keys = english.keys.filter { key in
            voiceAreas.contains { key.hasPrefix($0 + ".") } || voiceKeys.contains(key)
        }
        #expect(keys.count >= 130, "the filter found \(keys.count) message keys")
        let values = english.filter { keys.contains($0.key) }
        #expect(voiceProblems(values, nameLists: voiceNameLists) == [])
        let several = severalSentences(english.filter { key, _ in sentenceAreas.contains { key.hasPrefix($0 + ".") } })
        #expect(several.count <= sentenceBudget, "\(several.count) texts have two sentences or more: \(several)")
    }

    /// ui-audit A5: no text joins two parts with a hyphen between spaces.
    @Test func noTextHasASpacedHyphen() throws {
        for language in AppLanguage.allCases.map(\.rawValue) {
            let found = try stringsTable(language).filter { $0.value.contains(" - ") }.keys.sorted()
            #expect(found == [], "\(language) has a spaced hyphen")
        }
    }

    /// A banner, an alert, and an error have one fact in each sentence and at most two sentences.
    @Test func messageTextsHoldOneFactInEachSentence() throws {
        let values = try stringsTable("en").filter { isMessageKey($0.key) }
        #expect(values.count >= 350, "the filter found \(values.count) message keys")
        #expect(oneFactKeys.allSatisfy { values[$0] != nil }, "a key of oneFactKeys is not in the table")
        #expect(factProblems(values) == [])
    }

    @Test func factCheckerFindsAJoinAndALongMessageAndKeepsAList() {
        let tells = [
            "error.a": "The disk is full, and the export stopped.", "error.b": "The file moved, which stopped it.",
            "error.c": "The clip is empty, so nothing moved.", "error.d": "The disk is full. Free space. Try again.",
            "error.e": "It is full. The file moved, and the export stopped. Try again.",
            "error.f": "The disk is full. The export stopped.",
        ]
        #expect(
            factProblems(tells) == [
                "error.a: two facts in one sentence", "error.b: two facts in one sentence",
                "error.c: two facts in one sentence", "error.d: 3 sentences",
                "error.e: 3 sentences", "error.e: two facts in one sentence",
                "error.f: a second sentence that is no step",
            ])
        let voice = [
            "error.a": "The session holds tracks, clips, and markers.", "error.b": "The disk is full. Free some space.",
            "error.c": "Some files exported as silence:\n%@", "error.d": "Close anyway? The changes aren't saved.",
        ]
        #expect(factProblems(voice) == [])
    }

    /// An error text has no uncontracted negation and does not open with the app name as the subject.
    @Test func errorTextsUseContractions() throws {
        let values = try stringsTable("en").filter { $0.key.hasPrefix("error.") }
        #expect(values.count >= 110, "the filter found \(values.count) error keys")
        #expect(errorProblems(values) == [])
    }

    @Test func errorCheckerFindsAnUncontractedNegationAndAnAppNameOpener() {
        let tells = [
            "error.a": "Dirigible can't render the clips.", "error.b": "The clip cannot move.",
            "error.c": "Dirigible could not save the take. The disk is not mounted.",
        ]
        #expect(
            errorProblems(tells) == [
                "error.a: the app name as the subject", "error.b: an uncontracted negation",
                "error.c: an uncontracted negation", "error.c: the app name as the subject",
            ])
        let voice = [
            "error.a": "There isn't enough space to render the clips.", "error.b": "The clip can't move.",
            "error.c": "The take couldn't be saved. The audio stays on the disk.",
        ]
        #expect(errorProblems(voice) == [])
    }

    /// Every English text, not only the message and error texts, has no uncontracted negation, no count
    /// after a colon, no "because", and no app name as the subject of a verb. A fact after a colon is for
    /// a label and its value, and `labelColonKeys` lists those keys.
    @Test func everyTextUsesContractionsAndNoCountAfterAColon() throws {
        let english = try stringsTable("en")
        #expect(english.count >= 1000, "the table has \(english.count) values")
        #expect(textProblems(english, labelKeys: labelColonKeys) == [])
        #expect(labelColonKeys.count <= 5, "\(labelColonKeys.count) keys may have a fact after a colon")
        let stale = labelColonKeys.filter { !hasFactAfterColon(english[$0] ?? "") }
        #expect(stale.isEmpty, "keys with no fact after a colon: \(stale.sorted())")
        let staleSubjects = appNameSubjectKeys.filter { !startsWithAppName(english[$0] ?? "") }
        #expect(staleSubjects.isEmpty, "keys with no app name as the subject: \(staleSubjects.sorted())")
    }

    @Test func textCheckerFindsEachTellAndKeepsTheVoice() {
        let tells = [
            "a": "Words selected: %lld", "b": "Option-click: all tracks.", "c": "Stopped because the disk is full.",
            "d": "Dirigible sends nothing.", "e": "The file is not saved.",
            "f": "The clip didn't move. Dirigible doesn't delete it.", "g": "Did not start",
            "h": "Take sync: Cannot read %@",
        ]
        #expect(
            textProblems(tells, labelKeys: []) == [
                "a: a count after a colon", "a: a fact after a colon", "b: a fact after a colon", "c: because",
                "d: the app name as the subject", "e: an uncontracted negation", "f: the app name as the subject",
                "g: an uncontracted negation", "h: an uncontracted negation",
            ])
        let voice = [
            "a": "%lld words selected", "b": "Option-click to apply to all tracks.", "c": "Files: %lld (%@)",
            "d": "The report goes nowhere on its own.",
            "report.saved": "Report saved. Dirigible shows the file in Finder.",
        ]
        #expect(textProblems(voice, labelKeys: ["c"]) == [])
    }

    @Test func sentenceCounterFindsASecondSentenceAndKeepsOneSentence() {
        let values = [
            "alert.a": "The clip moved. Undo it.", "alert.b": "Replace the file in %@?",
            "alert.c": "Some files exported as silence:\n%@", "alert.d": "Close anyway? The changes weren't saved.",
            "alert.e": "%lld files become FLAC; an edit converts them back.",
        ]
        #expect(severalSentences(values) == ["alert.a", "alert.d", "alert.e"])
    }

    @Test func voiceCheckerFindsEachTellAndKeepsTheVoice() {
        let tells = [
            "banner.a": "Auto Level is done. Clips changed: %lld.",
            "banner.b": "The clip cannot move.",
            "banner.c": String(repeating: "word ", count: 20),
            "banner.d": "These files did not move: %@.",
            "banner.e": "Clips: %d",
        ]
        #expect(
            voiceProblems(tells, nameLists: []) == [
                "banner.a: a count after a colon", "banner.b: an uncontracted negation",
                "banner.c: 100 characters or more", "banner.d: a count after a colon",
                "banner.d: an uncontracted negation", "banner.e: a count after a colon",
            ])
        let voice = [
            "banner.a": "Changed 3 clips.", "banner.b": "The clip can't move.",
            "banner.c": "Some audio files are missing or damaged: %@. Connect the disk that has them.",
            "banner.d": String(repeating: "a", count: 120),
        ]
        #expect(voiceProblems(voice, nameLists: ["banner.d"]) == [])
    }
}

/// The key prefixes that the guard reads, and the single keys that join them. An error text is an
/// alert, so `messageAreas` has `error`; `oneFactKeys` are other texts that a banner or an alert shows.
private let sentenceAreas = ["banner", "alert", "consent", "notice", "empty", "start", "reverted", "window"]
private let messageAreas = sentenceAreas + ["error"]
private let voiceAreas = ["announce"] + messageAreas
private let oneFactKeys: Set = [
    "transport.stop.output.changed", "transport.stop.package.unavailable", "transport.stop.no.descriptor",
    "sheet.duck.note", "sheet.repair.declip.note", "take.late.start", "take.pending.leave.hint",
    "sheet.transcribe.check.take", "settings.agents.failed", "secondCopy.stopped", "secondCopy.incomplete",
    "secondCopy.step.connect", "secondCopy.step.free", "secondCopy.step.check", "secondCopy.step.faster",
    "secondCopy.quit", "secondCopy.quit.detail", "secondCopy.panel.message",
]
private let voiceKeys = Set(["media.missing", "inspector.clips"]).union(oneFactKeys)

private func isMessageKey(_ key: String) -> Bool {
    messageAreas.contains { key.hasPrefix($0 + ".") } || oneFactKeys.contains(key)
}

/// The most message texts of `sentenceAreas` with two sentences or more.
private let sentenceBudget = 26

/// A message has at most this many sentences: the fact, and the next step.
private let sentenceLimit = 2

/// One line for each tell of a message: `<key>: <tell>`, sorted by key. A ", and" with an earlier
/// comma in its sentence closes a list ("A, B, and C") and joins no facts. A second sentence after a
/// question is its fact; else it says what to do.
private func factProblems(_ values: [String: String]) -> [String] {
    var problems: [String] = []
    for (key, value) in values.sorted(by: { $0.key < $1.key }) {
        let sentences = value.split(separator: /[.?!;][ ]/, omittingEmptySubsequences: true)
        if sentences.count > sentenceLimit { problems.append("\(key): \(sentences.count) sentences") }
        if sentences.contains(where: joinsTwoFacts) { problems.append("\(key): two facts in one sentence") }
        let afterQuestion = value.firstMatch(of: /[.?!;][ ]/)?.output.first == "?"
        if sentences.count == 2, !afterQuestion, !stepWaivers.contains(key), !isStep(sentences[1]) {
            problems.append("\(key): a second sentence that is no step")
        }
    }
    return problems
}

/// The first word of a step: a verb in the imperative.
private let stepVerbs: Set = [
    "Add", "Allow", "Answer", "Ask", "Check", "Choose", "Click", "Close", "Connect", "Copy", "Delete", "Download",
    "Drag",
    "Drop", "Edit", "Export", "Finalize", "Find", "Free", "Give", "Import", "Install", "Keep", "Locate", "Lower",
    "Move", "Open", "Paste", "Pick", "Place", "Press", "Put", "Quit", "Record", "Remove", "Rename", "Replace",
    "Restart",
    "Restore", "Run", "Save", "Scan", "Select", "Set", "Split", "Transcribe", "Try", "Turn", "Type", "Unarchive",
    "Undo", "Update", "Use", "Wait",
]

func isStep(_ sentence: Substring) -> Bool {
    let word = sentence.split(separator: " ").first.map { $0.trimmingCharacters(in: .punctuationCharacters) }
    return word.map(stepVerbs.contains) ?? false
}

/// The messages whose second sentence is a fact and right so: the alerts that add the one-sentence
/// reason of a library error.
private let stepWaivers: Set = ["alert.transcript.unreadable", "error.transcribe.file.refused"]

private func joinsTwoFacts(_ sentence: Substring) -> Bool {
    if sentence.contains(", which") || sentence.contains(", so ") { return true }
    guard let join = sentence.firstRange(of: ", and ") else { return false }
    return !sentence[..<join.lowerBound].contains(",")
}

/// The keys of `values` that have a second sentence, sorted. A semicolon and a space is a break too.
private func severalSentences(_ values: [String: String]) -> [String] {
    values.filter { $0.value.firstMatch(of: /[.?!;][ ]/) != nil }.keys.sorted()
}

/// The keys that list file names, so they may hold 100 characters or more.
private let voiceNameLists: Set<String> = []

/// One line for each tell of a value: `<key>: <tell>`, sorted by key.
private func voiceProblems(_ values: [String: String], nameLists: Set<String>) -> [String] {
    var problems: [String] = []
    for (key, value) in values.sorted(by: { $0.key < $1.key }) {
        if value.firstMatch(of: /: %(?:lld|d|@)\.?$/) != nil { problems.append("\(key): a count after a colon") }
        if hasUncontractedNegation(value) { problems.append("\(key): an uncontracted negation") }
        if value.count >= 100, !nameLists.contains(key) { problems.append("\(key): 100 characters or more") }
    }
    return problems
}

private func hasUncontractedNegation(_ value: String) -> Bool {
    value.firstMatch(of: /\b(?:cannot|does not|did not|do not|is not|are not|could not)\b/.ignoresCase()) != nil
}

/// A letter, a colon, a space, and a letter or a format specifier: a fact after a colon.
private func hasFactAfterColon(_ value: String) -> Bool {
    value.firstMatch(of: /[a-z]: [a-z%]/) != nil
}

/// The app name and a lowercase word at the start of a sentence: a verb, a contracted form included.
private func startsWithAppName(_ value: String) -> Bool {
    value.firstMatch(of: /(?:^|[.?!] |\n)Dirigible [a-z]/) != nil
}

/// The keys where the app is the right subject: it acts for the user, or it is the one that quit.
private let appNameSubjectKeys: Set = [
    "error.microphone.denied", "report.saved", "notice.unclean.text", "sheet.transcribe.note.download",
]

private func hasAppNameSubject(_ key: String, _ value: String) -> Bool {
    !appNameSubjectKeys.contains(key) && startsWithAppName(value)
}

/// The keys of a label and its value, which keep a colon.
private let labelColonKeys: Set<String> = ["track.pan.help", "track.balance.help"]

/// One line for each tell of a text: `<key>: <tell>`, sorted by key.
private func textProblems(_ values: [String: String], labelKeys: Set<String>) -> [String] {
    var problems: [String] = []
    for (key, value) in values.sorted(by: { $0.key < $1.key }) {
        if value.firstMatch(of: /: %(?:lld|d|@)\.?$/) != nil { problems.append("\(key): a count after a colon") }
        if hasUncontractedNegation(value) { problems.append("\(key): an uncontracted negation") }
        if value.firstMatch(of: /\bbecause\b/) != nil { problems.append("\(key): because") }
        if hasAppNameSubject(key, value) { problems.append("\(key): the app name as the subject") }
        if hasFactAfterColon(value), !labelKeys.contains(key) {
            problems.append("\(key): a fact after a colon")
        }
    }
    return problems
}

/// One line for each tell of an error text: `<key>: <tell>`, sorted by key.
private func errorProblems(_ values: [String: String]) -> [String] {
    var problems: [String] = []
    for (key, value) in values.sorted(by: { $0.key < $1.key }) {
        if hasUncontractedNegation(value) { problems.append("\(key): an uncontracted negation") }
        if hasAppNameSubject(key, value) { problems.append("\(key): the app name as the subject") }
    }
    return problems
}
