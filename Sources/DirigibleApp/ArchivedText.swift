import SwiftUI

/// The text of a field in an archived session (decision 0072): plain text that the user can select and
/// copy, with the label and the identifier of its field.
struct ArchivedText: View {
    let text: String
    let label: L10n
    let identifier: String

    var body: some View {
        Text(verbatim: text)
            .textSelection(.enabled)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(Text(label.key))
            .accessibilityValue(Text(verbatim: text))
            .accessibilityIdentifier(identifier)
    }
}
