import AppKit

/// The snap guide (snap run, decision 0020): a yellow line over the lanes at the target of a snap,
/// with a black edge strip on each side so that it reads on a light and on a dark lane color. It is
/// a layer like the playhead, so it never changes a lane pixel. Each change from hidden to shown,
/// or to a new target, plays the alignment haptic once (a Force Touch trackpad only).
final class GuideLayer: CALayer {
    /// The haptic of a snap; a test counts the calls.
    var feedback: @MainActor () -> Void = {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// The yellow strip and the two edge strips beside it. A border would draw over the yellow.
    private let core = CALayer()
    private let edges = CAShapeLayer()

    override init() {
        super.init()
        core.backgroundColor = NSColor.systemYellow.cgColor
        edges.fillColor = CGColor(gray: 0, alpha: 0.6)
        core.actions = still("position", "bounds", "backgroundColor")
        edges.actions = still("position", "bounds", "path", "fillColor")
        addSublayer(core)
        addSublayer(edges)
        // Above the playhead (10), under the readout (20).
        zPosition = 11
        isHidden = true
    }

    override init(layer: Any) { super.init(layer: layer) }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// No implicit animation: the line follows the drag.
    override func action(forKey event: String) -> (any CAAction)? { nil }

    /// Shows the line at the document x `x` and `height` high; nil hides it. `width` is the playhead
    /// width rule: the core is `width + 1` pt wide and each edge is 1 pt wide, so the layer is
    /// `width + 3` pt wide, centered on `x`.
    @MainActor func show(at x: Double?, width: Double, height: Double) {
        guard let x else {
            isHidden = true
            return
        }
        if isHidden || position.x != x { feedback() }
        bounds = CGRect(x: 0, y: 0, width: width + 3, height: height)
        position = CGPoint(x: x, y: height / 2)
        core.frame = CGRect(x: 1, y: 0, width: width + 1, height: height)
        edges.frame = bounds
        let path = CGMutablePath()
        path.addRect(CGRect(x: 0, y: 0, width: 1, height: height))
        path.addRect(CGRect(x: width + 2, y: 0, width: 1, height: height))
        edges.path = path
        isHidden = false
    }
}
