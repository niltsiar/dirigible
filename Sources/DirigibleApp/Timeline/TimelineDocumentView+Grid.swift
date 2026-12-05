import AppKit
import DirigibleCore
import DirigibleTimeline

extension TimelineDocumentView {
    /// Places the grid lines for the shown part of the lanes, or hides them when View > Grid is off
    /// (snap-to-grid run C11). The one place: a scroll (`shownMoved`), a new size or zoom (`resize`),
    /// a palette change, and a toggle in each window call it. It draws no lane pixel.
    func updateGridLines() {
        guard let inputs, let scrollView, scrollView.model?.showsGrid == true, !inputs.session.tracks.isEmpty else {
            return grid.hide()
        }
        let (shown, scale) = (scrollView.shown, inputs.scale)
        let first = Frames(Int(max(0, shown.minX) * scale.framesPerPoint))
        let last = Frames(Int((shown.maxX * scale.framesPerPoint).rounded(.up)))
        let lines = TimeGrid(scale: scale, rate: inputs.session.sampleRate).lines(in: first...max(first, last))
        grid.show(
            lines.map { Double($0.count) / scale.framesPerPoint }, left: shown.minX, width: shown.width,
            height: frame.height, dark: palette.accent != nil)
    }
}
