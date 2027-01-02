import AppKit
import DirigibleCore
import DirigibleMCP
import DirigibleTimeline
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// Record over Selection in a real session window (run record-selection, C2 to C4). Tracks t1 "Host" and t2 "Guest"
/// have an input on `duo`, and t3 "Music" has none. Each track has one clip of 20 s. Host says "Hello there" at 1 s,
/// "Second part" at 6 s, and "Third" at 11 s. Guest says "right" at 6.2 s.
@Suite(.serialized) @MainActor struct RecordSelectionTests {
    let words: TranscriptSelectionTests
    let hal = CountingHAL()
    static let all: Set<TrackID> = ["t1", "t2", "t3"]
    /// "Second part" of Host, as the pane selects it.
    static let second = Selection.range(
        Marks(inPoint: 288_000, outPoint: 336_000, tracks: all, records: .words(["t1"])))

    init() throws { words = try TranscriptSelectionTests() }

    /// The window, with Host and Guest armed. A take ends only with a stop of the test, and its sound starts at the
    /// start of the take, so a slow run changes no range and no sound.
    func open() async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        let url = words.base.folder.url.appending(path: "record.dirigible")
        let host = TranscriptSelectionTests.host
        try await Task.detached {
            try Session.create(at: url, sampleRate: 48_000)
            var session = Session(sampleRate: 48_000)
            for (track, name, file) in [("t1", "Host", "f1"), ("t2", "Guest", "f2"), ("t3", "Music", "f3")] {
                try session.addFile(AudioFile(id: FileID(file), path: file + ".wav", layout: .mono, length: 960_000))
                try session.addTrack(TrackID(track), name: name, layout: .mono)
                try session.place(
                    Clip(id: ClipID(file), file: FileID(file), start: 0, offset: 0, length: 960_000), on: TrackID(track)
                )
            }
            try session.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t1")
            try session.setRoute(Route.device(uid: "duo", channels: .mono(2)), track: "t2")
            try session.importTranscript(
                try TranscriptSelectionTests.transcript(host), name: "Host", track: "t1", at: 0)
            try session.importTranscript(
                try TranscriptSelectionTests.transcript([(6.2, 6.4, "right")]), name: "Guest", track: "t2", at: 0)
            try session.write(to: url)
        }.value
        let opened = try await words.base.open(url)
        opened.1.environment = hal.environment
        opened.1.environment.takeStop = { _, _ in _ = try? await Task.sleep(for: .seconds(86_400)) }
        let studio = opened.1
        hal.soundStart.withLock { $0 = { [weak studio] in studio?.session.recording?.takeStartHostTimeNanos } }
        opened.0.armed = ["t1", "t2"]
        return opened
    }

    /// Runs the command with the longest pre-roll, and stops the take that it started before T. Nil when no take started.
    func press(_ model: SessionWindow, _ studio: Studio) async -> Recording? {
        words.app.preRollSeconds = 10
        await model.recordSelection()
        guard case .recording = studio.transport else { return nil }
        let recording = studio.session.recording
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
        return recording
    }

    func expect(_ take: Recording?, _ range: Range<Frames>, _ tracks: [TrackID], _ comment: Comment) {
        #expect(take?.playheadFrame == range.lowerBound && take?.range?.end == range.upperBound, comment)
        #expect(take?.armedTracks == tracks && take?.isPreRoll == true, comment)
    }

    // MARK: C2

    /// Guest is armed and highlighted, and does not record. The take ends in the pause of 4 s after "part".
    @Test func wordsOfOnePersonRecordOnlyTheirTrack() async throws {
        let (model, studio, window, view) = try await open()
        model.showTranscript()
        let pane = try await words.base.waitForPane(window)
        pane.setSelectedRange(try words.range("Second", "part", in: pane))
        try #require(model.timeline.selection == Self.second)
        expect(await press(model, studio), 288_000..<384_000, ["t1"], "the words")

        await words.base.seek(studio, to: 340_000)
        model.run(.setOut)
        expect(await press(model, studio), 288_000..<340_000, ["t1"], "after O")
        model.timeline.selection = Self.second
        await words.base.seek(studio, to: 290_000)
        model.run(.setIn)
        expect(await press(model, studio), 290_000..<384_000, ["t1"], "after I")

        model.timeline.scale = TimelineScale(framesPerPoint: 960)
        await until("the lanes take the zoom") { view.framesPerPoint == 960 }
        let drags: [(String, Double, Double, Double, [TrackID])] = [
            ("a ruler drag, which is a new range", 420, 480, 10, ["t1", "t2"]),
            ("a drag of the out edge", 350, 400, 20, ["t1"]),
        ]
        for (name, from, to, y, tracks) in drags {
            model.timeline.selection = Self.second
            await until("the ruler shows the selection") { view.ruler.inputs?.marks == Self.second.marks }
            view.ruler.mouseDown(with: try rulerMouse(.leftMouseDown, from, y, in: view))
            view.ruler.mouseDragged(with: try rulerMouse(.leftMouseDragged, to, y, in: view))
            view.ruler.mouseUp(with: try rulerMouse(.leftMouseUp, to, y, in: view))
            let marks = try #require(model.timeline.selection.marks)
            let (start, end) = (try #require(marks.inPoint), try #require(marks.outPoint))
            try #require(end != 336_000 && start < end, "\(name) did nothing")
            expect(await press(model, studio), start..<end, tracks, "\(name)")
        }
        await model.close()
    }

    @Test func aHeaderClickTakesTheOtherPersonOut() async throws {
        let (model, studio, _, _) = try await open()
        model.timeline.selection = Self.second

        model.clickHeader("t2", flags: .command)
        expect(await press(model, studio), 288_000..<336_000, ["t1"], "one click")
        model.clickHeader("t2", flags: .command)
        expect(await press(model, studio), 288_000..<336_000, ["t1", "t2"], "a second click")
        await model.close()
    }

    @Test func aPasteOfWordsRecordsTheArmedTrack() async throws {
        let (model, studio, _, _) = try await open()
        model.armed = ["t2"]
        model.timeline.selection = Self.second
        model.run(.copy)
        await words.base.seek(studio, to: 600_000)
        model.run(.paste)

        expect(await press(model, studio), 600_000..<648_000, ["t2"], "the paste")
        await model.close()
    }

    // MARK: C3

    /// The take has the pre-roll of the preference, and a press during it beeps.
    @Test func aTrackThatIsNotArmedRecords() async throws {
        let (model, studio, _, _) = try await open()
        words.app.preRollSeconds = 2
        model.armed = ["t2"]
        model.timeline.selection = .range(Marks(inPoint: 288_000, outPoint: 336_000, tracks: ["t1"]))
        var beeps = 0
        model.beep = { beeps += 1 }

        await model.recordSelection()

        let take = try #require(studio.session.recording)
        expect(take, 288_000..<336_000, ["t1"], "the chosen track")
        let start = try #require(await studio.play.player?.reading().realStart)
        let lead = Double(take.takeStartHostTimeNanos - start) / 1e9
        #expect((2.0..<2.2).contains(lead), "the pre-roll was \(lead) s")
        #expect(beeps == 0)
        await model.recordSelection()
        #expect(beeps == 1 && model.alert == nil && studio.transport == .recording(take: 1))
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
        #expect(model.armed == ["t2"])
        await model.close()
    }

    @Test func inAndOutRecordTheOnlyInput() async throws {
        let (model, studio, _, _) = try await open()
        model.edit(ripple: false) { s throws(SessionError) in try s.setRoute(nil, track: "t2") }
        model.armed = []
        await words.base.seek(studio, to: 48_000)
        model.run(.setIn)
        await words.base.seek(studio, to: 100_000)
        model.run(.setOut)

        expect(await press(model, studio), 48_000..<100_000, ["t1"], "the only track with an input")
        await model.close()
    }

    /// The correction and the name are in the session before the take, and they are no change behind the prompt.
    @Test func aTypedCorrectionIsSavedBeforeTheTake() async throws {
        let (model, studio, window, _) = try await open()
        model.showTranscript()
        let pane = try await words.base.waitForPane(window)
        pane.setSelectedRange(try words.range("Second", in: pane))
        model.correctWords()
        try #require(model.transcriptCorrection).type("Seconds")
        model.drafts["t2"] = "Ana"

        let take = await press(model, studio)

        #expect(take?.playheadFrame == 288_000 && take?.armedTracks == ["t1"] && model.alert == nil)
        #expect(studio.session.words(on: ["t1"]).map(\.text).contains("Seconds"))
        #expect(studio.session.track("t2")?.name == "Ana" && model.transcriptCorrection == nil)
        await model.close()
    }

    /// Each change comes while macOS asks for the microphone. The second press starts a take.
    @Test func anEditBehindThePromptStartsNoTake() async throws {
        let (model, studio, _, _) = try await open()
        let gain = try #require(Gain(dB: -6))
        let changes: [(name: String, change: @MainActor () -> Void)] = [
            (
                "a gain in the range",
                { model.edit(ripple: false) { s throws(SessionError) in try s.setGain(gain, clip: "f1") } }
            ),
            (
                "a move of the audio",
                { model.edit(ripple: false) { s throws(SessionError) in try s.move("f1", to: "t1", start: 4_800) } }
            ),
            ("a typed name", { model.drafts["t1"] = "Ana" }),
            (
                "another selection",
                { model.timeline.selection = .range(Marks(inPoint: 288_000, outPoint: 336_000, tracks: ["t2"])) }
            ),
        ]
        for (name, change) in changes {
            model.timeline.selection = Self.second
            let granted = OSAllocatedUnfairLock(initialState: false)
            studio.environment.microphoneAccess = { granted.withLock { $0 } ? nil : .notDetermined }
            model.requestMicrophoneAccess = {
                change()
                granted.withLock { $0 = true }
                return true
            }

            await model.recordSelection()

            #expect(studio.transport == .idle && studio.session.recording == nil, "\(name)")
            #expect(model.alert == .recordSelectionChanged, "\(name)")
            await model.stop()
            model.alert = nil
            #expect(await press(model, studio) != nil, "\(name): the second press")
        }
        await model.close()
    }

    // MARK: C4

    @Test func eachRefusalHasItsRepair() async throws {
        let (model, studio, _, _) = try await open()
        func check(
            _ name: String, _ refusal: RecordScopeRefusal, records tracks: [TrackID], after repair: () -> Void
        ) async {
            let (session, selection) = (studio.session, model.timeline.selection)
            await model.recordSelection()
            #expect(model.alert == .recordSelection(refusal), "\(name)")
            let unchanged = studio.session == session && model.timeline.selection == selection
            #expect(unchanged && studio.transport == .idle, "\(name)")
            await model.stop()
            model.alert = nil
            repair()
            let take = await press(model, studio)
            #expect(take?.armedTracks == tracks && model.alert == nil, "\(name): after the repair")
        }
        let rights = try #require(
            model.edit(ripple: false) { s throws(SessionError) -> [ClipID] in
                let middle = try s.split("f1", at: 192_000)
                return [middle, try s.split(middle, at: 384_000)]
            })
        model.armed = []

        model.timeline.selection = .none
        await check("nothing", .noSelection, records: ["t1"]) { model.timeline.selection = Self.second }
        model.timeline.selection = .range(Marks(inPoint: 48_000, tracks: ["t1"]))
        await check("only In", .noSelection, records: ["t1"]) {
            model.timeline.selection = .range(Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1"]))
        }
        model.timeline.selection = .range(
            Marks(inPoint: 48_000, outPoint: 96_000, tracks: Self.all, tracksByDefault: true))
        await check("no armed track", .noArmedTrack, records: ["t2"]) { model.armed = ["t2"] }
        model.timeline.selection = .clips(try #require(ClipSet(["f1", rights[1]])))
        await check("a clip between", .otherClip("t1"), records: ["t1"]) {
            model.timeline.selection = ClipSet(["f1", rights[0], rights[1]]).map { .clips($0) } ?? .none
        }
        model.timeline.selection = .range(Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t3"]))
        await check("no input", .noInput(["t3"]), records: ["t3"]) {
            model.edit(ripple: false) { s throws(SessionError) in
                try s.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t3")
            }
        }

        let english = try stringsTable("en")
        func title(_ refusal: RecordScopeRefusal) -> String {
            refusal.title(in: studio.session) { english[$0.rawValue] ?? "" }
        }
        #expect(title(.noInput(["t3"])) == "There's no input for Music.")
        #expect(title(.otherClip("t1")) == "The selection skips a clip on Host.")
        await model.close()
    }
}

extension ConsentTests {
    /// The sheet of an agent request holds Record over Selection, as it holds Record with Pre-Roll.
    @Test func aSelectionDoesNotRecordUnderTheSheet() async throws {
        let (model, studio) = try await window()
        model.timeline.selection = .range(Marks(inPoint: 0, outPoint: 48_000, tracks: ["t1"]))
        var beeps = 0
        model.beep = { beeps += 1 }
        let answer = ask(model)
        let sheet = try await sheet(model)

        await model.recordSelection()

        #expect(beeps == 1 && model.alert == nil && studio.transport == .idle)
        #expect(model.consent?.phase == .waiting)
        try click(record: false, in: sheet)
        #expect(await answer.value == .declined)
        await model.close()
    }
}
