import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// Timeline-navigation criteria N9 to N12 (the pure part): the page, the center, the clamps, the
/// document width, and the hold of the scale during a lane gesture. The view is 1440 pt wide at
/// 512 frames per point (737,280 visible frames) on a 2 h session at 48 kHz unless a test says
/// otherwise.
struct NavigationTests {
    static let twoHours = Frames(48_000 * 7200)
    static let scale = TimelineScale(framesPerPoint: 512)

    static func viewport(origin: Double, scale: TimelineScale = scale) -> Viewport {
        Viewport(scale: scale, origin: origin, width: 1440, end: twoHours, rate: 48_000)
    }

    static func handle(_ input: NavigationInput, origin: Double = 0, holdsScale: Bool = false) -> Zoom? {
        var navigation = Navigation()
        return navigation.handle(
            input, NavigationContext(viewport: viewport(origin: origin), playhead: 0, holdsScale: holdsScale))
    }
}

/// Criterion N3 and N8 (the pure part): the double-click toggle of the strip, and the position of
/// the view for the accessibility value.
struct NavigationToggleTests {
    static let zoomed = Zoom(scale: TimelineScale(framesPerPoint: 512), origin: 900_000)
    static let fit = Zoom(scale: TimelineScale(framesPerPoint: 244_800), origin: 0)

    static func context(_ zoom: Zoom) -> NavigationContext {
        NavigationContext(
            viewport: NavigationTests.viewport(origin: zoom.origin, scale: zoom.scale), playhead: 0, holdsScale: false)
    }
}
