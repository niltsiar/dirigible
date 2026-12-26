import DirigibleCore
import SwiftUI

/// The Details of the EQ section: the low cut frequency, the shape of the low and the high band,
/// and the frequency and the Q of each band. Return, Tab, and each other focus loss edit the session
/// with the typed value, and a value outside its range beeps once and changes nothing. Only Esc
/// (`SessionWindow.dropDetailsEdit`) drops the typed value. The units head their columns, and each
/// text keeps one line: the rows of the widest table (`de`) stay inside the 320 pt of the popover.
struct EQDetails: View {
    let model: SessionWindow
    let track: Track
    @FocusState private var focus: Field?
    @Environment(\.colorScheme) private var colorScheme

    enum Field: Hashable {
        case highPass
        case hertz(EQBand)
        case q(EQBand)
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 4) {
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]).gridCellColumns(2)
                unit(L10n.inspectorHertz)
                unit(L10n.trackEQQ)
            }
            GridRow {
                Text(L10n.trackEQHighPass.key).fixedSize().gridCellColumns(2)
                hertzField(L10n.trackEQHighPass.text, value: highPass, field: .highPass)
                    .disabled(track.eq.highPass == nil)
            }
            ForEach(EQBand.allCases, id: \.self) { band in row(band) }
        }
        .controlSize(.small)
        // A disclosure group centers a narrower content.
        .frame(maxWidth: .infinity, alignment: .leading)
        // Return keeps the value and ends the edit, so the next Space plays (UI panel 4).
        .onSubmit {
            model.endDetailsEdit(track.id)
            focus = nil
        }
        .onChange(of: focus) { old, new in
            if let old, let draft = drafts?[old] { model.changeEQ(draft, track: track.id) }
            model.detailsDrafts[track.id] = new == nil ? nil : [:]
        }
        // Esc and each EQ control edit end the edit in the model first.
        .onChange(of: drafts == nil) { _, ended in
            if ended { focus = nil }
        }
        // A view that goes away gets no focus change, and its draft stays in the model.
        .onDisappear { model.endDetailsEdit(track.id) }
    }

    /// The typed value of each field since the last focus change; nil while no field has the focus.
    /// A SwiftUI number field sets its value at each key, so with no draft each part of a value ("1"
    /// and "15" of 150) is an edit or a beep. The field that takes the focus also sets its value,
    /// before `onChange(of: focus)`. Only the focused field sets its draft: after an edit, the field
    /// that lost the focus sets the old value of `track` for one pass, before the parent view gives
    /// the new track (recheck R6b).
    private var drafts: [Field: EQDetail]? { model.detailsDrafts[track.id] }

    private func unit(_ text: L10n) -> some View {
        Text(text.key).fixedSize().foregroundStyle(Color(nsColor: .popoverQuietText)).accessibilityHidden(true)
    }

    private func row(_ band: EQBand) -> some View {
        let name = L10n.eqBand(band)
        return GridRow {
            Text(verbatim: name).fixedSize()
            shape(band, name: name)
            hertzField(name, value: hertz(band), field: .hertz(band))
            qField(band, name: name)
        }
    }

    @ViewBuilder private func shape(_ band: EQBand, name: String) -> some View {
        if let shelf = EQShelfBand(band) {
            Picker(selection: peak(shelf, band)) {
                Text(L10n.trackEQShapeShelf.key).tag(false)
                Text(L10n.trackEQShapePeak.key).tag(true)
            } label: {
                Text(verbatim: L10n.eqLabel(.trackEQShapeLabel, name))
            }
            .labelsHidden()
            .fixedSize()
            // The pop-up does not take the color of `effectText`. As `popoverQuietText`, no dim in Dark Mode.
            .opacity(track.eq.plays || colorScheme == .dark ? 1 : 0.75)
        } else {
            Text(L10n.trackEQShapePeak.key).fixedSize().foregroundStyle(Color(nsColor: .popoverQuietText))
        }
    }

    private func hertzField(_ name: String, value: Binding<Int?>, field: Field) -> some View {
        TextField(name, value: value, format: .number)
            .labelsHidden()
            .focused($focus, equals: field)
            .frame(width: 58)
            .accessibilityLabel(Text(verbatim: L10n.eqLabel(.trackEQFrequencyLabel, name)))
    }

    @ViewBuilder private func qField(_ band: EQBand, name: String) -> some View {
        if let current = track.eq.q(of: band) {
            TextField(name, value: q(band, current), format: .number.precision(.fractionLength(2)))
                .labelsHidden()
                .focused($focus, equals: .q(band))
                .frame(width: 44)
                .accessibilityLabel(Text(verbatim: L10n.eqLabel(.trackEQQLabel, name)))
        }
    }

    /// With no low cut, the field shows the frequency that the Low cut box starts with
    /// (`setHighPass`), and not its title.
    private var highPass: Binding<Int?> {
        Binding(
            get: {
                guard case .highPass(let hertz)? = drafts?[.highPass] else {
                    return (track.eq.highPass ?? TrackEQ.Preset.voice.eq.highPass)?.hertz
                }
                return hertz
            },
            set: { hertz in setDraft(.highPass, hertz.map { .highPass(hertz: $0) }) })
    }

    private func hertz(_ band: EQBand) -> Binding<Int?> {
        Binding(
            get: {
                guard case .hertz(band, let hertz)? = drafts?[.hertz(band)] else { return track.eq.hertz(of: band) }
                return hertz
            },
            set: { hertz in setDraft(.hertz(band), hertz.map { .hertz(band, $0) }) })
    }

    /// A Q past the range of `Int` is a refused value.
    private func q(_ band: EQBand, _ current: TrackEQ.Q) -> Binding<Double> {
        Binding(
            get: {
                guard case .q(band, let hundredths)? = drafts?[.q(band)] else { return current.value }
                return Double(hundredths) / 100
            },
            set: { q in setDraft(.q(band), .q(band, hundredths: Int(exactly: (q * 100).rounded()) ?? .max)) })
    }

    /// A write after the end of the edit (Esc, an EQ control edit) goes nowhere.
    private func setDraft(_ field: Field, _ detail: EQDetail?) {
        if focus == field { model.detailsDrafts[track.id]?[field] = detail }
    }

    private func peak(_ shelf: EQShelfBand, _ band: EQBand) -> Binding<Bool> {
        Binding(
            get: { track.eq.q(of: band) != nil },
            set: { peak in
                model.endDetailsEdit(track.id)
                model.changeEQ(.shape(shelf, peak: peak), track: track.id)
            })
    }
}
