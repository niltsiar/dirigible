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
    /// The four colors of a lane that a line crosses, in each palette.
    static let palettes: [(name: String, palette: LanePalette, dark: Bool)] = [
        ("light", .light, false), ("dark", .dark(accent: 0xFF00_7AFF), true),
    ]

    static func laneColors(_ palette: LanePalette) -> [(name: String, pixel: UInt32)] {
        [("lane", palette.lane), ("clip", palette.clip), ("peak", palette.peak), ("rms", palette.rms)]
    }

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

    static func shownGrid(dark: Bool) -> GridLayer {
        let grid = GridLayer()
        grid.show([100], left: 0, width: 500, height: 40, dark: dark)
        return grid
    }

    static func shownGuide(width: Double = 1) -> GuideLayer {
        let guide = GuideLayer()
        guide.feedback = {}
        guide.show(at: 12, width: width, height: 4)
        return guide
    }

    /// C1 clause a: the stronger strip of a line has a contrast of 2.0 or more over each lane color.
    /// Clause b: the core over the empty lane has a contrast of 3.0 or less, so a line stays calm.
    @Test func eachGridLineReadsOnEachLaneColor() throws {
        for (name, palette, dark) in Self.palettes {
            let grid = Self.shownGrid(dark: dark)
            let core = try #require(grid.fillColor)
            let strips = Self.fills(of: grid)
            for (lane, base) in Self.laneColors(palette) {
                let stronger = strips.map { contrast(Self.pixel($0, over: base), base) }.max() ?? 0
                #expect(stronger >= 2.0, "\(name) \(lane): stronger strip \(stronger)")
            }
            let onLane = contrast(Self.pixel(core, over: palette.lane), palette.lane)
            #expect(onLane <= 3.0, "\(name): core over the empty lane \(onLane)")
        }
    }

    /// C2: the stronger of the core and an edge of the guide has a contrast of 3.0 or more over each
    /// lane color. The left edge lies over the lane pixel. The right edge of a guide of width 1 on a
    /// grid line lies half over the grid edge strip, so each of its two halves is a row.
    @Test func theSnapGuideReadsOnEachLaneColor() throws {
        let guide = Self.shownGuide()
        let fills = Self.fills(of: guide)
        let core = try #require(fills.first { $0.alpha == 1 })
        let edge = try #require(fills.first { $0.alpha < 1 })
        for (name, palette, dark) in Self.palettes {
            let gridEdge = try #require(Self.fills(of: Self.shownGrid(dark: dark)).dropFirst().first)
            for (lane, base) in Self.laneColors(palette) {
                let coreContrast = contrast(Self.pixel(core, over: base), base)
                let bare = Self.pixel(edge, over: base)
                let onGridEdge = Self.pixel(edge, over: Self.pixel(gridEdge, over: base))
                for (row, pixel) in [("edge on the lane", bare), ("edge on a grid edge", onGridEdge)] {
                    let stronger = max(coreContrast, contrast(pixel, base))
                    #expect(stronger >= 3.0, "\(name) \(lane), \(row): stronger strip \(stronger)")
                }
            }
        }
    }

    /// C2: a shown guide over a light `peak` lane renders one pixel of each edge as black at 60 %
    /// over the lane (31435A), and the core pixels as the core color. An edge that is a layer
    /// border draws over its own yellow instead (665100).
    @Test func aRenderedGuideHasEachEdgeOverTheLaneColor() throws {
        let (width, height) = (24, 4)
        let peak: UInt32 = LanePalette.light.peak
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: width, height: height)
        root.backgroundColor = CGColor(
            srgbRed: CGFloat((peak >> 16) & 0xFF) / 255, green: CGFloat((peak >> 8) & 0xFF) / 255,
            blue: CGFloat(peak & 0xFF) / 255, alpha: 1)
        let guide = Self.shownGuide()
        root.addSublayer(guide)
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        root.render(in: context)
        let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        func rendered(_ x: Int) -> UInt32 {
            let at = 1 * width * 4 + x * 4
            return UInt32(data[at]) << 16 | UInt32(data[at + 1]) << 8 | UInt32(data[at + 2])
        }
        // The guide lies at x 10 to 14: edge, core, core, edge.
        let core = Self.pixel(NSColor.systemYellow.cgColor, over: peak) & 0xFF_FFFF
        let edge: UInt32 = 0x31_435A
        func near(_ a: UInt32, _ b: UInt32) -> Bool {
            [UInt32(16), 8, 0].allSatisfy { abs(Int((a >> $0) & 0xFF) - Int((b >> $0) & 0xFF)) <= 2 }
        }
        #expect(near(rendered(9), peak) && near(rendered(14), peak), "the pixels beside the guide stay the lane")
        #expect(near(rendered(10), edge) && near(rendered(13), edge), "edge pixel \(String(rendered(10), radix: 16))")
        #expect(near(rendered(11), core) && near(rendered(12), core), "core pixel \(String(rendered(11), radix: 16))")
    }

    /// Plan gate 1 item 1: a strip never trails its core, so each sublayer of a line has no implicit
    /// animation for a key that a show changes. A layer answers `action(forKey:)` with an animation
    /// only after its window shows it, so the lines go into a shown window first.
    @Test func theLineSublayersHaveNoImplicitAnimation() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: window.contentView?.bounds ?? .zero)
        host.wantsLayer = true
        window.contentView?.addSubview(host)
        let lines = [Self.shownGrid(dark: false), Self.shownGuide()]
        for line in lines { host.layer?.addSublayer(line) }
        window.orderFront(nil)
        drawNow(window)
        defer { window.close() }
        let layers = lines.flatMap { $0.sublayers ?? [] }
        #expect(layers.count >= 3, "the grid edge, the guide core, and the guide edges: \(layers.count)")
        let control = CALayer()
        host.layer?.addSublayer(control)
        drawNow(window)
        #expect(control.action(forKey: "position") != nil, "a plain layer in the shown window animates")
        for layer in layers {
            for key in ["position", "bounds", "path", "backgroundColor", "fillColor"] {
                #expect(layer.action(forKey: key) == nil, "\(type(of: layer)) animates \(key)")
            }
        }
    }
}
