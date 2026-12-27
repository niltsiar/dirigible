import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// Criterion N9 and N10 (the pure part): the zoom history, the strokes, H and back, and smart
/// zoom. A view is 1440 pt of a 2 h session at 48 kHz; the fit is 244,800 frames per point.
struct ZoomHistoryTests {
    static let fit = NavigationToggleTests.fit
    static func at(_ framesPerPoint: Double, _ origin: Double = 0) -> Zoom {
        Zoom(scale: TimelineScale(framesPerPoint: framesPerPoint), origin: origin)
    }

    var navigation = Navigation()
    var view = at(512, 1_000_000)

    /// Sends `input` from the current view and shows the result.
    mutating func send(_ input: NavigationInput) {
        if let zoom = navigation.handle(input, NavigationToggleTests.context(view)) { view = zoom }
    }

    @Test mutating func backAndForwardWalkTheZooms() {
        send(.zoom(by: 0.5, at: 0))
        #expect(view == Self.at(256, 1_000_000))
        send(.fitSession)
        #expect(navigation.canGoBack && !navigation.canGoForward)
        send(.back)
        #expect(view == Self.at(256, 1_000_000))
        send(.back)
        #expect(view == Self.at(512, 1_000_000))
        #expect(!navigation.canGoBack && navigation.canGoForward)
        send(.forward)
        send(.forward)
        #expect(view == Self.fit)
        send(.back)
        send(.zoom(by: 0.5, at: 0))
        #expect(!navigation.canGoForward, "a new zoom clears Forward")
    }
}
