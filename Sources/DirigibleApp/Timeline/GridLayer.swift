import AppKit

/// The grid lines of View > Grid (snap-to-grid run, decision 0020): one layer with a line at each
/// grid line in the shown part of the lanes, over the lane pixels and under the playhead. A line is
/// a core strip 1 pt wide and an edge strip of the opposite tone 1 pt wide on its right, so it reads
/// on a light and on a dark lane color. It is a layer like the playhead, so a toggle or a scroll
/// never draws a lane pixel (decision 0022).
final class GridLayer: CAShapeLayer {
    /// The document x of each line that shows; empty while hidden. A test reads it.
    private(set) var lineXs: [Double] = []

    /// The edge strip of each line: a sublayer, because a shape layer has one path and one fill.
    private let edge = CAShapeLayer()

    override init() {
        super.init()
        // Over the lanes (0), under the playhead (10).
        zPosition = 5
        isHidden = true
        edge.actions = still("position", "bounds", "path", "fillColor")
        addSublayer(edge)
    }

    override init(layer: Any) { super.init(layer: layer) }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// No implicit animation: the lines follow a scroll.
    override func action(forKey event: String) -> (any CAAction)? { nil }

    /// Shows a line at each document x of `xs`, `height` high, in the shown part that starts at
    /// `left` and is `width` wide. Light mode: a core of black at 35 % and an edge of white at 50 %.
    /// Dark Mode: a core of white at 30 % and an edge of black at 50 %.
    func show(_ xs: [Double], left: Double, width: Double, height: Double, dark: Bool) {
        lineXs = xs
        frame = CGRect(x: left, y: 0, width: width, height: height)
        let core = CGMutablePath()
        let side = CGMutablePath()
        for x in xs {
            core.addRect(CGRect(x: x - left - 0.5, y: 0, width: 1, height: height))
            side.addRect(CGRect(x: x - left + 0.5, y: 0, width: 1, height: height))
        }
        path = core
        fillColor = CGColor(gray: dark ? 1 : 0, alpha: dark ? 0.3 : 0.35)
        edge.frame = bounds
        edge.path = side
        edge.fillColor = CGColor(gray: dark ? 0 : 1, alpha: 0.5)
        isHidden = false
    }

    func hide() {
        lineXs = []
        isHidden = true
    }
}
