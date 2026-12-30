import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp

/// The search and the correction of the Transcript tab with the 27 000 units of `TranscriptTextBenchmark`, with -O
/// (`make bench FILTER=TranscriptFindBenchmark`). One typed letter takes 16 ms p90 or less on the main thread. One
/// correction holds the main thread for 50 ms p90 or less.
@MainActor struct TranscriptFindBenchmark {
    #if DEBUG
        static let (letterBudget, correctionBudget) = (Duration.milliseconds(300), Duration.seconds(1))
    #else
        static let (letterBudget, correctionBudget) = (Duration.milliseconds(16), Duration.milliseconds(50))
    #endif

    let find: TranscriptFindTests

    init() throws { find = try TranscriptFindTests() }

    func open() async throws -> (SessionWindow, Studio, NSWindow, TranscriptTextView) {
        let base = find.base
        let (model, studio, window, _) = try await base.open(
            try await TranscriptTextBenchmark.package(in: base.folder))
        model.transcriptFind.announce = { _ in }
        model.showTranscript()
        let pane = try await base.waitForPane(window)
        await find.settle(model)
        #expect(pane.shown?.text.units.count == 27_000)
        return (model, studio, window, pane)
    }

    private func draw(_ window: NSWindow, _ pane: TranscriptTextView) {
        window.contentView?.layoutSubtreeIfNeeded()
        pane.textLayoutManager?.textViewportLayoutController.layoutViewport()
        pane.displayIfNeeded()
    }

    /// The letters are "w" (in each word), "f" (in the last word only), and "x" (in no word), each typed over the
    /// letter before it. The playhead is in the middle, so the first match at it is far from both ends.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aLetterInTheFieldFitsSixteenMilliseconds() async throws {
        let (model, studio, window, pane) = try await open()
        let last = try #require(pane.shown?.text.units.last)
        let final = try CorrectedText("final")
        try studio.edit(ripple: false) { s throws(SessionError) in
            _ = try s.correctWords([last.occurrence], to: final)
        }
        await find.base.seek(studio, to: Frames(TranscriptTextBenchmark.frames.count / 2))
        await find.find("x", model, window)

        var times: [String: [Double]] = [:]
        var draws: [Double] = []
        for _ in 1...20 {
            for (letter, count) in [("w", 26_999), ("f", 1), ("x", 0)] {
                window.firstResponder?.tryToPerform(#selector(NSResponder.selectAll(_:)), with: nil)
                let (matches, selection) = (model.transcriptFind.matches, pane.selectedRange())
                let start = ContinuousClock.now
                find.press(letter, 0, in: window)
                let typed = ContinuousClock.now
                draw(window, pane)
                draws.append(TranscriptTextBenchmark.milliseconds(.now - typed))
                times[letter, default: []].append(TranscriptTextBenchmark.milliseconds(typed - start))
                #expect(model.transcriptFind.matches?.count == count, "\(letter)")
                #expect(
                    model.transcriptFind.matches != matches || pane.selectedRange() != selection,
                    "the letter \(letter) changed nothing")
            }
        }

        let all = times.values.flatMap { $0 }
        let p90 = TranscriptTextBenchmark.p90
        print(
            "bench report: TranscriptFindBenchmark letter over 27000 units: "
                + ["w", "f", "x"].map { "letter \($0) p90 \(p90(times[$0]!)) ms" }.joined(separator: ", ")
                + ", all letters p90 \(p90(all)) ms (max \(all.max()!), draw p90 \(p90(draws)))")
        for (letter, values) in times {
            expectWithinBudget(.milliseconds(p90(values)), Self.letterBudget, "letter \(letter) p90 \(p90(values)) ms")
        }
        window.close()
    }

    /// The longest pass of the main run loop from the start of the watch: the time that the main thread is busy.
    @MainActor private final class PassWatch {
        private(set) var longest = 0.0
        private var start = ContinuousClock.now
        private var observer: CFRunLoopObserver?

        init() {
            let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
            observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, .max) { [weak self] _, activity in
                MainActor.assumeIsolated { self?.note(activity) }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }

        private func note(_ activity: CFRunLoopActivity) {
            if activity == .afterWaiting {
                start = .now
            } else {
                longest = max(longest, TranscriptTextBenchmark.milliseconds(.now - start))
            }
        }

        func end() { CFRunLoopObserverInvalidate(observer) }
    }

    /// Corrects a word in the middle of the text, and waits until the pane shows it. The time is the longest pass of
    /// the main run loop from the Return to that text: the pass of the edit, or the one that applies the new text.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aCorrectionFitsFiftyMilliseconds() async throws {
        let (model, studio, window, pane) = try await open()
        window.makeFirstResponder(pane)

        var (edits, passes) = ([Double](), [Double]())
        for run in 0...20 {
            pane.pick(13_500..<13_501)
            model.correctWords()
            let editor = try #require(model.transcriptCorrection?.popover?.editor)
            editor.insertText("take\(run)", replacementRange: editor.selectedRange())
            await runLoopPass()
            let watch = PassWatch()
            let start = ContinuousClock.now
            model.applyCorrection()
            let edit = TranscriptTextBenchmark.milliseconds(.now - start)
            await until("the pane shows the correction") { pane.currentText != nil }
            await runLoopPass()
            watch.end()
            #expect(find.selected(pane) == "take\(run)")
            #expect(studio.session.words().count { $0.text.hasPrefix("take") } == 1)
            // Run 0 loads the popover and is not timed.
            if run > 0 { (edits, passes) = (edits + [edit], passes + [watch.longest]) }
        }

        let p90 = TranscriptTextBenchmark.p90
        print(
            "bench report: TranscriptFindBenchmark correction over 27000 units: "
                + "longest pass p90 \(p90(passes)) ms (max \(passes.max()!)), "
                + "edit p90 \(p90(edits)) ms (max \(edits.max()!))")
        expectWithinBudget(
            .milliseconds(p90(passes)), Self.correctionBudget, "longest pass of a correction p90 \(p90(passes)) ms")
        window.close()
    }
}
