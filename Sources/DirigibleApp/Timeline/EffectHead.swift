import SwiftUI

/// The first rows of a section of the effects popover: the power switch, the name as a heading, a
/// control, and the disclosure. A folded section shows the purpose of the effect under them.
struct EffectHead<Trailing: View>: View {
    let effect: TrackEffect
    /// Nil for a match row with no match, which has nothing to switch and nothing to unfold.
    let power: Binding<Bool>?
    /// Nil for a section that does not fold.
    var folds: Binding<EffectFolds>?
    /// False turns the switch off. The control has its own rule, and the disclosure, which makes no edit,
    /// stays on.
    var enabled = true
    /// The text under the name in place of the purpose of the effect.
    var line: String?
    @ViewBuilder let trailing: Trailing

    private var isFolded: Bool { folds?.wrappedValue.isFolded(effect) == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                if let power {
                    Toggle(isOn: folds?.unfolding(power, of: effect) ?? power) { Text(effect.title.key) }
                        .toggleStyle(PowerToggleStyle())
                        .disabled(!enabled)
                } else {
                    Color.clear.frame(width: FXButton.size, height: FXButton.size)
                }
                Text(effect.title.key).font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
                    .help(Text(effect.purpose.key))
                    .onTapGesture { if power != nil, let folds { folds.wrappedValue.toggle(effect) } }
                Spacer(minLength: 0)
                trailing
                if power != nil, let folds { FoldButton(effect: effect, folds: folds) }
            }
            if power == nil || isFolded {
                Text(verbatim: line ?? effect.purpose.text).font(.system(size: 11))
                    .foregroundStyle(Color(nsColor: .popoverQuietText))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 26)
            }
        }
    }
}

/// The disclosure of a section. VoiceOver reads it as a switch that shows the controls of the effect.
private struct FoldButton: View {
    let effect: TrackEffect
    @Binding var folds: EffectFolds

    var body: some View {
        Button {
            folds.toggle(effect)
        } label: {
            Image(systemName: folds.isFolded(effect) ? "chevron.right" : "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(nsColor: .popoverQuietText))
                .frame(width: 12, height: FXButton.size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: Binding(get: { !folds.isFolded(effect) }, set: { _ in folds.toggle(effect) })) {
                Text(verbatim: L10n.trackFXControlsLabel.format(effect.title.text))
            }
        }
    }
}

extension Binding where Value == EffectFolds {
    /// `power`, which also unfolds the section of `effect` at power on.
    @MainActor fileprivate func unfolding(_ power: Binding<Bool>, of effect: TrackEffect) -> Binding<Bool> {
        Binding<Bool>(
            get: { power.wrappedValue },
            set: { on in
                power.wrappedValue = on
                wrappedValue.powered(effect, on: on)
            })
    }
}

extension EffectHead where Trailing == EmptyView {
    init(effect: TrackEffect, power: Binding<Bool>, folds: Binding<EffectFolds>?, enabled: Bool) {
        self.init(effect: effect, power: power, folds: folds, enabled: enabled) { EmptyView() }
    }
}

/// The power switch of a stage or of the chain. On is a white symbol on an accent fill, and off is
/// the symbol in a box with no fill, so the shape shows the state. VoiceOver reads it as a switch
/// with its label.
struct PowerToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        Button {
            configuration.isOn.toggle()
        } label: {
            Image(systemName: "power").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(configuration.isOn ? Color.white : Color(nsColor: .popoverQuietText))
                .frame(width: FXButton.size, height: FXButton.size)
                .background { if configuration.isOn { shape.fill(Color.accentColor) } }
                .overlay { if !configuration.isOn { shape.strokeBorder(Color.secondary) } }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
