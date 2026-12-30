import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp

/// The ways to the find field of the Transcript tab.
extension TranscriptFindTests {
    /// Command-F goes to the field with the focus in the tab. With the focus in the lanes, it is Edit > Fade.
    @Test func commandFWithTheFocusInTheTextGoesToTheField() async throws {
        let (model, studio, window, pane) = try await open()
        model.timeline.selection = .range(Marks(inPoint: 0, outPoint: 960_000, tracks: ["t1"]))
        try #require(window.firstResponder === pane)

        #expect(press("f", 3, .command, in: window), "the window left Command-F to the menu")
        #expect(model.transcriptFind.fieldHasFocus && !studio.canUndo, "Command-F in the text faded")

        await find("one", model, window)
        #expect(press("f", 3, .command, in: window))
        press("x", 7, in: window)
        #expect(model.transcriptFind.query == "x", "Command-F in the field did not select its text")

        window.makeFirstResponder(model.timelineView?.lanes)
        model.timeline.selection = .range(Marks(inPoint: 0, outPoint: 960_000, tracks: ["t1"]))
        #expect(!press("f", 3, .command, in: window), "the window took Command-F of the lanes")
        app.timeline(.fade, event: commandKey("f", code: 3, in: window), in: window)
        #expect(studio.canUndo && !model.transcriptFind.fieldHasFocus, "Command-F in the lanes made no fade")
        await model.close()
    }

    enum Start: CaseIterable { case closed, otherTab, lanes, text, field }

    @Test(arguments: Start.allCases) func theMenuItemGoesToTheFieldFrom(_ start: Start) async throws {
        let (model, _, window, pane) = try await open()
        switch start {
        case .closed: model.toggleInspector()
        case .otherTab: model.selectInspectorTab(.clip)
        case .lanes: window.makeFirstResponder(model.timelineView?.lanes)
        case .text: try #require(window.firstResponder === pane)
        case .field: model.focusFind()
        }
        if start == .closed || start == .otherTab {
            await until("the tab goes") {
                window.contentView?.layoutSubtreeIfNeeded()
                return pane.window == nil
            }
        }
        #expect(model.canFindInTranscript)

        model.findInTranscript()

        await until("the field has the focus") {
            window.contentView?.layoutSubtreeIfNeeded()
            return model.transcriptFind.fieldHasFocus
        }
        #expect(model.showsInspector && model.inspectorTab == .transcript)
        await find("word", model, window)
        #expect(model.transcriptFind.place == 0, "a letter did not go to the search")
        await model.close()
    }

    @Test func withNoTranscriptTheMenuItemIsOff() async throws {
        let (model, _, window, _) = try await base.open(try await base.package(spoken: false))
        #expect(!model.canFindInTranscript && !model.canStepFind)
        model.findInTranscript()
        #expect(!model.showsInspector && window.firstResponder === model.timelineView?.lanes)
        await model.close()
    }

    /// The keys of the menu that a field uses go to the find field, and a hide of the inspector frees them.
    @Test func theFieldKeepsItsKeysUntilTheInspectorHides() async throws {
        let (model, studio, window, _) = try await open()
        await find("on", model, window)
        app.transport(.playStop, event: key(.keyDown, " ", code: 49, in: window), in: window)
        #expect(model.transcriptFind.query == "on " && studio.playback == .stopped)
        app.timeline(.renameTrack, event: key(.keyDown, "\r", code: 36, in: window), in: window)
        await model.settleTransport()
        #expect(model.renamingTrack == nil && studio.playhead == 72_000, "Return in the field is no step")

        model.toggleInspector()
        #expect(window.firstResponder === model.timelineView?.lanes)
        await model.close()
    }
}
