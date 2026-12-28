import DirigibleAudio
import SwiftUI

/// The frame of the sheets of the sound tools (decisions 0054, 0064, and 0087): the controls of the
/// tool, Preview with Before, Result, and Removed Sound, and the footer with the lines and the
/// buttons of the tool. Space starts or stops Preview, and the preview stops when the sheet goes.
struct SoundPreviewSheet<Change: Equatable, Controls: View, Footer: View>: View {
    private let model: SessionWindow
    private let studio: Studio
    private let canPreview: Bool
    private let change: Change
    private let preview: @MainActor (Listen) async -> Void
    private let controls: Controls
    private let footer: Footer
    @State private var listen = Listen.result
    @FocusState private var hasFocus: Bool

    /// A new value of `change` renders the window of a running preview again. `preview` starts the
    /// preview of what the sheet shows when it runs.
    init(
        model: SessionWindow, studio: Studio, canPreview: Bool, change: Change,
        @ViewBuilder controls: () -> Controls, @ViewBuilder footer: () -> Footer,
        preview: @escaping @MainActor (Listen) async -> Void
    ) {
        (self.model, self.studio, self.canPreview, self.change) = (model, studio, canPreview, change)
        self.preview = preview
        (self.controls, self.footer) = (controls(), footer())
    }

    private var previewing: Bool { studio.effectPreviewState != .stopped }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            controls
            Divider()
            previewRow
            footer
        }
        .padding(20)
        .frame(width: 540)
        // `onKeyPress` gets a key only while a view in the sheet has the focus. With the focus on the
        // sheet itself, each control in it shows as focused.
        .background {
            Color.clear.focusable().focusEffectDisabled().focused($hasFocus).accessibilityHidden(true)
        }
        .onKeyPress(.space) {
            togglePreview()
            return .handled
        }
        .onAppear { hasFocus = true }
        .onChange(of: change) { restartPreview() }
        .onChange(of: listen) { studio.setEffectPreviewListen(listen) }
        .onChange(of: studio.effectPreviewState) { old, new in
            if old == .updating, new == .playing { model.chrome?.announce(L10n.sheetDenoisePlaying.text, .medium) }
        }
        .onDisappear { studio.stopEffectPreview() }
    }

    private var previewRow: some View {
        HStack {
            Button {
                togglePreview()
            } label: {
                // The hidden titles keep one width, so the three segments do not move.
                ZStack {
                    ForEach([L10n.sheetDenoisePreview, .sheetDenoiseUpdating, .sheetDenoiseStop], id: \.self) {
                        Text($0.key).hidden()
                    }
                    Text(previewTitle.key)
                }
            }
            .disabled(!canPreview)
            Picker(L10n.sheetDenoiseListen.key, selection: $listen) {
                Text(L10n.sheetDenoiseBefore.key).tag(Listen.before)
                Text(L10n.sheetDenoiseResult.key).tag(Listen.result)
                Text(L10n.sheetDenoiseRemoved.key).tag(Listen.removedSound)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .disabled(!canPreview)
        }
    }

    private var previewTitle: L10n {
        switch studio.effectPreviewState {
        case .stopped: .sheetDenoisePreview
        case .updating: .sheetDenoiseUpdating
        case .playing: .sheetDenoiseStop
        }
    }

    private func togglePreview() {
        if previewing { studio.stopEffectPreview() } else if canPreview { restartPreview(force: true) }
    }

    /// The old loop plays until the new window is ready.
    private func restartPreview(force: Bool = false) {
        guard force || previewing else { return }
        Task { await preview(listen) }
    }
}
