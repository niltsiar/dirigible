import DirigibleAudio
import DirigibleCore
import Foundation
import SwiftUI

/// The curve of the EQ section (UI panel 7): the gain of the match and the EQ of a track at
/// log-spaced frequencies from 20 Hz to 20 kHz, and no higher than half the session rate, where the
/// response mirrors. `TrackCurve` gives each value (decision 0083 D2), so the app has no filter math
/// of its own.
struct EQCurve: Equatable {
    static let pointCount = 129
    static let lowest = 20.0
    static let highest = 20_000.0
    /// The dB from the 0 dB line to the top edge and to the bottom edge.
    static let range = 15.0
    let hertz: [Double]
    let decibels: [Double]

    init(track: Track, sampleRate: Int) {
        var hertz: [Double] = []
        let ratio: Double = Self.highest / Self.lowest
        let nyquist = Double(sampleRate) / 2
        for index in 0..<Self.pointCount {
            let fraction: Double = Double(index) / Double(Self.pointCount - 1)
            let point = Self.lowest * pow(ratio, fraction)
            guard point <= nyquist else { break }
            hertz.append(point)
        }
        self.hertz = hertz
        decibels = TrackCurve.decibels(of: track, at: hertz, sampleRate: sampleRate)
    }

    /// The x of `hertz` in 0...1: its log position from 20 Hz to 20 kHz.
    static func x(hertz: Double) -> Double {
        log10(hertz / lowest) / log10(highest / lowest)
    }

    /// The y of `decibels` in 0...1, 0 at the bottom: 0 dB is the middle, and a value past the range
    /// stays at the edge.
    static func y(decibels: Double) -> Double {
        min(1, max(0, 0.5 + decibels / (2 * range)))
    }
}

/// The view of `EQCurve`, about 72 pt high. It draws only when the curve changes, never during
/// play, so it costs nothing while the session plays. VoiceOver reads the controls, not the curve.
struct EQCurveView: View {
    static let height = 72.0
    let curve: EQCurve
    /// False draws the line gray, as the sliders of an effect that does not play.
    let plays: Bool

    var body: some View {
        Canvas { context, size in
            context.stroke(grid(size), with: .color(.secondary.opacity(0.35)), lineWidth: 0.5)
            context.stroke(line(size), with: .color(plays ? .accentColor : .secondary), lineWidth: 1.5)
            labels(context, size)
        }
        .frame(height: Self.height)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .accessibilityHidden(true)
    }

    /// The lines at -12, -6, 0, +6, and +12 dB, and at 100 Hz, 1 kHz, and 10 kHz.
    nonisolated private func grid(_ size: CGSize) -> Path {
        let (width, height) = (Double(size.width), Double(size.height))
        var path = Path()
        for decibels in [-12.0, -6.0, 0.0, 6.0, 12.0] {
            let y: Double = (1 - EQCurve.y(decibels: decibels)) * height
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: width, y: y))
        }
        for hertz in [100.0, 1_000.0, 10_000.0] {
            let x: Double = EQCurve.x(hertz: hertz) * width
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: height))
        }
        return path
    }

    /// The labels of the three frequency lines and of the two outer gain lines, inside the curve: under
    /// the +12 dB line and over the -12 dB line, so no gain line goes through a text.
    nonisolated private func labels(_ context: GraphicsContext, _ size: CGSize) {
        let (width, height) = (Double(size.width), Double(size.height))
        func draw(_ text: String, at point: CGPoint, anchor: UnitPoint) {
            let label = Text(verbatim: text).font(.system(size: 10))
                .foregroundStyle(Color(nsColor: .popoverQuietText))
            context.draw(label, at: point, anchor: anchor)
        }
        func y(_ decibels: Double) -> Double { (1 - EQCurve.y(decibels: decibels)) * height }
        for (text, hertz) in [("100", 100.0), ("1k", 1_000.0), ("10k", 10_000.0)] {
            let x: Double = EQCurve.x(hertz: hertz) * width
            draw(text, at: CGPoint(x: x + 2, y: y(-12)), anchor: .bottomLeading)
        }
        draw("+12", at: CGPoint(x: 2, y: y(12)), anchor: .topLeading)
        draw("-12", at: CGPoint(x: 2, y: y(-12)), anchor: .bottomLeading)
    }

    nonisolated private func line(_ size: CGSize) -> Path {
        let (width, height) = (Double(size.width), Double(size.height))
        var path = Path()
        for index in curve.hertz.indices {
            let x: Double = EQCurve.x(hertz: curve.hertz[index]) * width
            let y: Double = (1 - EQCurve.y(decibels: curve.decibels[index])) * height
            if index == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }
}
