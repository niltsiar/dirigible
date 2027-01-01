import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Transcript criterion P13: the main-actor part of one build and apply of the pane text for a 2 h
/// session of 2 tracks and 27 000 units takes 50 ms p90 or less over 10 runs with -O (`make bench
/// FILTER=TranscriptTextBenchmark`); 1 s in debug, a proxy. The value and its attributed text build
/// off the main actor (`Session.words()` with the root walk of the origin chain of two levels on
/// track 1, and `TranscriptText`); the time covers the storage replacement and the layout of the
/// visible part at a 320 pt pane, and the report prints the off-main time apart. Each run swaps
/// between two sessions that differ in their words, so each run replaces the storage.
@MainActor struct TranscriptTextBenchmark {
    #if DEBUG
        static let budget = Duration.seconds(1)
    #else
        static let budget = Duration.milliseconds(50)
    #endif
    static let frames = Frames(345_600_000)

    /// 13 500 words over 6 750 s; a 2 s pause after each 40 words makes a paragraph.
    static func transcript() throws -> TranscriptFile {
        let words = (0..<13_500).map { word in
            let start = Double(word) * 0.45 + Double(word / 40) * 2
            return #"{"word":"word\#(word % 97)","start":\#(start),"end":\#(start + 0.4)}"#
        }
        return try TranscriptFile(data: Data(#"{"words":[\#(words.joined(separator: ","))]}"#.utf8))
    }

    /// 13 500 words on each of two tracks over 6 750 s of a 7 200 s file; a 2 s pause after each
    /// 40 words makes a paragraph. The second session ends the clip of track 2 at 6 000 s.
    static func sessions() throws -> (full: Session, trimmed: Session) {
        var session = Session(sampleRate: 48_000)
        for n in 1...2 {
            let (file, track, clip) = (FileID("h\(n)"), TrackID("t\(n)"), ClipID("A\(n)"))
            try session.addFile(AudioFile(id: file, path: "h\(n).wav", layout: .mono, length: frames))
            try session.addTrack(track, name: "Speaker \(n)", layout: .mono)
            try session.place(Clip(id: clip, file: file, start: 0, offset: 0, length: frames), on: track)
            try session.importTranscript(try Self.transcript(), name: "Speaker \(n)", track: track, at: 0)
        }
        let noise = Treatment(.noise(.standard))
        for stem in ["h1 NR", "h1 NR NR"] {
            let runs = try session.clipRuns(of: ["A1"]).map {
                RenderedRun(run: $0, stem: stem, treatment: noise, addedGain: .zero)
            }
            _ = try session.repoint(runs)
        }
        var trimmed = session
        try trimmed.trim("A2", to: 0..<Frames(6_000 * 48_000))
        return (session, trimmed)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aBuildAndApplyOfTwentySevenThousandUnitsFitsFiftyMilliseconds() async throws {
        let (full, trimmed) = try Self.sessions()
        #expect(full.words().count == 27_000, "\(full.words().count) words")
        #expect(full.files["h1 NR NR"]?.origin?.source == "h1 NR", "the chain has two levels")
        try await Self.timeApply(full, trimmed, "with pauses")
    }

    /// 27 000 words of one track over 6 750 s with no pause, so one speech, with a period after each 20 words. The
    /// second session ends the clip at 6 000 s.
    static func oneSpeech() throws -> (full: Session, trimmed: Session) {
        let words = (0..<27_000).map { word in
            let start = Double(word) * 0.25
            let mark = word % 20 == 19 ? "." : ""
            return #"{"word":"word\#(word % 97)\#(mark)","start":\#(start),"end":\#(start + 0.2)}"#
        }
        let file = try TranscriptFile(data: Data(#"{"words":[\#(words.joined(separator: ","))]}"#.utf8))
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "h1", path: "h1.wav", layout: .mono, length: frames))
        try session.addTrack("t1", name: "Speaker 1", layout: .mono)
        try session.place(Clip(id: "A1", file: "h1", start: 0, offset: 0, length: frames), on: "t1")
        try session.importTranscript(file, name: "Speaker 1", track: "t1", at: 0)
        var trimmed = session
        try trimmed.trim("A1", to: 0..<Frames(6_000 * 48_000))
        return (session, trimmed)
    }

    /// The same budget for one long speech, which has a header for each 600 to 1,200 characters.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aBuildAndApplyOfOneSpeechFitsFiftyMilliseconds() async throws {
        let (full, trimmed) = try Self.oneSpeech()
        #expect(full.words().count == 27_000, "\(full.words().count) words")
        try await Self.timeApply(full, trimmed, "of one speech")
    }

    /// Two people at once: `count` words on each of two tracks with no pause, a period after each 8 words, and track 2
    /// half a word late. Each sentence is a line. The second session ends the clip of track 2 after 8 of 9 words.
    static func twoAtOnce(count: Int) throws -> (full: Session, trimmed: Session) {
        let words = (0..<count).map { word in
            let start = Double(word) * 0.45
            let mark = word % 8 == 7 ? "." : ""
            return #"{"word":"word\#(word % 97)\#(mark)","start":\#(start),"end":\#(start + 0.4)}"#
        }
        let transcript = try TranscriptFile(data: Data(#"{"words":[\#(words.joined(separator: ","))]}"#.utf8))
        var session = Session(sampleRate: 48_000)
        for n in 1...2 {
            let (file, track) = (FileID("h\(n)"), TrackID("t\(n)"))
            try session.addFile(AudioFile(id: file, path: "h\(n).wav", layout: .mono, length: frames))
            try session.addTrack(track, name: "Speaker \(n)", layout: .mono)
            try session.place(Clip(id: ClipID("A\(n)"), file: file, start: 0, offset: 0, length: frames), on: track)
            try session.importTranscript(transcript, name: "Speaker \(n)", track: track, at: n == 1 ? 0 : 10_800)
        }
        var trimmed = session
        try trimmed.trim("A2", to: 0..<Frames(count * 19_200))
        return (session, trimmed)
    }

    /// The same budget for two people at once, which give the most lines.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aBuildAndApplyOfTwoPeopleAtOnceFitsFiftyMilliseconds() async throws {
        let (full, trimmed) = try Self.twoAtOnce(count: 13_500)
        #expect(full.words().count == 27_000, "\(full.words().count) words")
        try await Self.timeApply(full, trimmed, "of two people at once")
    }

    /// Four times the words take at most 6 times the time, so the build does not read all words for each word.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aBuildGrowsWithTheCountOfWords() throws {
        let p90s = try [3_375, 13_500].map { count in
            let session = try Self.twoAtOnce(count: count).full
            let times = (0..<10).map { _ in
                let start = ContinuousClock.now
                let text = TranscriptText(session: session)
                let time = ContinuousClock.now - start
                #expect(text.units.count == 2 * count)
                return Self.milliseconds(time)
            }
            return Self.p90(times)
        }
        let growth = p90s[1] / p90s[0]
        print(
            "bench report: TranscriptTextBenchmark build of 6 750 words p90 \(p90s[0]) ms, "
                + "build of 27 000 words p90 \(p90s[1]) ms, growth \(growth)")
        #expect(growth <= 6, "27 000 words take \(growth) times the time of 6 750")
    }

    /// Times the apply of the text of `full` and of `trimmed` by turns in a 320 pt pane.
    private static func timeApply(_ full: Session, _ trimmed: Session, _ fixture: String) async throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 600), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let scroll = TranscriptTextView.scrollView()
        scroll.frame = try #require(window.contentView).bounds
        window.contentView?.addSubview(scroll)
        window.orderFront(nil)
        let text = try #require(scroll.documentView as? TranscriptTextView)

        var times: [Duration] = []
        var builds: [Duration] = []
        var unchanged: [Int] = []
        for run in 0...10 {
            let replacements = text.replacements
            let session = run.isMultiple(of: 2) ? full : trimmed
            #expect(text.begin(revision: run + 1))
            let off = ContinuousClock.now
            let built = await TranscriptTextView.build(session, notices: [], revision: run + 1)
            let build = ContinuousClock.now - off
            let start = ContinuousClock.now
            Self.timedSpan(text, built, scroll)
            let time = ContinuousClock.now - start
            if text.replacements != replacements + 1 { unchanged.append(run) }
            // Run 0 builds the first layout and is not timed.
            if run > 0 { (times, builds) = (times + [time], builds + [build]) }
        }
        #expect(unchanged.isEmpty, "runs that replaced no storage: \(unchanged)")
        let p90 = times.sorted()[8]
        print(
            "bench report: TranscriptTextBenchmark main-actor apply \(fixture) p90 \(p90), "
                + "off-main build p90 \(builds.sorted()[8]), runs \(times.sorted())")
        expectWithinBudget(p90, budget, "main-actor apply \(fixture) p90 \(p90)")
        window.close()
    }

    /// The timed span of one run, as one frame for a trace
    /// (`scripts/bench.sh --trace <file> --under timedSpan`).
    @inline(never)
    static func timedSpan(_ text: TranscriptTextView, _ built: TranscriptTextView.Built, _ scroll: NSScrollView) {
        text.apply(built)
        scroll.window?.contentView?.layoutSubtreeIfNeeded()
        text.textLayoutManager?.textViewportLayoutController.layoutViewport()
        scroll.displayIfNeeded()
    }

    // MARK: Selection (P7 to P9, P16)

    #if DEBUG
        static let selectionBudget = Duration.milliseconds(300)
    #else
        static let selectionBudget = Duration.milliseconds(16)
    #endif

    /// A package of the session of `transcript()` on two tracks: 27 000 units.
    static func package(in folder: TemporaryFolder) async throws -> URL {
        let url = folder.url.appending(path: "big.dirigible")
        var session = Session(sampleRate: 48_000)
        for n in 1...2 {
            let (file, track) = ("f\(n)", TrackID("t\(n)"))
            try session.addFile(AudioFile(id: FileID(file), path: file + ".wav", layout: .mono, length: frames))
            try session.addTrack(track, name: "Speaker \(n)", layout: .mono)
            try session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: track)
            try session.place(
                Clip(id: ClipID(file), file: FileID(file), start: 0, offset: 0, length: frames), on: track)
            try session.importTranscript(try Self.transcript(), name: "Speaker \(n)", track: track, at: 0)
        }
        let written = session
        try await Task.detached {
            try Session.create(at: url, sampleRate: 48_000)
            try written.write(to: url)
        }.value
        return url
    }

    static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    static func p90(_ values: [Double]) -> Double { values.sorted()[values.count * 9 / 10] }

    /// One selection change at 27 000 units takes 16 ms p90 or less with -O: a drag step (the pane
    /// write while the mouse is down, then the show of the timeline selection that tints the range)
    /// over 200 steps that widen the range from unit 1 000 to the last unit, and a Shift-Right
    /// word move over 50 steps from a range of 40 units. The report prints the time of the layout and
    /// display after each change apart, and the time of Select All, which have no budget.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aSelectionChangeOfTwentySevenThousandUnitsFitsSixteenMilliseconds() async throws {
        let base = try TranscriptPaneTests()
        let (model, _, window, _) = try await base.open(try await Self.package(in: base.folder))
        model.showTranscript()
        let pane = try await base.waitForPane(window)
        let text = try #require(pane.shown?.text)
        #expect(text.units.count == 27_000, "\(text.units.count) units")
        func draw() {
            window.contentView?.layoutSubtreeIfNeeded()
            pane.textLayoutManager?.textViewportLayoutController.layoutViewport()
            pane.displayIfNeeded()
        }

        let anchor = text.units[1_000].text.lowerBound + pane.noticeLength
        var (drag, dragDraw) = ([Double](), [Double]())
        let count = 200
        for step in 1...count {
            let unit = 1_000 + (text.units.count - 1_000) * step / count - 1
            let end = text.units[unit].text.upperBound + pane.noticeLength
            let start = ContinuousClock.now
            pane.setSelectedRanges(
                [NSValue(range: NSRange(location: anchor, length: end - anchor))], affinity: .downstream,
                stillSelecting: step < count)
            pane.show(model.timeline.selection)
            let shown = ContinuousClock.now
            draw()
            (drag, dragDraw) = (drag + [Self.milliseconds(shown - start)], dragDraw + [Self.milliseconds(.now - shown)])
        }
        #expect(pane.selectedRange().length == text.units[26_999].text.upperBound - text.units[1_000].text.lowerBound)

        // The Shift-Right moves start from a selection of 40 units at unit 1 000.
        pane.setSelectedRange(NSRange(location: anchor, length: 0))
        pane.setSelectedRange(
            NSRange(location: anchor, length: text.units[1_039].text.upperBound + pane.noticeLength - anchor))
        pane.show(model.timeline.selection)
        draw()
        var (moves, movesDraw) = ([Double](), [Double]())
        for _ in 1...50 {
            let start = ContinuousClock.now
            pane.moveSelectionEnd(by: 1)
            pane.show(model.timeline.selection)
            let shown = ContinuousClock.now
            draw()
            moves.append(Self.milliseconds(shown - start))
            movesDraw.append(Self.milliseconds(.now - shown))
        }

        model.timeline.selection = .none
        pane.show(.none)
        let all = ContinuousClock.now
        model.run(.selectAll)
        pane.show(model.timeline.selection)
        let allTime = Self.milliseconds(.now - all)
        print(
            "bench report: TranscriptTextBenchmark selection change over \(text.units.count) units: "
                + "drag step p90 \(Self.p90(drag)) ms (max \(drag.max() ?? 0), draw p90 \(Self.p90(dragDraw))), "
                + "Shift-Right move from 40 units p90 \(Self.p90(moves)) ms (max \(moves.max() ?? 0), "
                + "draw p90 \(Self.p90(movesDraw))), Select All \(allTime) ms")
        let budget = Self.selectionBudget
        expectWithinBudget(
            .milliseconds(Self.p90(drag)), budget, "drag step at 27 000 units p90 \(Self.p90(drag)) ms")
        expectWithinBudget(
            .milliseconds(Self.p90(moves)), budget, "Shift-Right move at 27 000 units p90 \(Self.p90(moves)) ms")
        window.close()
    }

    /// One count of the other words of a cut, off the main actor, over 10 runs: `Session.wordsLost` alone, and the
    /// whole count of the pane. The cut names 40 words of track 1, then all 13 500. The words of track 2 are one word
    /// late, so each pair overlaps in time and has other texts. The report has no budget.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aCountOfTheLostWordsInTwentySevenThousandUnits() async throws {
        var session = Session(sampleRate: 48_000)
        for n in 1...2 {
            let (file, track) = (FileID("f\(n)"), TrackID("t\(n)"))
            try session.addFile(AudioFile(id: file, path: "f\(n).wav", layout: .mono, length: Self.frames))
            try session.addTrack(track, name: "Speaker \(n)", layout: .mono)
            try session.place(
                Clip(id: ClipID("A\(n)"), file: file, start: 0, offset: 0, length: Self.frames), on: track)
            try session.importTranscript(
                try Self.transcript(), name: "Speaker \(n)", track: track, at: n == 1 ? 0 : 21_600)
        }
        let text = TranscriptText(session: session)
        try #require(text.units.count == 27_000, "\(text.units.count) units")
        let host = session.words(on: ["t1"])
        for named in [host[1_000..<1_040], host[...]] {
            let (first, last) = (try #require(named.first), try #require(named.last))
            let range = first.range.lowerBound..<last.range.upperBound
            let marks = Marks(inPoint: range.lowerBound, outPoint: range.upperBound, tracks: ["t1", "t2"])
            let occurrences = Set(named.map(\.occurrence))
            let words: [TrackID: Set<WordID>] = ["t1": Set(occurrences.map(\.word))]
            var (alone, whole) = ([Double](), [Double]())
            for _ in 1...10 {
                let start = ContinuousClock.now
                let lost = session.wordsLost(in: [range], naming: occurrences, on: ["t1", "t2"])
                let counted = ContinuousClock.now
                let line = await TranscriptTextView.lostWords(marks, words, text, session)
                whole.append(Self.milliseconds(.now - counted))
                alone.append(Self.milliseconds(counted - start))
                #expect(!lost.isEmpty && line.hasPrefix("Speaker 2 (\(lost.count)): "))
            }
            print(
                "bench report: TranscriptTextBenchmark other words of a cut of \(named.count) words: wordsLost p90 "
                    + "\(Self.p90(alone)) ms, the count of the pane p90 \(Self.p90(whole)) ms")
        }
    }
}
