import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// C12: a marker link that its field refuses stops Close and Quit, so the user sees the rule before the
/// text goes. A take turns the field off, so there nothing stops.
extension TypedTextTests {
    @Test func aRefusedLinkStopsClose() async throws {
        let (model, studio) = try await openForCommands(app)
        let window = try #require(model.window)
        let inspector = try InspectorTests()
        model.timeline.marker = "h1"
        model.showMarkerInfo()
        _ = try await inspector.focusLink(window, model)
        try retype("nope", window)

        await model.close()

        try #require(!app.windows.isEmpty, "the close dropped the typed link")
        #expect(model.markerDraft?.refused == true && model.inspectorTab == .marker)
        model.timeline.marker = nil
        model.inspectorTab = .clip
        #expect(app.applicationShouldTerminate(NSApp) == .terminateCancel)
        #expect(model.inspectorTab == .marker && model.timeline.marker == "h1" && model.markerDraft?.text == "nope")

        _ = try await inspector.focusLink(window, model)
        inspector.press("\u{1b}", 53, window)
        await until("Esc drops the typed link") { model.markerDraft == nil }
        await model.close()
        #expect(app.windows.isEmpty && studio.session.markers["h1"]?.url == nil)
    }

    @Test func aRefusedLinkDoesNotStopACloseInATake() async throws {
        let (model, studio) = try await openForCommands(app)
        studio.environment = hal.environment
        if !model.showsInspector { model.toggleInspector() }
        model.timeline.marker = "h1"
        model.selectInspectorTab(.marker)
        model.typeMarker("nope", in: .url, of: "h1")
        model.commitMarker()
        #expect(await model.startTake(armed: ["t1"], playhead: nil) == .started(take: 1))
        try #require(model.markerDraft?.refused == true && !model.canEdit)

        await model.close()

        #expect(app.windows.isEmpty && studio.transport == .idle && model.markerDraft == nil)
        await until("the device is free") { hal.isFree }
    }
}
