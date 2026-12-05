import AppKit

/// The grid lines of View > Grid (snap-to-grid run, decision 0020): one layer with a 1 pt line at
/// each grid line in the shown part of the lanes, over the lane pixels and under the playhead. It is
/// a layer like the playhead, so a toggle or a scroll never draws a lane pixel (decision 0022).
final class GridLayer: CAShapeLayer {
    /// The document x of each line that shows; empty while hidden. A test reads it.
    private(set) var lineXs: [Double] = []

    override init() {
        super.init()
        // Over the lanes (0), under the playhead (10).
        zPosition = 5
        isHidden = true
    }

    override init(layer: Any) { super.init(layer: layer) }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// No implicit animation: the lines follow a scroll.
    override func action(forKey event: String) -> (any CAAction)? { nil }

    /// Shows a line at each document x of `xs`, `height` high, in the shown part that starts at
    /// `left` and is `width` wide. Black at 12 % in light mode, white at 12 % in Dark Mode.
    func show(_ xs: [Double], left: Double, width: Double, height: Double, dark: Bool) {
        lineXs = xs
        frame = CGRect(x: left, y: 0, width: width, height: height)
        let path = CGMutablePath()
        for x in xs { path.addRect(CGRect(x: x - left - 0.5, y: 0, width: 1, height: height)) }
        self.path = path
        fillColor = CGColor(gray: dark ? 1 : 0, alpha: 0.12)
        isHidden = false
    }

    func hide() {
        lineXs = []
        isHidden = true
    }
}
