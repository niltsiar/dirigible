import DirigibleCore
import SwiftUI

/// The notes of the Transcribe sheet: Replace existing words and the notes on the tracks, then `modelLines`. A sheet
/// is centered in its window, so the view keeps the height of its tallest state: the pop-ups stay in place when the
/// user picks a track. The free room is below the notes.
struct TranscribeNotes<ModelLines: View>: View {
    let draft: TranscribeDraft
    @Binding var replace: Bool
    @ViewBuilder let modelLines: ModelLines

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(draft.trackStates.enumerated()), id: \.offset) { _, state in
                VStack(alignment: .leading, spacing: 12) {
                    notes(state)
                    Color.clear.frame(height: TranscribeSheet.lineRegionHeight)
                }
                .hidden()
            }
            VStack(alignment: .leading, spacing: 12) {
                notes(draft)
                modelLines
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func notes(_ draft: TranscribeDraft) -> some View {
        if draft.offersReplace {
            Toggle(L10n.sheetTranscribeReplaceExisting.key, isOn: $replace).toggleStyle(.checkbox)
        }
        if let replace = draft.replaceNote { TranscribeSheet.note(replace) }
        if let corrections = draft.correctionsNote { TranscribeSheet.note(corrections) }
        if draft.needsReplace { TranscribeSheet.note(L10n.sheetTranscribeNoteNone.text) }
        ForEach(draft.trackNotes(), id: \.self) { TranscribeSheet.note($0, limit: 2) }
    }
}

extension TranscribeDraft {
    /// The states of the sheet that can have different notes on the tracks: All Tracks with Replace existing words
    /// off and on, and the track with the most words.
    var trackStates: [TranscribeDraft] {
        let targets = [tracks.count > 1 ? .all : nil, tracks.max { $0.words < $1.words }.map { Target.one($0.id) }]
        return targets.compactMap { $0 }.flatMap { target in
            [false, true].map { replace in
                var state = self
                (state.target, state.replace) = (target, replace)
                return state
            }
        }
    }
}
