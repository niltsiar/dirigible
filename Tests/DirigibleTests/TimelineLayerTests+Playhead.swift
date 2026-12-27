import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The playhead is a neutral line with a halo and a head on the ruler (run timeline-clarity, L1-S5,
/// U-c2 and U-c3). It is red only as the record head of a take.
extension TimelineLayerTests {
    static let play = Playback.playing(Shuttle(direction: .forward, rate: .one))

    /// The sRGB components of a color, empty for no color.
    static func srgb(_ color: CGColor?) -> [Double] {
        guard let color, let space = CGColorSpace(name: CGColorSpace.sRGB),
            let parts = color.converted(to: space, intent: .defaultIntent, options: nil)?.components
        else { return [] }
        return parts.map { Double($0) }
    }

    /// systemRed in the appearance `name`.
    static func red(_ name: NSAppearance.Name) -> [Double] {
        var color: CGColor?
        NSAppearance(named: name)?.performAsCurrentDrawingAppearance { color = NSColor.systemRed.cgColor }
        return srgb(color)
    }

    static func same(_ a: [Double], _ b: [Double]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.01 }
    }
}
