import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The list of Correct All (decision 0023, Transcript pane: correct). Track t1 "Host" plays one clip of 20 s.
@Suite(.serialized) @MainActor struct CorrectAllListTests {
    let base: TranscriptPaneTests

    init() throws { base = try TranscriptPaneTests() }

    /// "cloud" at each second from 1 to 12.
    static let twelve = (1...12).map { (Double($0), Double($0) + 0.5, "cloud") }

    func open(_ words: [(Double, Double, String)] = Self.twelve) async throws -> Studio {
        try await Studio.open(try await base.package(words: words))
    }

    func loaded(_ studio: Studio, _ phrase: String = "cloud", to text: String = "Claude") async throws
        -> CorrectAllList
    {
        let list = try CorrectAllList(phrase, to: text)
        await list.load(studio)
        return list
    }

    func texts(_ studio: Studio) -> [String] { studio.session.words().map(\.text) }

    /// Corrects one word in an edit of its own, as an agent does.
    func correct(_ index: Int, to new: String, _ studio: Studio) throws {
        let (word, text) = (studio.session.words()[index].occurrence, try CorrectedText(new))
        try studio.edit(ripple: false) { s throws(SessionError) in _ = try s.correctWords([word], to: text) }
    }

    @Test func twoBoxesOffKeepTheirText() async throws {
        let studio = try await open()
        let list = try await loaded(studio)
        try #require(list.rows.count == 12 && list.on.count == 12)
        for index in [2, 7] { list.set(list.rows[index].id, on: false) }

        #expect(list.on.count == 10 && list.apply(in: studio) == 10)

        #expect(texts(studio) == (0..<12).map { [2, 7].contains($0) ? "cloud" : "Claude" })
        #expect(studio.undoName == .correctAllPlaces)
        try studio.undo()
        #expect(texts(studio) == Self.twelve.map(\.2) && !studio.canUndo, "the command is not one undo entry")
        #expect(studio.redoName == .correctAllPlaces)
        await studio.settle()
    }

    @Test func theUndoTitleNamesTheCommand() throws {
        let (table, system) = (try stringsTable("en"), UndoManager())
        let title = { (redo: Bool) in
            History.Name.correctAllPlaces.menuTitle(redo: redo) { table[$0.rawValue] ?? "" }
        }
        #expect(title(false) == system.undoMenuTitle(forUndoActionName: "Correct All Places"))
        #expect(title(true) == system.redoMenuTitle(forUndoActionName: "Correct All Places"))
    }

    /// The host says a word each second, and the guest says "cloud" between two of them.
    @Test func aRowHasItsTimeItsTrackAndTheWordsAround() async throws {
        let said = ["Cloud,", "alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "cloud"]
        let studio = try await open(said.enumerated().map { (Double($0 + 1), Double($0) + 1.5, $1) })
        let guest = try TranscriptSelectionTests.transcript([(5.6, 5.9, "cloud")])
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.addFile(AudioFile(id: "f2", path: "f2.wav", layout: .mono, length: 960_000))
            try s.addTrack("t2", name: "Guest", layout: .mono)
            try s.place(Clip(id: "B", file: "f2", start: 0, offset: 0, length: 960_000), on: "t2")
            try s.importTranscript(guest, name: "Guest", track: "t2", at: 0)
        }

        let rows = try await loaded(studio).rows

        #expect(rows.map(\.time) == ["0:01", "0:05", "0:10"])
        #expect(rows.map(\.track) == ["Host", "Guest", "Host"])
        #expect(rows.map(\.place) == ["Cloud,", "cloud", "cloud"])
        #expect(rows.map(\.before) == ["", "", "charlie delta echo foxtrot golf hotel"])
        #expect(rows.map(\.after) == ["alpha bravo charlie delta echo foxtrot", "", ""])
        await studio.settle()
    }

    @Test func aRowOfASubtitleHasTheWordsBesideThePlace() async throws {
        let studio = try await open([(1, 3, "So cloud is not"), (3, 5, "a Cloud, I say")])
        let rows = try await loaded(studio).rows
        #expect(rows.map(\.before) == ["So", "So cloud is not a"])
        #expect(rows.map(\.place) == ["cloud", "Cloud,"])
        #expect(rows.map(\.after) == ["is not a Cloud, I say", "I say"])
        await studio.settle()
    }

    /// The second place goes over two subtitles, so it cannot become one word.
    @Test func aRefusedPlaceHasNoBox() async throws {
        let studio = try await open([(1, 3, "A pod cast and a pod"), (3, 5, "cast, that is all")])
        let list = try await loaded(studio, "pod cast", to: "podcast")

        #expect(list.rows.map(\.reason) == [nil, .correctionCrossesBorder])
        #expect(list.rows.map(\.newPlace) == ["podcast", nil], "a place that stays shows new words")
        #expect(list.on == [list.rows[0].id])
        #expect(list.apply(in: studio) == 1)
        #expect(texts(studio) == ["A podcast and a pod", "cast, that is all"])
        await studio.settle()
    }

    /// "their" gets a capital only from a new word with one, and each place keeps its marks.
    @Test(arguments: [
        ("Their", "There", ["There", "There,", "(There)"]), ("their", "there", ["There", "there,", "(there)"]),
    ])
    func aRowHasTheNewWordsOfItsOwnPlace(phrase: String, text: String, want: [String]) async throws {
        let studio = try await open([(1, 1.5, "Their"), (2, 2.5, "their,"), (3, 3.5, "(their)")])
        let list = try await loaded(studio, phrase, to: text)

        #expect(list.rows.map(\.place) == ["Their", "their,", "(their)"])
        #expect(list.rows.map(\.newPlace) == want)

        #expect(list.apply(in: studio) == 3 && texts(studio) == want, "the rows differ from the result")
        await studio.settle()
    }

    @Test func noBoxOnCorrectsNothing() async throws {
        let studio = try await open()
        let list = try await loaded(studio)
        for row in list.rows { list.set(row.id, on: false) }
        #expect(!list.canApply(in: studio) && list.apply(in: studio) == nil && !studio.canUndo)

        list.set(list.rows[4].id, on: true)
        #expect(list.canApply(in: studio) && list.apply(in: studio) == 1 && texts(studio)[4] == "Claude")
        await studio.settle()
    }

    /// An agent changes the place at index 5 and adds one at the end. The user took the one at index 2 out.
    @Test func aNewPlaceStartsOff() async throws {
        let studio = try await open(Self.twelve + [(13, 13.5, "crowd")])
        let list = try await loaded(studio)
        list.set(list.rows[2].id, on: false)
        try correct(5, to: "Cloud", studio)
        try correct(12, to: "cloud", studio)

        await list.load(studio)

        #expect(list.rows.count == 13)
        #expect(list.rows.indices.filter { !list.on.contains(list.rows[$0].id) } == [2, 5, 12])
        #expect(list.apply(in: studio) == 10)
        #expect(texts(studio) == (0..<13).map { [2: "cloud", 5: "Cloud", 12: "cloud"][$0] ?? "Claude" })
        await studio.settle()
    }

    @Test func rowsOfAnOldSessionCorrectNothing() async throws {
        let studio = try await open()
        let list = try await loaded(studio)
        try correct(0, to: "crowd", studio)
        let revision = studio.sessionRevision

        #expect(!list.canApply(in: studio) && list.apply(in: studio) == nil)
        #expect(studio.sessionRevision == revision && texts(studio)[1...].allSatisfy { $0 == "cloud" })

        await list.load(studio)
        #expect(list.apply(in: studio) == 11 && texts(studio)[0] == "crowd")
        await studio.settle()
    }

    /// The edit is in the queue of the main actor before the load, so it runs while the load makes the rows.
    @Test func anEditDuringTheLoadDropsItsRows() async throws {
        let studio = try await open()
        let list = try CorrectAllList("cloud", to: "Claude")
        let edit = Task { try correct(0, to: "crowd", studio) }

        await list.load(studio)

        try await edit.value
        #expect(list.rows.isEmpty && !list.canApply(in: studio))
        await list.load(studio)
        #expect(list.rows.count == 11 && list.on.count == 11, "the first rows do not start on")
        await studio.settle()
    }

    @Test func aBusySessionTakesNoCorrection() async throws {
        let studio = try await open()
        let list = try await loaded(studio)
        studio.transport = .recording(take: 1)
        #expect(!list.canApply(in: studio) && list.apply(in: studio) == nil)
        studio.transport = .idle
        #expect(list.apply(in: studio) == 12)
        await studio.settle()
    }
}
