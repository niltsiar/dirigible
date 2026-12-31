import AppKit
import DirigibleCore
import DirigibleTimeline
import TestSupport
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The find color of the match in the text of the Transcript tab.
extension TranscriptFindTests {
    /// The texts that have `color` as the rendering attribute `key`.
    private func texts(_ key: NSAttributedString.Key, _ color: NSColor, _ pane: TranscriptTextView) -> [String] {
        guard let manager = pane.textLayoutManager, let content = manager.textContentManager else { return [] }
        let start = manager.documentRange.location
        var found: [String] = []
        manager.enumerateRenderingAttributes(from: start, reverse: false) { _, attributes, range in
            if attributes[key] as? NSColor == color {
                let location = content.offset(from: start, to: range.location)
                let length = content.offset(from: range.location, to: range.endLocation)
                found.append((pane.string as NSString).substring(with: NSRange(location: location, length: length)))
            }
            return true
        }
        return found
    }

    /// The words of `expected`, and no other text, have the find color and black text.
    private func expectMark(
        _ expected: [String], _ pane: TranscriptTextView, _ comment: Comment? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let (back, front) = (texts(.backgroundColor, .findHighlightColor, pane), texts(.foregroundColor, .black, pane))
        #expect(back == expected, comment, sourceLocation: sourceLocation)
        #expect(front == expected, comment, sourceLocation: sourceLocation)
    }

    /// The parts of the pixels of a word on the screen that are yellow, dark, and light. The window is dark, so black
    /// text on yellow has no light pixel, and the white text of a word with no mark has some.
    private struct Look {
        var yellow = 0.0
        var dark = 0.0
        var light = 0.0
        var isMarked: Bool { yellow > 0.5 && dark > 0 && light == 0 }
        var isPlain: Bool { yellow == 0 && light > 0 }
    }

    private func look(_ word: Int, _ pane: TranscriptTextView, _ window: NSWindow) async throws -> Look {
        let unit = try base.unit(word, in: pane)
        let segment = try #require(try base.segments(of: unit.text, in: pane).first).insetBy(dx: 1, dy: 1)
        drawNow(window)
        let image = try await TimelineColorTests.capture(window)
        let pixels = try TimelineRulerTests.pixels(of: pane.convert(segment, to: nil), image, window)
        var look = Look()
        for pixel in pixels {
            let (red, green, blue) = (pixel >> 16 & 0xFF, pixel >> 8 & 0xFF, pixel & 0xFF)
            if red > 200, green > 200, blue < 120 { look.yellow += 1 / Double(pixels.count) }
            if max(red, green, blue) < 100 { look.dark += 1 / Double(pixels.count) }
            if blue > 150 { look.light += 1 / Double(pixels.count) }
        }
        return look
    }

    /// The word `marked` gets the find color on the screen, and `plain` has none.
    private func expectScreen(
        marked: Int, plain: Int, _ pane: TranscriptTextView, _ window: NSWindow, _ state: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        var (match, other) = (Look(), Look())
        var fault: (any Error)?
        await untilHolds("the match has the find color, \(state)", sourceLocation: sourceLocation) {
            do {
                match = try await look(marked, pane, window)
                other = try await look(plain, pane, window)
            } catch {
                fault = error
                return true
            }
            return match.isMarked && other.isPlain
        }
        if let fault { throw fault }
        #expect(match.isMarked, "\(state): \(match)", sourceLocation: sourceLocation)
        #expect(other.isPlain, "\(state): \(other)", sourceLocation: sourceLocation)
    }

    @Test func theMatchHasTheFindColor() async throws {
        let (model, _, window, pane) = try await open()
        window.appearance = NSAppearance(named: .darkAqua)
        await find("word", model, window)
        try #require(model.transcriptFind.fieldHasFocus && model.transcriptFind.place == 0)
        expectMark(["Word"], pane)
        try await expectScreen(marked: 0, plain: 2, pane, window, "focus in the field")

        pressReturn(in: window)
        pressReturn(in: window)
        await settle(model)
        expectMark(["word,"], pane, "after a step")
        try await expectScreen(marked: 2, plain: 0, pane, window, "focus in the field, after a step")

        #expect(window.makeFirstResponder(pane))
        try await expectScreen(marked: 2, plain: 0, pane, window, "focus in the text")
        model.stepFind(.next)
        await settle(model)
        expectMark(["keyword"], pane, "after a step in the text")
        try await expectScreen(marked: 4, plain: 2, pane, window, "focus in the text, after a step")

        let other = try base.unit(1, in: pane).text
        pane.setSelectedRange(NSRange(location: pane.noticeLength + other.lowerBound, length: other.count))
        expectMark([], pane, "a selection that is no match")
        let color = pane.selectedTextAttributes[.backgroundColor] as? NSColor
        #expect(color != nil && color != .clear, "the selection has its color again: \(String(describing: color))")
        await model.close()

        let (long, _, longWindow, longPane) = try await open(Self.longSpeech, name: "long")
        await find("omegazzz alphazzzz", long, longWindow)
        expectMark(["omegazzz.", "alphazzzz"], longPane, "the header between the words has no mark")
        await long.close()
    }

    enum MarkEnd: CaseIterable { case cutAtTheEnd, moveOfTheWords, emptyField, rename, click }

    /// The mark goes with its match, and stays on the same words when only a header changes.
    @Test(arguments: MarkEnd.allCases) func theMarkFollowsTheText(_ end: MarkEnd) async throws {
        let (model, studio, window, pane) = try await open()
        let word = end == .cutAtTheEnd ? "end" : "keyword"
        await find(word, model, window)
        await until("the range of the match has its tint") {
            window.contentView?.layoutSubtreeIfNeeded()
            return pane.tinted.count == 1
        }
        expectMark([word], pane, "the mark is over the tint")

        switch end {
        case .cutAtTheEnd:
            model.run(.deleteCloseGap)
            await settle(model)
            try #require(pane.shown?.text.units.count == 5)
            expectMark([], pane)
        case .moveOfTheWords:
            // The words have a new time, so the match is no selection any more. The text of its line does not change.
            try studio.edit(ripple: false) { s throws(SessionError) in
                try s.rippleDelete(144_000..<240_000, on: ["t1"], naming: [])
            }
            await settle(model)
            try #require(model.transcriptFind.matches == [4..<5] && model.transcriptFind.place == nil)
            expectMark([], pane)
        case .emptyField:
            model.typeFind("")
            expectMark([], pane)
        case .rename:
            try studio.edit(ripple: false) { s throws(SessionError) in try s.renameTrack("t1", to: "Anchor") }
            await settle(model)
            try #require(pane.string.hasPrefix("Anchor"))
            expectMark([word], pane)
        case .click:
            let unit = try base.unit(4, in: pane).text
            pane.setSelectedRange(NSRange(location: pane.noticeLength + unit.lowerBound, length: 0))
            expectMark([], pane)
            let gray = texts(.backgroundColor, .unemphasizedSelectedContentBackgroundColor, pane)
            #expect(gray == [word], "Cut still takes the word, so its tint is back")
        }
        await model.close()
    }
}
