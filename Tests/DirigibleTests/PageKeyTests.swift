import AppKit
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Timeline-navigation criterion N12: Option-Page Down and Option-Page Up scroll one view with a
/// 10 % overlap; the scale stays; the origin stops at the ends; a page key during play holds the
/// follow (0017). 2 tracks of a 60 s clip.
@Suite(.serialized) @MainActor struct PageKeyTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    @Test func thePageKeysScrollOneViewAndStopAtTheEnds() async throws {
        let (model, _, _, view) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 60))
        view.viewWillMove(toWindow: nil)
        view.navigate(.zoomTo(Zoom(scale: TimelineScale(framesPerPoint: 256), origin: 0), stroke: .changed))
        let frames = view.visibleFrames
        model.run(.pageNext)
        #expect(abs(view.origin - 0.9 * frames) <= 256, "a page moves 90 % of the view: \(view.origin)")
        #expect(view.framesPerPoint == 256, "a page keeps the scale")
        model.run(.pagePrevious)
        model.run(.pagePrevious)
        #expect(view.origin == 0, "the first page stops at 0")
        for _ in 0..<20 { model.run(.pageNext) }
        #expect(abs(view.origin + frames - 60 * 48_000 * 1.02) <= 256, "the last page stops at the end")
        await model.close()
    }
}
