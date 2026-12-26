import AppKit
import DirigibleAudio
import DirigibleCore
import SwiftUI

/// What the `FX` button of a header row shows (decisions 0083 D7, 0084 D7, and 0086). A stage is the
/// match, the EQ when it is not flat, the de-ess, the noise gate, and the compressor when they are not
/// off: off with no stage, on with a stage that plays, bypassed when no stage plays. A de-ess over
/// the limit of the session rate plays nothing, so it counts as bypassed.
enum FXState: Equatable {
    case off, on, bypassed

    init(_ track: Track, sampleRate: Int) {
        let used = TrackEffect.used(on: track)
        if used.isEmpty {
            self = .off
        } else {
            self = used.contains { $0.plays(on: track, sampleRate: sampleRate) } ? .on : .bypassed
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

    init(_ track: Track, secondLine: Bool, followFits: Bool, pan: Bool) {
        follow = track.isFollowTrack && followFits
        let role: Double = track.role == nil ? 0 : RoleGlyph.size + 8
        let glyph: Double = follow ? FollowGlyph.size + 8 : 0
        let room: Double = role + glyph + FXButton.size + 8 + (pan ? PanDial.size + 8 : 0)
        nameMinWidth = max(0, (secondLine ? 60 : 54) - room)
    }
}

extension SessionWindow {
    /// Effects... of the Track menu and of the header menu: the lane of `track` scrolls into view, with
    /// no change of the playhead or the zoom, and its `FX` button opens the popover.
    func showEffects(_ track: TrackID) {
        guard let lane = studio?.session.tracks.firstIndex(where: { $0.id == track }) else { return }
        timelineView?.reveal(lane: lane)
        openEffects.insert(track)
    }

    /// A removed track takes its popover with it, so an Undo of the remove opens none. An edit that
    /// removes no open track writes nothing, so it runs no `FX` button body.
    func dropGoneEffects(in session: Session) {
        let gone = openEffects.filter { session.track($0) == nil }
        if !gone.isEmpty { openEffects.subtract(gone) }
    }
}

/// The `FX` button of a header row, after the name (UI panel 4 and 6): a click opens the effects
/// popover, and an Option-click bypasses or restores each stage (`SessionWindow.toggleFXBypass`).
/// Each row shows it at each header width, and the width gates of the row hold at its 18 pt. During a
/// Match Voice read it shows a small progress wheel.
struct FXButton: View {
    /// The width and the height of its box, of the arm, Monitor, M, and S boxes, and of a power switch.
    static let size = 18.0
    let model: SessionWindow
    let track: Track
    let sampleRate: Int
    let learning: Bool

    var body: some View {
        // Read here, not in a row, so an open or a close runs no row body.
        let open = model.openEffects.contains(track.id)
        let state = FXState(track, sampleRate: sampleRate)
        let reading: String = MatchMarkState.learning.value()
        Button(action: click) {
            if learning { ProgressView().controlSize(.mini) } else { Image(systemName: "fx") }
        }
        .buttonStyle(FXButtonStyle(state: learning ? .off : state))
        .disabled(learning)
        .help(Text(verbatim: learning ? reading : FXState.help(track, sampleRate: sampleRate)))
        .accessibilityLabel(Text(L10n.inspectorEffects.key))
        .accessibilityValue(Text(verbatim: learning ? reading : state.value()))
        .background {
            if open {
                FXPopoverAnchor(model: model, track: track.id, close: { model.openEffects.remove(track.id) })
            }
        }
    }

    private func click() {
        if TrackToggles.isOptionClick(NSApp.currentEvent) {
            model.toggleFXBypass(track.id)
        } else {
            model.openEffects.insert(track.id)
        }
    }
}

private struct FXButtonStyle: ButtonStyle {
    let state: FXState

    func makeBody(configuration: Configuration) -> some View {
        FXBox(state: state, pressed: configuration.isPressed) { configuration.label }
    }
}

/// The box of the `FX` button, with the size and the corners of the M and S boxes. Off: a border. On:
/// an accent fill with a white glyph. Bypassed: an accent border with a line through the box, over a
/// glyph in the label color. Pressed: a gray fill over the box. So the state is the shape, not the hue only.
struct FXBox<Content: View>: View {
    let state: FXState
    let pressed: Bool
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        content
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(glyph)
            .frame(width: FXButton.size, height: FXButton.size)
            .background { if state == .on { shape.fill(Color.accentColor) } }
            .overlay {
                switch state {
                case .off: shape.strokeBorder(Color.secondary)
                case .on: EmptyView()
                case .bypassed:
                    shape.strokeBorder(Color.accentColor, lineWidth: 1.5)
                    Path { path in
                        path.move(to: CGPoint(x: 3, y: 15))
                        path.addLine(to: CGPoint(x: 15, y: 3))
                    }
                    .stroke(Color.accentColor, lineWidth: 1.5)
                }
            }
            .overlay { if pressed { shape.fill(Color.primary.opacity(0.25)) } }
            .contentShape(Rectangle())
    }

    private var glyph: Color {
        switch state {
        case .off, .bypassed: .primary
        case .on: .white
        }
    }
}
