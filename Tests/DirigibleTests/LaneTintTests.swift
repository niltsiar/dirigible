import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Run 2026-10-11-ui-polish-header C11 and C12: the lane of each track that the headers show as
/// selected gets one tint layer in the accent color, so the row and its lane read as one track.
@Suite(.serialized) @MainActor struct LaneTintTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    func open() async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        try await openLanes(app, try await timelinePackage(in: folder.url, tracks: 3, seconds: 20, audio: true))
    }

    /// The frames of the tint layers, top lane first.
    func tints(_ view: TimelineScrollView) -> [NSRect] {
        (view.lanes.tint.layer.sublayers ?? []).map(\.frame).sorted { $0.minY < $1.minY }
    }

    /// The rect of lane `lane` in the document view.
    func laneRect(_ lane: Int, _ view: TimelineScrollView) throws -> NSRect {
        let height = try #require(view.lanes.inputs?.laneHeight)
        return NSRect(x: 0, y: Double(lane) * height, width: view.lanes.bounds.width, height: height)
    }

    /// The accent of the palette at `alpha`, as the tint layer has it.
    func expected(_ palette: LanePalette, alpha: Double) -> [Double] {
        let accent = palette.outline
        return [accent >> 16 & 0xFF, accent >> 8 & 0xFF, accent & 0xFF].map { Double($0) / 255 } + [alpha]
    }

    /// C11: a header click and a range on t2 tint the lane of t2, Esc removes the tint, and a clip
    /// set gives none. The accent is at 8 % in light mode and at 10 % in Dark Mode.
    @Test func aSelectedTrackTintsItsLane() async throws {
        let (model, _, window, view) = try await open()
        drawNow(window)
        #expect(tints(view).isEmpty, "no tint with no selection")

        model.clickHeader("t2", flags: [])
        await until("the tint of t2") { tints(view).count == 1 }
        #expect(tints(view) == [try laneRect(1, view)], "a header click tints the lane of t2")
        for (appearance, alpha) in [(NSAppearance.Name.aqua, 0.08), (.darkAqua, 0.10)] {
            window.appearance = NSAppearance(named: appearance)
            drawNow(window)
            let palette = LanePalette.pick(for: try #require(NSAppearance(named: appearance)))
            let color = try #require(view.lanes.tint.layer.sublayers?.first?.backgroundColor?.components)
            let wanted = expected(palette, alpha: alpha)
            #expect(zip(color, wanted).allSatisfy { abs($0 - $1) < 0.002 }, "\(appearance): \(color), \(wanted)")
        }
        window.appearance = NSAppearance(named: .aqua)

        model.run(.deselectAll)
        await until("no tint after Esc") { tints(view).isEmpty }
        model.timeline.selection = .range(Marks(inPoint: 0, outPoint: 48_000, tracks: ["t2"]))
        await until("the tint of a range") { tints(view).count == 1 }
        #expect(tints(view) == [try laneRect(1, view)], "a range on t2 tints the lane of t2")
        model.timeline.selection = .clips(try #require(ClipSet(["c2"])))
        await until("no tint for a clip set") { tints(view).isEmpty }
        #expect(tints(view).isEmpty, "a clip set gives no tint (decision 0038)")
        await model.close()
    }
}
