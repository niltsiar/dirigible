import AppKit
import DirigibleAudio
import DirigibleCore
import SwiftUI

/// One banner row (decision 0023): a symbol by kind, the text, an opaque 12 % tint of the kind
/// color over the window background, and a 1 pt separator. No shadow, no material, no animation.
/// VoiceOver reads the row as one element with the kind word first; its buttons stay separate.
struct BannerRow<Actions: View>: View {
    let kind: WindowBanner.Kind
    let text: String
    /// A second line in the secondary style.
    var detail: String? = nil
    /// The buttons at the trailing edge, on the tint. They are not in the one element of the text,
    /// so VoiceOver reaches each button (ui-polish-chrome U9).
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: kind.symbol).foregroundStyle(kind.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: text)
                    if let detail { Text(verbatim: detail).foregroundStyle(.secondary) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: kind.label(detail.map { text + " " + $0 } ?? text)))
            actions
        }
        .padding(8)
        .background(kind.color.opacity(0.12))
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1) }
    }
}

extension BannerRow where Actions == EmptyView {
    init(kind: WindowBanner.Kind, text: String, detail: String? = nil) {
        self.init(kind: kind, text: text, detail: detail) { EmptyView() }
    }
}

extension WindowBanner.Kind {
    var color: Color {
        switch self {
        case .warning: .orange
        case .error, .recording: .red
        case .info: .secondary
        }
    }
}

/// The banner rows that the chrome loop writes on a change: no body here reads `Studio.play`.
struct WindowBanners: View {
    let model: SessionWindow

    var body: some View {
        let _ = model.countBody()
        ForEach(model.shown.banners, id: \.key) { banner in
            if case .takeSyncBroken(_, let from, _, _, let revision) = banner {
                // Only this row reads the studio state, so a play runs no body of a session without it.
                BannerRow(kind: banner.kind, text: banner.text) {
                    Button(L10n.bannerSyncUndo.key) {
                        model.undoAgentEdit(revision: revision)
                    }
                    .disabled(!model.canUndoAgentEdit(revision: revision))
                    Button(L10n.bannerTakeSyncShow.key) { model.transport(.seek(.frame(from))) }
                }
            } else if case .syncMoved(_, let revision?, _) = banner {
                BannerRow(kind: banner.kind, text: banner.text) {
                    Button(L10n.bannerSyncUndo.key) { model.undoAgentEdit(revision: revision) }
                        .disabled(!model.canUndoAgentEdit(revision: revision))
                }
            } else if case .syncNoMatch(let clip, let track, _, _, let drift, _) = banner {
                BannerRow(kind: banner.kind, text: banner.text) {
                    Button(L10n.bannerSyncChoose.key) {
                        model.openSyncSheet(for: clip, after: track, correctsDrift: drift)
                    }
                    .disabled(!model.canChooseAnotherSyncTrack(for: clip))
                }
            } else if case .exportReport(_, _, let url) = banner {
                BannerRow(kind: banner.kind, text: banner.text) {
                    Button(L10n.bannerExportSetShow.key) { model.showInFinder([url]) }
                }
            } else if case .exportSetDone(let files, _) = banner {
                BannerRow(kind: banner.kind, text: banner.text) {
                    Button(L10n.bannerExportSetShow.key) { model.showInFinder(files) }
                }
            } else if case .stemsDone(let folder, _) = banner {
                BannerRow(kind: banner.kind, text: banner.text) {
                    Button(L10n.bannerExportSetShow.key) { model.showInFinder([folder]) }
                }
            } else if case .archived = banner {
                BannerRow(kind: banner.kind, text: banner.text) {
                    Button(L10n.bannerArchiveUnarchive.key) { model.unarchive() }.disabled(!model.canEdit)
                }
            } else if case .transcriptionResult = banner {
                transcriptRow(banner)
            } else if case .transcriptImported = banner {
                transcriptRow(banner)
            } else if case .transcriptionStopped = banner {
                BannerRow(kind: banner.kind, text: banner.text) {
                    Button(L10n.transcribeAgain.key) { model.transcribeAgain() }.disabled(!model.canTranscribe)
                }
            } else {
                BannerRow(kind: banner.kind, text: banner.text, detail: banner.detail)
            }
        }
    }

    /// A report about the words of a transcript, with Show Transcript while the tab does not show.
    private func transcriptRow(_ banner: WindowBanner) -> some View {
        BannerRow(kind: banner.kind, text: banner.text, detail: banner.detail) {
            if !model.showsTranscript {
                Button(L10n.menuViewTranscriptShow.key) { model.showTranscript() }
            }
        }
    }
}

/// The running transcription job of the window or of an agent (decision 0065, UI council C-4): the stage,
/// the percent, a bar, and Cancel. The window stays editable.
struct TranscribeBanner: View {
    let model: SessionWindow

    var body: some View {
        if let row = model.transcribeRow() {
            BannerRow(kind: .info, text: row.text, detail: row.hint) {
                ProgressView(value: row.fraction).frame(width: 160).accessibilityLabel(Text(verbatim: row.text))
                Button(L10n.importCancel.key) { model.cancelTranscribe() }.keyboardShortcut(".", modifiers: .command)
            }
        }
    }
}

extension SessionWindow {
    /// Undo `<agent>` Edit of a take sync row: on only while the studio is idle at `revision`, the
    /// revision of the agent edit, so it undoes that edit or nothing.
    func canUndoAgentEdit(revision: Int) -> Bool { idleStudio?.sessionRevision == revision }

    func undoAgentEdit(revision: Int) {
        if canUndoAgentEdit(revision: revision) { undo() }
    }
}

/// The take state: recording, finishing, pending, or the result of the last take.
struct TakeBanner: View {
    let model: SessionWindow
    let studio: Studio

    var body: some View {
        switch studio.transport {
        case .recording(let take):
            // The model reads stay here: a read in the 1 s content would register again each tick.
            let agent = model.agentRecord.take.flatMap { $0.take == take ? $0 : nil }
            let hasGrant = model.agentRecord.grant != nil
            let since = studio.recordingSince
            let replaces = model.takeReplacesText
            if agent == nil, let clock = model.rangeTakeClock {
                RangeTakeRow(model: model, clock: clock, take: take, detail: replaces)
            } else {
                TimelineView(.periodic(from: .now, by: model.bannerTick)) { _ in
                    let _ = model.countBannerRun()
                    if let agent {
                        // An agent take (decision 0050): Stop, and Always Ask Again while a grant lives.
                        BannerRow(kind: .recording, text: model.agentTakeText(agent), detail: replaces) {
                            Button(L10n.transportStop.key) { Task { await model.stop() } }
                            if hasGrant {
                                Button(L10n.takeAgentAlwaysAsk.key) { model.endGrant() }
                            }
                        }
                    } else {
                        BannerRow(
                            kind: .recording, text: L10n.takeRecording.format(take) + "  " + Self.elapsed(since: since),
                            detail: replaces)
                    }
                }
            }
            if let line = studio.secondCopyState?.bannerLine() { BannerRow(kind: .warning, text: line) }
        case .finalizing(let take):
            BannerRow(kind: .info, text: L10n.takeFinishing.format(take))
        case .placing(let segment):
            BannerRow(kind: .info, text: L10n.takePlacing.format(segment.stem))
        case .leveling:
            BannerRow(kind: .info, text: L10n.takeLeveling.text) {
                // Also an agent level (decision 0049). Command-period is the Mac key of Cancel.
                Button(L10n.importCancel.key) { model.cancelReadJob() }.keyboardShortcut(".", modifiers: .command)
            }
        case .riding:
            BannerRow(kind: .info, text: L10n.takeRiding.text) {
                Button(L10n.importCancel.key) { model.cancelReadJob() }.keyboardShortcut(".", modifiers: .command)
            }
        case .matching:
            let text = L10n.takeMatching.text
            BannerRow(kind: .info, text: text) {
                // An agent match has no bar here: its progress goes to the agent (decision 0049).
                if let progress = model.matchProgress {
                    ProgressView(value: progress).frame(width: 160).accessibilityLabel(Text(verbatim: text))
                }
                Button(L10n.importCancel.key) { model.cancelReadJob() }.keyboardShortcut(".", modifiers: .command)
            }
        case .ducking:
            let text = L10n.takeDucking.text
            BannerRow(kind: .info, text: text) {
                // An agent duck has no bar here: its progress goes to the agent (decision 0049).
                if let progress = model.duckProgress {
                    ProgressView(value: progress).frame(width: 160).accessibilityLabel(Text(verbatim: text))
                }
                Button(L10n.importCancel.key) { model.cancelReadJob() }.keyboardShortcut(".", modifiers: .command)
            }
        case .findingSilences:
            BannerRow(kind: .info, text: L10n.takeFindingSilences.text) {
                Button(L10n.importCancel.key) { model.cancelReadJob() }.keyboardShortcut(".", modifiers: .command)
            }
        case .syncing:
            let text = L10n.takeSyncing.text
            BannerRow(kind: .info, text: text) {
                // An agent sync has no bar here: its progress goes to the agent (decision 0049).
                if let progress = model.syncProgress {
                    ProgressView(value: progress).frame(width: 160).accessibilityLabel(Text(verbatim: text))
                }
                Button(L10n.importCancel.key) { model.cancelReadJob() }.keyboardShortcut(".", modifiers: .command)
            }
        case .archiving:
            EmptyView()
        case .importing where model.importJob?.visible == false:
            EmptyView()  // A paste and a split show their banner after 0.5 s.
        case .importing(let run):
            let text = run.bannerText
            BannerRow(kind: .info, text: text) {
                // VoiceOver reads the bar with the banner text (ui-panel.md item 7).
                ProgressView(value: model.importBarProgress).frame(width: 160)
                    .accessibilityLabel(Text(verbatim: text))
                // Command-period is the Mac key of Cancel; a focused field does not take it.
                Button(L10n.importCancel.key) { model.cancelImport() }.keyboardShortcut(".", modifiers: .command)
            }
        case .idle:
            if let pending = studio.pendingTake {
                BannerRow(kind: .warning, text: pendingText(pending.take)) {
                    if model.canFinishLeavingUnreadable {
                        Button(L10n.menuRecordLeaveUnreadable.key) { Task { await model.finishLeavingUnreadable() } }
                    }
                    Button(L10n.menuRecordRetry.key) { Task { await model.retry() } }
                }
                .task(id: pending.take) { await model.refreshPendingSpace() }
            } else {
                let lines = takeRows(studio.lastTake, studio.rangeReports, in: studio.session)
                if let row = Self.resultRow(lines, recovered: studio.recoveredTake?.take) {
                    BannerRow(kind: row.kind, text: row.text)
                }
                if !studio.unplacedSegments.isEmpty { unplacedRows }
            }
        }
    }

    /// One row for each unplaced segment (decision 0021), at most 4 in view; the list scrolls.
    private var unplacedRows: some View {
        let rowHeight = 28.0
        return VStack(alignment: .leading, spacing: 4) {
            Text(L10n.takeUnplaced.key)
            if model.placeWaitsForRedo { Text(L10n.takeUnplacedRedo.key).foregroundStyle(.secondary) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(studio.unplacedSegments, id: \.self) { segment in
                        HStack {
                            Text(verbatim: segment.stem)
                            Spacer()
                            Menu(L10n.menuUnplacedPlace.key) {
                                Button(L10n.menuUnplacedPlacePlayhead.key) {
                                    Task { await model.place(segment, atPlayhead: true) }
                                }
                                .disabled(!model.canPlaceAtPlayhead)
                            } primaryAction: {
                                Task { await model.place(segment, atPlayhead: false) }
                            }
                            .fixedSize()
                            .disabled(!model.canPlace)
                        }
                        .frame(height: rowHeight)
                    }
                }
            }
            .frame(height: rowHeight * Double(min(studio.unplacedSegments.count, 4)))
        }
        .padding(8)
        .background(Color.secondary.opacity(0.15))
    }

    static func elapsed(since: ContinuousClock.Instant?, now: ContinuousClock.Instant = .now) -> String {
        guard let since else { return "" }
        let seconds = Int((now - since) / .seconds(1))
        return Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
    }

    private func pendingText(_ take: Int) -> String {
        var lines = [L10n.takePending.format(take)]
        if let error = studio.takeError { lines.append(L10n.message(for: error, session: studio.session)) }
        if model.canFinishLeavingUnreadable { lines.append(L10n.takePendingLeaveHint.text) }
        if let space = model.pendingSpace { lines.append(L10n.takePendingSpace.format(L10n.bytes(space.needed))) }
        return lines.joined(separator: "\n")
    }

    /// The row of the lines of the last take and of a recovered take. A line of the last take makes it
    /// a warning.
    static func resultRow(_ lines: [String], recovered: Int?) -> (kind: WindowBanner.Kind, text: String)? {
        let all = lines + (recovered.map { [L10n.takeRecovered.format($0)] } ?? [])
        return all.isEmpty ? nil : (lines.isEmpty ? .info : .warning, all.joined(separator: "\n"))
    }
}

extension TakeResult {
    /// The rows of the take banner, the lost audio of a whole track first: a row for each device track
    /// with no signal and each app track with no sound, then a disk-low stop, a row for each gap, each
    /// track that dropped frames, each track of a pre-roll take that started late, and an incomplete
    /// second copy: the fact and the step of its cause, joined by a space. VoiceOver hears each row
    /// once. A clean end has no row: the clips show on the timeline, and VoiceOver hears the end. `name`
    /// gives a track name and `text` the value of a key.
    func bannerLines(name: (TrackID) -> String, text: (L10n) -> String = { $0.text }) -> [String] {
        func row(_ key: L10n, _ arguments: any CVarArg...) -> String {
            String(format: text(key), locale: .current, arguments: arguments)
        }
        var lines = noSignal.sorted().map { row(.takeNoSignal, name($0)) }
        for (track, app) in silent.sorted(by: { $0.key < $1.key }) { lines.append(row(.takeSilent, name(track), app)) }
        if end == .diskLow { lines.append(row(.takeEndedDiskLow, take)) }
        for (track, gap) in gaps.sorted(by: { $0.key < $1.key }) {
            lines.append(row(gap == .deviceLost ? .takeGapDeviceLost : .takeGapWriteFailed, name(track)))
        }
        for (track, frames) in droppedFrames.sorted(by: { $0.key < $1.key }) {
            lines.append(row(.takeDropped, name(track), frames))
        }
        for track in lateStarts.sorted() { lines.append(row(.takeLateStart, name(track))) }
        if case .incomplete(_, let cause)? = secondCopy {
            lines.append(row(.secondCopyIncomplete, take) + " " + text(cause.stepKey))
        }
        return lines
    }
}

extension SecondCopyCause {
    /// The next step for this cause. A slow or an unfinished copy has the same step.
    var stepKey: L10n {
        switch self {
        case .notAvailable: .secondCopyStepConnect
        case .full: .secondCopyStepFree
        case .writeFailed: .secondCopyStepCheck
        case .tooSlow, .unfinished: .secondCopyStepFaster
        }
    }
}

extension SecondCopyState {
    /// The line of the take banner while the second copy is stopped: the fact and the step of its
    /// cause, joined by a space. A recording copy has no line.
    func bannerLine(text: (L10n) -> String = { $0.text }) -> String? {
        guard case .stopped(let cause) = self else { return nil }
        return text(.secondCopyStopped) + " " + text(cause.stepKey)
    }
}

extension ImportRun {
    /// The text of the banner of an import or of a paste from another package (decision 0042).
    var bannerText: String {
        switch kind {
        case .file, .session: L10n.importBanner.format(name)
        case .paste: L10n.pasteBanner.format(name)
        case .split: L10n.splitBanner.text
        case .clipRender: L10n.denoiseBanner.text
        case .drift: L10n.driftBanner.format(name)
        case .favorite: L10n.favoritesBanner.text
        }
    }
}
