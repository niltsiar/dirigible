import AppKit
import DirigibleAudio
import DirigibleCore
import SwiftUI

extension TrackHeaders {
    /// The header width from which a one-line row shows the follow glyph next to the `FX` button: the
    /// narrowest width where the four marks stay inside the row (`HeaderRowTests`, the sweep
    /// `theFollowGlyphWithAMatchFitsFromTheGateOnAOneLineRow`). Only a test sets `followMatchGate`.
    static let followMatchWidth = 191.0
    /// The header widths from which a row with no stage shows the `FX` button. On one line: the
    /// layout gate, as the layout text. On two lines: the narrowest width from which the name of a
    /// plain row keeps its 60 pt next to the button (`HeaderRowTests.theOffButtonShowsFromItsGate`).
    /// Under them a stage, a read, or an open popover still shows the button.
    static let fxOffWidth = layoutWidth
    static let fxOffTwoLineWidth = 252.0

    static func showsFXOff(width: Double, twoLines: Bool) -> Bool {
        width >= (twoLines ? fxOffTwoLineWidth : fxOffWidth)
    }
}

/// What the `FX` button of a header row shows (decisions 0083 D7, 0084 D7, and 0086). A stage is the
/// match, the EQ when it is not flat, the de-ess, the noise gate, and the compressor when they are not
/// off: off with no stage, on with a stage that plays, bypassed when no stage plays. A de-ess over
/// the limit of the session rate plays nothing, so it counts as bypassed.
enum FXState: Equatable {
    case off, on, bypassed

    init(_ track: Track, sampleRate: Int) {
        var bypassed: [Bool] = []
        if let match = track.match { bypassed.append(match.isBypassed) }
        if track.eq != .flat { bypassed.append(track.eq.isBypassed) }
        if track.deess != .off { bypassed.append(!track.deess.plays(sampleRate: sampleRate)) }
        if track.noiseGate != .off { bypassed.append(track.noiseGate.isBypassed) }
        if track.compressor != .off { bypassed.append(track.compressor.isBypassed) }
        if bypassed.isEmpty {
            self = .off
        } else {
            self = bypassed.allSatisfy { $0 } ? .bypassed : .on
        }
    }

    /// The accessibility value of the button. `text` gives the value of a key, so a test can read a table.
    func value(text: (L10n) -> String = { $0.text }) -> String {
        switch self {
        case .off: text(.trackFXValueOff)
        case .on: text(.trackFXValueOn)
        case .bypassed: text(.trackFXValueBypassed)
        }
    }

    /// The tooltip: a line for the match, a line for the EQ, a line for a de-ess, a noise gate, and a
    /// compressor that is not off, and the Option-click line. With no stage, one line.
    static func help(_ track: Track, sampleRate: Int, text: (L10n) -> String = { $0.text }) -> String {
        guard FXState(track, sampleRate: sampleRate) != .off else { return text(.trackFXHelpNone) }
        var lines: [String] = []
        if let match = track.match, let state = MatchMarkState(match, learning: false) {
            lines.append(state.help(reference: match.reference, text: text))
        }
        let eq: L10n
        if track.eq == .flat {
            eq = .trackFXHelpEQOff
        } else {
            eq = track.eq.isBypassed ? .trackFXHelpEQBypassed : .trackFXHelpEQOn
        }
        lines.append(text(eq))
        if track.deess != .off {
            let deess: L10n
            if track.deess.isBypassed {
                deess = .trackFXHelpDeEssBypassed
            } else {
                deess = track.deess.isInactive(sampleRate: sampleRate) ? .trackFXHelpDeEssInactive : .trackFXHelpDeEssOn
            }
            lines.append(text(deess))
        }
        if track.noiseGate != .off {
            lines.append(text(track.noiseGate.isBypassed ? .trackFXHelpGateBypassed : .trackFXHelpGateOn))
        }
        if track.compressor != .off {
            lines.append(text(track.compressor.isBypassed ? .trackFXHelpCompressorBypassed : .trackFXHelpCompressorOn))
        }
        lines.append(text(.trackFXHelpOption))
        return lines.joined(separator: "\n")
    }
}

/// The glyphs of a header row before the `FX` button, and the room that they, the button, and the
/// pan dial take from the name, so the name gives way first at each width gate (`HeaderRowTests`).
@MainActor struct HeaderGlyphs {
    /// A follow track shows its glyph where the row has room for it next to the `FX` button.
    let follow: Bool
    let nameMinWidth: Double

    init(_ track: Track, secondLine: Bool, followFits: Bool, fx: Bool, pan: Bool) {
        follow = track.isFollowTrack && (followFits || !fx)
        let role: Double = track.role == nil ? 0 : RoleGlyph.size + 8
        let glyph: Double = follow ? FollowGlyph.size + 8 : 0
        let room: Double = role + glyph + (fx ? FXButton.size + 8 : 0) + (pan ? PanDial.size + 8 : 0)
        nameMinWidth = max(0, (secondLine ? 60 : 54) - room)
    }
}

/// The `FX` button of a header row, after the name (UI panel 4 and 6): a click opens the effects
/// popover, and an Option-click bypasses or restores each stage (`SessionWindow.toggleFXBypass`).
/// The width gates of the row (`followMatchWidth`, `fxOffWidth`) hold at its 14 pt. During a Match
/// Voice read it shows a small progress wheel.
struct FXButton: View {
    static let size = 14.0
    let model: SessionWindow
    let track: Track
    let sampleRate: Int
    let learning: Bool
    /// From the row: false only for a track with no stage under `TrackHeaders.fxOffWidth`. An open
    /// popover keeps the button, because the popover closes with its anchor.
    let shows: Bool
    @State private var open = false

    var body: some View {
        if shows || open { button }
    }

    @ViewBuilder private var button: some View {
        let state = FXState(track, sampleRate: sampleRate)
        let reading: String = MatchMarkState.learning.value()
        Button(action: click) {
            if learning { ProgressView().controlSize(.mini) } else { Image(systemName: "fx") }
        }
        .buttonStyle(FXButtonStyle(state: learning ? .off : state, size: Self.size))
        .disabled(learning)
        .help(Text(verbatim: learning ? reading : FXState.help(track, sampleRate: sampleRate)))
        .accessibilityLabel(Text(L10n.inspectorEffects.key))
        .accessibilityValue(Text(verbatim: learning ? reading : state.value()))
        .background {
            if open { FXPopoverAnchor(model: model, track: track.id, close: { open = false }) }
        }
    }

    private func click() {
        if TrackToggles.isOptionClick(NSApp.currentEvent) {
            model.toggleFXBypass(track.id)
        } else {
            open = true
        }
    }
}

/// On: the glyph in white on an accent fill. Bypassed: an outline in the secondary color. Off: the
/// glyph alone in the secondary color. So the state is the shape, not the hue only.
private struct FXButtonStyle: ButtonStyle {
    let state: FXState
    let size: Double

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        configuration.label
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(state == .on ? Color.white : Color.secondary)
            .frame(width: size, height: size)
            .background { if state == .on { shape.fill(Color.accentColor) } }
            .overlay { if state == .bypassed { shape.strokeBorder(Color.secondary, lineWidth: 1) } }
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
