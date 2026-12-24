import SwiftUI

/// The first row of a section of the effects popover: the power switch, the name as a heading, and
/// a control at the trailing edge.
struct EffectHead<Trailing: View>: View {
    let name: L10n
    @Binding var isOn: Bool
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Toggle(isOn: $isOn) { Text(name.key) }.toggleStyle(PowerToggleStyle())
            Text(name.key).font(.headline).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
        }
    }
}

extension EffectHead where Trailing == EmptyView {
    init(name: L10n, isOn: Binding<Bool>) {
        self.init(name: name, isOn: isOn) { EmptyView() }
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
                .frame(width: 18, height: 16)
                .background { if configuration.isOn { shape.fill(Color.accentColor) } }
                .overlay { if !configuration.isOn { shape.strokeBorder(Color.secondary) } }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
