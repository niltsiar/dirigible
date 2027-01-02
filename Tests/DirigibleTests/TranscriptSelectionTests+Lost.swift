import AppKit
import DirigibleCore
import DirigibleTimeline
import TestSupport
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The row with the other words that Cut removes (criteria C26 and C27 of run ui-polish-release-10).
extension TranscriptSelectionTests {
    @MainActor final class Heard {
        var texts: [String] = []
    }

    /// One session window with the English text of the row. `heard` has what VoiceOver says of the row.
    struct RowWindow {
        let model: SessionWindow
        let studio: Studio
        let window: NSWindow
        var pane: TranscriptTextView
        let heard: Heard
    }

    func rowWindow(
        host: [(Double, Double, String)] = Self.host, guest: [(Double, Double, String)] = [], follow: [TrackID] = []
    ) async throws -> RowWindow {
        let (model, studio, window, _, pane) = try await shown(host: host, guest: guest, follow: follow)
        let heard = Heard()
        model.transcriptLost.text = englishText
        model.transcriptLost.announce = { heard.texts.append($0) }
        return RowWindow(model: model, studio: studio, window: window, pane: pane, heard: heard)
    }

    /// The row under the text, after the window lays it out.
    func row(_ window: NSWindow) -> NSTextField? {
        func find(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.accessibilityIdentifier() == "transcript.lost" { return field }
            return view.subviews.lazy.compactMap(find).first
        }
        return window.contentView.flatMap(find)
    }

    /// Waits for the text of the session and for the count, then reads the row and its tooltip.
    private func expectRow(
        _ line: String, _ shown: RowWindow, _ comment: Comment? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await until("the pane shows the session", sourceLocation: sourceLocation) {
            settle(shown.window)
            return shown.pane.currentText != nil && shown.pane.shownSelection == shown.model.timeline.selection
        }
        await shown.model.transcriptLost.count?.value
        #expect(shown.model.transcriptLost.line == line, comment, sourceLocation: sourceLocation)
        await until("the row draws its text", sourceLocation: sourceLocation) {
            settle(shown.window)
            return row(shown.window)?.stringValue == shown.model.transcriptLost.line
        }
        #expect(row(shown.window)?.toolTip == (line.isEmpty ? nil : line), comment, sourceLocation: sourceLocation)
    }

    /// Imports `words` on `track`, which gets a clip when the session does not have it.
    private func say(_ words: [(Double, Double, String)], on track: TrackID, _ name: String, _ studio: Studio) throws {
        let file = try Self.transcript(words)
        try studio.edit(ripple: false) { s throws(SessionError) in
            if s.track(track) == nil {
                try s.addFile(AudioFile(id: "f3", path: "f3.wav", layout: .mono, length: 960_000))
                try s.addTrack(track, name: name, layout: .mono)
                try s.place(Clip(id: "f3", file: "f3", start: 0, offset: 0, length: 960_000), on: track)
            }
            try s.importTranscript(file, name: name, track: track, at: 0)
        }
    }

    /// Shows the Clip tab, runs `change`, and shows the Transcript tab again with a new pane.
    private func changeTab(_ shown: RowWindow, _ change: () throws -> Void = {}) async throws -> RowWindow {
        shown.model.selectInspectorTab(.clip)
        await until("the pane goes") {
            settle(shown.window)
            return shown.pane.window == nil
        }
        try change()
        shown.model.showTranscript()
        var next = shown
        next.pane = try await base.waitForPane(shown.window)
        try #require(next.pane !== shown.pane, "the tab change makes no new pane")
        return next
    }

    enum LostCase: CaseIterable {
        case oneWord, tenWords, twoGuests, match, laneRange, caret, clickAfter, noOtherWord, wordsComeUnder
        case guestStopsFollowing, laneRangeThenMute, laneRangeBeforeTheCountEnds
        case clipInAnotherTab, tabChange, editInAnotherTab, newPaneBeforeTheCountEnds
    }

    @Test(arguments: LostCase.allCases) func theLineNamesTheOtherWords(_ lost: LostCase) async throws {
        let yes = [(1.1, 1.3, "yes")]
        let ten = (0..<10).map { index -> (Double, Double, String) in
            let start = 1 + Double(index) * 0.1
            return (start, start + 0.05, "g\(index)")
        }
        let guest =
            switch lost {
            case .tenWords: ten
            case .noOtherWord, .wordsComeUnder: [(8.0, 8.5, "later")]
            default: yes
            }
        let shown = try await rowWindow(guest: guest, follow: lost == .guestStopsFollowing ? ["t2"] : [])
        let (model, studio, pane) = (shown.model, shown.studio, shown.pane)
        let hello = try range("Hello", in: pane)
        let lanes = Selection.range(Marks(inPoint: 48_000, outPoint: 72_000, tracks: ["t1"]))
        let line = "Also cuts Guest (1): yes"

        switch lost {
        case .oneWord:
            pane.setSelectedRange(hello)
            await expectRow(line, shown)
        case .tenWords:
            pane.setSelectedRange(try range("Hello", "there", in: pane))
            await expectRow("Also cuts Guest (10): g0 g1 g2 g3 g4 g5 g6 g7 g8 g9", shown)
        case .twoGuests:
            try say([(1.2, 1.4, "right")], on: "t3", "Producer", studio)
            await expectRow("", shown)
            pane.setSelectedRange(try range("Hello", in: pane))
            await expectRow(line + "; Producer (1): right", shown)
        case .match:
            model.transcriptFind.announce = { _ in }
            model.typeFind("hello")
            await until("the match is the selection") { model.transcriptFind.place == 0 }
            await expectRow(line, shown)
        case .laneRange:
            model.timeline.selection = lanes
            await expectRow("", shown)
            #expect(pane.lostCounts == 0 && !pane.tinted.isEmpty)
        case .caret:
            pane.setSelectedRange(NSRange(location: hello.location + 1, length: 0))
            await expectRow("", shown)
            #expect(pane.lostCounts == 0)
        case .clickAfter:
            pane.setSelectedRange(hello)
            await expectRow(line, shown)
            pane.setSelectedRange(NSRange(location: try range("Third", in: pane).location, length: 0))
            await expectRow(line, shown, "Cut still takes the range")
        case .noOtherWord:
            pane.setSelectedRange(hello)
            await expectRow("", shown)
            #expect(pane.lostCounts == 1)
        case .wordsComeUnder:
            pane.setSelectedRange(hello)
            await expectRow("", shown)
            try say(yes, on: "t2", "Guest", studio)
            await expectRow(line, shown)
            #expect(shown.heard.texts.isEmpty, "an edit adds no speech")
        case .guestStopsFollowing:
            pane.setSelectedRange(hello)
            await expectRow("", shown)
            let replacements = pane.replacements
            try studio.edit(ripple: false) { s throws(SessionError) in try s.setFollowTrack(false, tracks: ["t2"]) }
            await expectRow(line, shown)
            #expect(pane.replacements == replacements, "the text is the same")
            #expect(shown.heard.texts.isEmpty, "an edit adds no speech")
        case .laneRangeThenMute:
            pane.setSelectedRange(hello)
            await expectRow(line, shown)
            model.timeline.selection = lanes
            await expectRow("", shown)
            try studio.edit(ripple: false) { s throws(SessionError) in try s.setMuted(true, tracks: ["t2"]) }
            await expectRow("", shown)
            #expect(pane.lostCounts == 1)
        case .laneRangeBeforeTheCountEnds:
            pane.setSelectedRange(hello)
            let count = try #require(model.transcriptLost.count)
            model.timeline.selection = lanes
            pane.show(lanes)
            await count.value
            await expectRow("", shown)
        case .clipInAnotherTab:
            pane.setSelectedRange(hello)
            await expectRow(line, shown)
            let next = try await changeTab(shown) { model.timeline.selection = set("f1") }
            await expectRow("", next)
        case .tabChange:
            pane.setSelectedRange(hello)
            await expectRow(line, shown)
            try #require(shown.heard.texts == [line])
            let next = try await changeTab(shown)
            await expectRow(line, next, "Cut still takes the range")
            #expect(next.pane.lostCounts == 1 && shown.heard.texts == [line], "the new pane speaks again")
        case .editInAnotherTab:
            pane.setSelectedRange(hello)
            await expectRow(line, shown)
            let next = try await changeTab(shown) {
                try say([(1.2, 1.4, "right")], on: "t3", "Producer", studio)
            }
            await expectRow(line + "; Producer (1): right", next)
            #expect(shown.heard.texts == [line], "an edit adds no speech")
        case .newPaneBeforeTheCountEnds:
            pane.setSelectedRange(hello)
            let count = try #require(model.transcriptLost.count)
            let scroll = TranscriptTextView.scrollView()
            let next = try #require(scroll.documentView as? TranscriptTextView)
            next.model = model
            model.timeline.selection = set("f1")
            next.show(model.timeline.selection)
            #expect(count.isCancelled, "the count of the old pane goes on")
            await expectRow("", shown)
        }
        await model.close()
    }

    /// The frames that a row with no fixed place would change.
    private struct Place: Equatable {
        let text: CGRect
        let scroll: CGRect
        let origin: Double
    }

    @Test func theRowKeepsTheTextInPlace() async throws {
        let host = (0..<600).map { index -> (Double, Double, String) in
            let start = 0.5 + Double(index) * 0.03
            return (start, start + 0.03, "w\(index)")
        }
        let shown = try await rowWindow(host: host, guest: [(18, 18.3, "yes")])
        let (model, window, pane) = (shown.model, shown.window, shown.pane)
        let scroll = try #require(pane.enclosingScrollView)
        func place() -> Place {
            settle(window)
            return Place(text: pane.frame, scroll: scroll.frame, origin: pane.scrollOrigin)
        }
        window.setFrame(NSRect(x: 100, y: 100, width: 1000, height: 500), display: true)
        settle(window)
        model.transcriptFollow.isOn = false
        if let manager = pane.textLayoutManager { manager.ensureLayout(for: manager.documentRange) }
        var before = place()
        await until("the end of the text is in view") {
            pane.scrollToEndOfDocument(nil)
            let last = before
            before = place()
            return before == last && before.origin > 0
        }

        let words = NSValue(range: try range("w585", "w599", in: pane))
        pane.setSelectedRanges([words], affinity: .downstream, stillSelecting: true)
        #expect(place() == before, "during the drag")
        pane.setSelectedRanges([words], affinity: .downstream, stillSelecting: false)
        await expectRow("Also cuts Guest (1): yes", shown)
        #expect(place() == before, "with the text in the row")
        model.timeline.selection = .none
        await expectRow("", shown)
        #expect(place() == before, "after the selection")
        await model.close()

        let (one, _, oneWindow, _) = try await base.open(try await base.package())
        one.showTranscript()
        let onePane = try await base.waitForPane(oneWindow)
        onePane.setSelectedRange(try range("Hello", in: onePane))
        await one.transcriptLost.count?.value
        settle(oneWindow)
        #expect(onePane.lostCounts == 1 && row(oneWindow) == nil, "one track has a row")
        await one.close()
    }

    @Test func aDragStepDoesNotCount() async throws {
        let shown = try await rowWindow(guest: [(1.1, 1.3, "yes")])
        let pane = shown.pane
        let (hello, both) = (try range("Hello", in: pane), try range("Hello", "there", in: pane))

        for step in 1...20 {
            pane.setSelectedRanges(
                [NSValue(range: step.isMultiple(of: 2) ? hello : both)], affinity: .downstream, stillSelecting: true)
        }
        pane.setSelectedRanges([NSValue(range: hello)], affinity: .downstream, stillSelecting: false)

        await expectRow("Also cuts Guest (1): yes", shown)
        #expect(pane.lostCounts == 1)
        await shown.model.close()
    }

    enum SpokenCase: CaseIterable { case drag, click, shiftKeys, editBeforeTheCountEnds }

    /// A selection of "Hello" speaks one time, and an edit after it adds no speech.
    @Test(arguments: SpokenCase.allCases) func voiceOverReadsTheLine(_ spoken: SpokenCase) async throws {
        let shown = try await rowWindow(guest: [(1.1, 1.3, "yes")])
        let (model, studio, window, pane) = (shown.model, shown.studio, shown.window, shown.pane)
        let hello = try range("Hello", in: pane)
        let line = "Also cuts Guest (1): yes"

        switch spoken {
        case .drag:
            for still in [true, true, false] {
                pane.setSelectedRanges([NSValue(range: hello)], affinity: .downstream, stillSelecting: still)
            }
        case .click:
            let start = hello.location - pane.noticeLength
            let point = pane.convert(try base.point(at: start..<start + hello.length, in: pane), to: nil)
            let number = window.windowNumber
            @Sendable func doubleClick(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: number, context: nil, eventNumber: 0, clickCount: 2, pressure: 1)
            }
            // The mouse-down runs its own event loop until the mouse-up. An event from before that loop can go to the
            // loop of another test, so the mouse-up comes from a timer.
            let up = Timer(timeInterval: 0.05, repeats: true) { _ in
                MainActor.assumeIsolated {
                    if let up = doubleClick(.leftMouseUp) { NSApp.postEvent(up, atStart: false) }
                }
            }
            RunLoop.main.add(up, forMode: .eventTracking)
            pane.mouseDown(with: try #require(doubleClick(.leftMouseDown)))
            up.invalidate()
        case .shiftKeys:
            pane.setSelectedRange(NSRange(location: hello.location, length: 0))
            app.transport(.seek(.nextClip), event: arrow(124, .shift, in: window), in: window)
            await model.settleTransport()
        case .editBeforeTheCountEnds:
            // The new text is ready before the selection, so the edit and its apply come before the count can end.
            let revision = studio.sessionRevision
            var next = studio.session
            try next.setMuted(true, tracks: ["t2"])
            let built = await TranscriptTextView.build(next, notices: [], revision: revision + 1)
            pane.setSelectedRange(hello)
            try studio.edit(ripple: false) { s throws(SessionError) in try s.setMuted(true, tracks: ["t2"]) }
            try #require(studio.sessionRevision == revision + 1 && pane.begin(revision: revision + 1))
            pane.apply(built)
            #expect(shown.heard.texts.isEmpty && pane.lostCounts == 2, "the apply comes before the first count ends")
        }
        try #require(pane.selectedRange() == hello)
        await expectRow(line, shown)
        #expect(shown.heard.texts == [line])

        let counts = pane.lostCounts
        try studio.edit(ripple: false) { s throws(SessionError) in try s.setGains(["f1": Gain(dB: -3)!]) }
        await expectRow(line, shown)
        #expect(pane.lostCounts == counts + 1 && shown.heard.texts == [line], "an edit adds no speech")
        await model.close()
    }

    @Test func aSearchSpeaksOnlyItsResult() async throws {
        let shown = try await rowWindow(
            host: [(1, 1.5, "word"), (6, 6.5, "word"), (11, 11.5, "word")],
            guest: [(1.1, 1.3, "yes"), (6.1, 6.3, "no"), (11.1, 11.3, "right")])
        let (model, pane, heard) = (shown.model, shown.pane, shown.heard)
        let (find, pauses) = (model.transcriptFind, Pauses())
        find.announce = { heard.texts.append($0) }
        find.typingPause = { await pauses.wait() }

        for query in ["w", "wo", "wor", "word"] {
            model.typeFind(query)
            await until("the match is the selection") { find.build == nil && find.place == 0 }
            await expectRow("Also cuts Guest (1): yes", shown)
        }
        #expect(heard.texts.isEmpty, "a letter spoke: \(heard.texts)")
        await until("each letter has its pause") { pauses.gates.count == 4 }
        for gate in pauses.gates { gate.open() }
        await until("VoiceOver says the count") { !heard.texts.isEmpty }
        for words in ["yes", "no"] {
            model.stepFind(.next)
            await model.settleTransport()
            await expectRow("Also cuts Guest (1): \(words)", shown)
        }

        let place = "word, \(L10n.transcriptFindPlace.text)"
        #expect(heard.texts == [L10n.transcriptFindCount.text, place, place])
        #expect(pane.lostCounts >= 3, "the matches had no count")
        await model.close()
    }
}
