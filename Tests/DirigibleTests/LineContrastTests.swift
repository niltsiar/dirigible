import AppKit
import Testing

@testable import DirigibleApp

/// The WCAG 2 linear value of the low channel of `channel`.
func linear(_ channel: UInt32) -> Double {
    let c = Double(channel & 0xFF) / 255
    return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
}

/// The WCAG 2 contrast ratio of two 0xRRGGBB pixels.
func contrast(_ a: UInt32, _ b: UInt32) -> Double {
    func luminance(_ pixel: UInt32) -> Double {
        0.2126 * linear(pixel >> 16) + 0.7152 * linear(pixel >> 8) + 0.0722 * linear(pixel)
    }
    let (x, y) = (luminance(a), luminance(b))
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
}

/// Run 2026-12-06-ui-polish-release-8, C1 and C2: a grid line and the snap guide read on each color
/// that a lane can show. Each test blends the color of a strip over the pixel that the screen draws
/// under it, and takes the contrast against the lane pixel beside the strip.
@MainActor struct LineContrastTests {
    /// The pixel that `color` draws over `base`: source-over in sRGB, each channel rounded.
    static func pixel(_ color: CGColor, over base: UInt32) -> UInt32 {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let parts = color.converted(to: srgb, intent: .defaultIntent, options: nil)?.components ?? []
        var result: UInt32 = 0xFF00_0000
        for (index, shift) in [UInt32(16), 8, 0].enumerated() {
            let under = Double((base >> shift) & 0xFF)
            let value = (parts[index] * parts[3] * 255 + under * (1 - parts[3])).rounded()
            result |= UInt32(value) << shift
        }
        return result
    }

    /// The fill of the layer and of each sublayer: the strips that the layer draws.
    static func fills(of layer: CALayer) -> [CGColor] {
        var colors: [CGColor] = []
        if let shape = layer as? CAShapeLayer, shape.path != nil, let fill = shape.fillColor {
            colors.append(fill)
        } else if let fill = layer.backgroundColor {
            colors.append(fill)
        }
        return colors + (layer.sublayers ?? []).flatMap { fills(of: $0) }
    }
}
