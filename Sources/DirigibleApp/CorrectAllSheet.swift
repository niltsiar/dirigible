import DirigibleAudio
import DirigibleCore
import SwiftUI

/// The list of Correct All as a sheet. A view of its own: what it reads changes with each correction, and a run of the
/// window body measures each view of the window.
struct CorrectAllPresenter: View {
    let model: SessionWindow
    let studio: Studio

    var body: some View {
        Color.clear.sheet(
            isPresented: Binding(get: { model.transcriptCorrection?.list != nil }, set: { _ in }),
            onDismiss: { model.correctAllClosed() },
            content: {
                if let list = model.transcriptCorrection?.list {
                    CorrectAllSheet(model: model, studio: studio, list: list)
                }
            })
    }
}

/// A row for each place, with a box for each one that can change (decision 0023, Transcript pane: correct).
private struct CorrectAllSheet: View {
    let model: SessionWindow
    let studio: Studio
    let list: CorrectAllList

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: L10n.sheetCorrectAllTitle.format(list.phrase, list.newText)).font(.headline)
                .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
            List(list.rows) { CorrectAllRow(list: list, row: $0) }
                .frame(height: 320)
                .accessibilityIdentifier("correct.all.list")
            HStack {
                Spacer()
                Button(L10n.alertCancel.key) { model.cancelCorrectAll() }
                Button(L10n.counted(list.on.count, one: .sheetCorrectAllApplyOne, many: .sheetCorrectAllApply)) {
                    model.applyCorrectAll()
                }
                .keyboardShortcut(.defaultAction).disabled(!list.canApply(in: studio))
            }
        }
        .frame(width: 640)
        .padding(20)
        // A button has one key, so Esc has a second Cancel with no size, as in `UnusedFilesSheet`.
        .background {
            Button(L10n.alertCancel.key) { model.cancelCorrectAll() }.keyboardShortcut(.cancelAction)
                .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
        }
        .task(id: studio.sessionRevision) { await list.load(studio) }
    }
}

private struct CorrectAllRow: View {
    let list: CorrectAllList
    let row: CorrectAllList.Row

    var body: some View {
        let _ = list.countRow()
        let label = row.label(list.strings)
        let isOn = Binding(get: { list.on.contains(row.id) }, set: { list.set(row.id, on: $0) })
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // A stack keeps its width with no box. A `Group` with no view has no frame.
            ZStack {
                if row.reason == nil {
                    Toggle(isOn: isOn) { Text(verbatim: label) }.toggleStyle(.checkbox).labelsHidden()
                }
            }
            .frame(width: 16)
            texts
                .contentShape(Rectangle())
                // Long words can be cut at the end of the second line.
                .help(Text(verbatim: label))
                .onTapGesture { if row.reason == nil { isOn.wrappedValue.toggle() } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: label))
                .accessibilityAddTraits(.isStaticText)
                .accessibilityHidden(row.reason == nil)
        }
    }

    private var texts: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: row.time).monospacedDigit().frame(width: 56, alignment: .trailing)
            Text(verbatim: row.track).lineLimit(1).frame(width: 100, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                words.lineLimit(2)
                if let reason = row.reason { Text(verbatim: L10n.placeMessage(for: reason)).font(.callout) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(row.reason == nil ? .primary : .secondary)
    }

    /// The place in its words, with its new words after an arrow.
    private var words: Text {
        let place = Text(verbatim: row.place).bold()
        let change: Text =
            if let newPlace = row.newPlace {
                place.foregroundStyle(.secondary) + Text(verbatim: " \u{2192} ") + Text(verbatim: newPlace).bold()
            } else { place }
        return Text(verbatim: row.before.isEmpty ? "" : row.before + " ") + change + Text(verbatim: " " + row.after)
    }
}

extension CorrectAllList.Row {
    /// What VoiceOver reads: the words, the change, the time, the track, and why the place cannot change. `strings`
    /// gives the value of a key.
    func label(_ strings: (L10n) -> String) -> String {
        let words = [before, place, after].filter { !$0.isEmpty }.joined(separator: " ")
        let change = newPlace.map { String(format: strings(.sheetCorrectAllChange), place, $0) }
        return [words, change, time, track, reason.map(L10n.placeMessage)].compactMap(\.self).joined(separator: ", ")
    }
}
