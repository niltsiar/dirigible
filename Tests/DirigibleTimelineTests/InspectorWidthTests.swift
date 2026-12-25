import Testing

@testable import DirigibleTimeline

/// Run ui-polish-chrome criteria C10 and C11: the inspector width clamps to 240...400 pt and rounds
/// to whole points.
struct InspectorWidthTests {
    @Test func theWidthClampsAndRounds() {
        #expect(InspectorWidth(239).points == 240, "clamp")
        #expect(InspectorWidth(240).points == 240, "clamp")
        #expect(InspectorWidth(240.4).points == 240, "rounds to whole points")
        #expect(InspectorWidth(300).points == 300)
        #expect(InspectorWidth(400).points == 400, "clamp")
        #expect(InspectorWidth(401).points == 400, "clamp")
        #expect(InspectorWidth(-5).points == 240, "clamp")
        #expect(InspectorWidth(.nan).points == 270, "NaN gives the standard width")
        #expect(InspectorWidth.standard.points == 270)
    }

    /// 0024 P11: the key and its value type never change. A missing key or a text gives 270 pt.
    @Test func theKeyIsFrozenAndAStoredValueClamps() {
        #expect(InspectorWidth.defaultsKey == "view.inspector.width", "frozen key")
        #expect(InspectorWidth(stored: nil) == .standard)
        #expect(InspectorWidth(stored: "320") == .standard)
        #expect(InspectorWidth(stored: 320.0).points == 320)
        #expect(InspectorWidth(stored: 1000.0).points == 400)
        #expect(InspectorWidth(stored: -5.0).points == 240)
    }
}
