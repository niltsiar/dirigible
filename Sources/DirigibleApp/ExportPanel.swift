import AppKit
import DirigibleAudio
import DirigibleCore
import SwiftUI
import UniformTypeIdentifiers

/// Where the save panel puts the export: the file, the options, and the item that the user
/// confirmed to replace (the panel asked "replace?"). Nil `confirmed`: nothing was at the path.
struct ExportTarget {
    let url: URL
    let options: ExportOptions
    let confirmed: ConfirmedFile?
    /// Set for a split export (decision 0067): `url` and `confirmed` are then not used.
    var split: SplitTarget? = nil
}

/// The options of the save panel pop-ups (decision 0019). Each change goes to `defaults` at
/// once, so a Cancel of the panel keeps it, and the next export shows it. Nil `defaults`: the
/// default of each value and no writes (tests).
@Observable @MainActor final class ExportSettings {
    enum Format: String, CaseIterable {
        case wav, aac, mp3, flac
    }

    @ObservationIgnored private let defaults: UserDefaults?
    /// The source of the panel, for the counts of the Files pop-up. Nil: the pop-up is not shown.
    @ObservationIgnored let plan: ExportSplitPlan?
    /// True when a file of this format gets no title tag.
    @ObservationIgnored private let lacksTitle: (ExportFormat) -> Bool

    /// The Files pop-up. It is not stored: each panel starts at One File (decision 0067).
    var files = ExportFiles.one

    var format: Format { didSet { defaults?.set(format.rawValue, forKey: "export.format") } }
    var bits: BitDepth { didSet { defaults?.set(bits.rawValue, forKey: "export.bits") } }
    var bitRate: BitRate { didSet { defaults?.set(bitRate.rawValue, forKey: "export.bitrate") } }
    var layout: ChannelLayout { didSet { defaults?.set(layout.rawValue, forKey: "export.channels") } }
    var rate: ExportRate { didSet { defaults?.set(Self.name(of: rate), forKey: "export.rate") } }
    /// Nil is Off. It is stored as a token, so Off does not come back as the default.
    var loudness: LoudnessTarget? {
        didSet { defaults?.set(loudness?.rawValue ?? "off", forKey: Self.loudnessKey) }
    }
    /// The loudness strip reads it for its target line (decision 0033).
    nonisolated static let loudnessKey = "export.loudness"

    /// The target of a stored token: nil for `off`; a missing or unknown token gives Podcast.
    nonisolated static func loudness(token: String?) -> LoudnessTarget? {
        token == "off" ? nil : token.flatMap(LoudnessTarget.init) ?? .podcast
    }

    /// The stored options, or the defaults: MP3 (WAV when MP3 has no `sessionRate`), 128 kbit/s,
    /// 24-bit, stereo, the session rate, and the podcast loudness target. An unknown loudness token
    /// gives the podcast target.
    init(
        defaults: UserDefaults?, sessionRate: Int = 48_000, plan: ExportSplitPlan? = nil,
        lacksTitle: @escaping (ExportFormat) -> Bool = { _ in false }
    ) {
        self.defaults = defaults
        self.plan = plan
        self.lacksTitle = lacksTitle
        format =
            defaults?.string(forKey: "export.format").flatMap(Format.init)
            ?? (exportSupports(.mp3(.k128), rate: sessionRate) ? .mp3 : .wav)
        bits = BitDepth(rawValue: defaults?.integer(forKey: "export.bits") ?? 0) ?? .bits24
        bitRate = BitRate(rawValue: defaults?.integer(forKey: "export.bitrate") ?? 0) ?? .k128
        layout = defaults?.string(forKey: "export.channels").flatMap(ChannelLayout.init) ?? .stereo
        let rate = defaults?.string(forKey: "export.rate")
        self.rate = ExportRate.allCases.first { Self.name(of: $0) == rate } ?? .session
        loudness = Self.loudness(token: defaults?.string(forKey: Self.loudnessKey))
    }

    static func name(of rate: ExportRate) -> String {
        switch rate {
        case .session: "session"
        case .hz44100: "44100"
        case .hz48000: "48000"
        }
    }

    var options: ExportOptions {
        let file: ExportFormat =
            switch format {
            case .wav: .wav(bits)
            case .aac: .aac(bitRate)
            case .mp3: .mp3(bitRate)
            case .flac: .flac(bits)
            }
        return ExportOptions(
            format: file, layout: layout, rate: rate, loudness: loudness, introTitle: L10n.exportChapterIntro.text)
    }

    var fileExtension: String { options.format.pathExtension }

    /// The type of the panel: its extension follows a format change (probe P11).
    var contentType: UTType { UTType(filenameExtension: fileExtension) ?? .audio }

    /// The note under a split line: each file gets its own gain, so it shows with a target only.
    var showsLoudnessNote: Bool { files != .one && loudness != nil }

    /// The line about the missing episode title: only One File has it.
    var showsTitleNote: Bool { files == .one && lacksTitle(options.format) }
}

/// The line of the export panel about the tracks of the source that are not heard (decision
/// 0039): the count, or the silent-file text when no track is heard.
struct ExportNote: Equatable {
    let key: L10n
    /// The unheard tracks of the source.
    let count: Int

    var text: String { key.format(count) }
}

/// Nil when every track of the source is heard. It counts with `Session.unheardCount(in:)`, from
/// the filter of the mix.
func exportNote(_ session: Session, _ source: ExportSource) -> ExportNote? {
    let unheard = session.unheardCount(in: source.tracks)
    guard unheard > 0 else { return nil }
    if session.heardTracks(in: source.tracks).isEmpty {
        return ExportNote(key: .panelExportNoteSilent, count: unheard)
    }
    return ExportNote(key: unheard == 1 ? .panelExportNoteOne : .panelExportNoteMany, count: unheard)
}

/// The save panel of Export with its accessory pop-ups, as a sheet of `window`.
enum ExportPanel {
    /// Calls `done` with the target at OK, or with nil at Cancel. `note` is one line under the
    /// pop-ups. Save as Preset... stores the options through `savePreset`.
    @MainActor static func begin(
        for window: NSWindow, name: String, sessionRate: Int, settings: ExportSettings, note: String?,
        savePreset: @escaping @MainActor (ExportOptions, String) -> String?,
        done: @escaping @MainActor (ExportTarget?) -> Void
    ) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [settings.contentType]
        let nameLabel: String = panel.nameFieldLabel ?? ""
        let button: String = panel.prompt ?? ""
        panel.accessoryView = NSHostingView(
            rootView: ExportAccessory(
                settings: settings, sessionRate: sessionRate, note: note, savePreset: savePreset,
                name: { [weak panel] in panel?.nameFieldStringValue ?? name },
                changed: { [weak panel] in
                    if let panel { Self.follow(settings, panel, nameLabel: nameLabel, button: button) }
                }))
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return done(nil) }
                let split = splitTarget(settings, url)
                done(
                    ExportTarget(
                        url: url, options: settings.options, confirmed: split == nil ? ConfirmedFile(at: url) : nil,
                        split: split))
            }
        }
    }
}

/// The answer of the save panel of Export Chapters: the JSON file, and the item at its path that
/// the panel confirmed to replace. Nil `confirmed`: nothing was at the path, so the export does not
/// replace a chapter image beside it (code gate item E3).
struct ChaptersTarget {
    let url: URL
    let confirmed: ConfirmedFile?
}

/// The answer of the save panel of Export Transcript: the file, its form, and the transcript number.
struct TranscriptTarget {
    let url: URL
    let form: TranscriptForm
    let transcript: Int
}

extension ExportPanel {
    /// The save panel of Export Chapters: a JSON file, with `message` when the times start at the
    /// in point. The panel asks before it replaces a file.
    @MainActor static func beginChapters(
        for window: NSWindow, name: String, message: String?, done: @escaping @MainActor (ChaptersTarget?) -> Void
    ) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [.json]
        if let message { panel.message = message }
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return done(nil) }
                done(ChaptersTarget(url: url, confirmed: ConfirmedFile(at: url)))
            }
        }
    }

    /// The save panel of Export Transcript: a form pop-up (SRT, WebVTT, or Text), whose extension the
    /// name follows, a check box for one subtitle for each word, and a transcript pop-up when
    /// `transcripts` has two or more (it has one or more). Each panel starts with SRT, the box off,
    /// and the first transcript. The panel asks before it replaces a file.
    @MainActor static func beginTranscript(
        for window: NSWindow, name: String, transcripts: [(id: TranscriptID, name: String)],
        done: @escaping @MainActor (TranscriptTarget?) -> Void
    ) {
        let choice = TranscriptChoice(transcript: transcripts[0].id.number)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [choice.contentType]
        panel.accessoryView = NSHostingView(
            rootView: TranscriptAccessory(choice: choice, transcripts: transcripts) { [weak panel] type in
                panel?.allowedContentTypes = [type]
            })
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return done(nil) }
                done(TranscriptTarget(url: url, form: choice.form, transcript: choice.transcript))
            }
        }
    }
}

/// The file and the track that the open panel of Import Transcript answered.
struct TranscriptImportTarget {
    let url: URL
    let track: TrackID
}

extension ExportPanel {
    /// The open panel of Import Transcript: a Whisper JSON, WebVTT, or SRT file, and a Track
    /// pop-up that starts at `selected`.
    @MainActor static func beginTranscriptImport(
        for window: NSWindow, tracks: [(id: TrackID, name: String)], selected: TrackID,
        done: @escaping @MainActor (TranscriptImportTarget?) -> Void
    ) {
        let choice = TranscriptImportChoice(track: selected)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json] + ["vtt", "srt"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.accessoryView = NSHostingView(rootView: TranscriptImportAccessory(choice: choice, tracks: tracks))
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return done(nil) }
                done(TranscriptImportTarget(url: url, track: choice.track))
            }
        }
    }
}

@Observable @MainActor private final class TranscriptImportChoice {
    var track: TrackID

    init(track: TrackID) { self.track = track }
}

private struct TranscriptImportAccessory: View {
    @Bindable var choice: TranscriptImportChoice
    let tracks: [(id: TrackID, name: String)]

    var body: some View {
        Form {
            Picker(L10n.panelTranscriptTrack.key, selection: $choice.track) {
                ForEach(tracks, id: \.id) { track in Text(verbatim: track.name).tag(track.id) }
            }
        }
        .padding()
        .frame(width: 420)
    }
}

/// The values of the controls of the save panel of Export Transcript.
@Observable @MainActor private final class TranscriptChoice {
    /// Nil is Text.
    var format: SubtitleFormat? = .srt
    var eachWord = false
    var transcript: Int

    init(transcript: Int) { self.transcript = transcript }

    /// The type of the panel: its extension follows a form change, as in Export (probe P11).
    var contentType: UTType { UTType(filenameExtension: form.pathExtension) ?? .data }

    var form: TranscriptForm { format.map { TranscriptForm.subtitles($0, eachWord: eachWord) } ?? .text }
}

private struct TranscriptAccessory: View {
    @Bindable var choice: TranscriptChoice
    let transcripts: [(id: TranscriptID, name: String)]
    let typeChanged: (UTType) -> Void

    var body: some View {
        Form {
            Picker(L10n.panelExportFormat.key, selection: $choice.format) {
                Text(L10n.panelTranscriptFormatSRT.key).tag(SubtitleFormat?.some(.srt))
                Text(L10n.panelTranscriptFormatVTT.key).tag(SubtitleFormat?.some(.vtt))
                Text(L10n.panelTranscriptFormatText.key).tag(SubtitleFormat?.none)
            }
            Toggle(L10n.panelTranscriptEachWord.key, isOn: $choice.eachWord).disabled(choice.format == nil)
            if transcripts.count > 1 {
                Picker(L10n.panelTranscriptChoice.key, selection: $choice.transcript) {
                    ForEach(transcripts, id: \.id) { transcript in
                        Text(verbatim: "\(transcript.id.number). \(transcript.name)").tag(transcript.id.number)
                    }
                }
            }
        }
        .padding()
        .frame(width: 420)
        .onChange(of: choice.format) { typeChanged(choice.contentType) }
    }
}

struct ExportAccessory: View {
    @Bindable var settings: ExportSettings
    let sessionRate: Int
    let note: String?
    let savePreset: @MainActor (ExportOptions, String) -> String?
    /// The name field of the panel now.
    let name: () -> String
    /// The files choice or the format changed: the panel follows.
    let changed: () -> Void

    var body: some View {
        Form {
            Picker(L10n.panelExportFormat.key, selection: $settings.format) {
                Text(L10n.panelExportFormatWAV.key).tag(ExportSettings.Format.wav)
                Text(L10n.panelExportFormatAAC.key).tag(ExportSettings.Format.aac)
                Text(L10n.panelExportFormatMP3.key).tag(ExportSettings.Format.mp3)
                Text(L10n.panelExportFormatFLAC.key).tag(ExportSettings.Format.flac)
            }
            if let plan = settings.plan { filesPicker(plan) }
            let lossy = settings.format == .aac || settings.format == .mp3
            if lossy {
                Picker(L10n.panelExportBitrate.key, selection: $settings.bitRate) {
                    ForEach(BitRate.allCases, id: \.self) { rate in
                        Text(verbatim: L10n.panelExportBitrateValue.format(rate.rawValue)).tag(rate)
                    }
                }
            }
            ExportFormatPickers(
                bits: $settings.bits, layout: $settings.layout, rate: $settings.rate, sessionRate: sessionRate,
                showsBits: !lossy)
            LoudnessPicker(settings: settings)
            if let note {
                Text(verbatim: note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if settings.showsTitleNote {
                Text(L10n.panelExportNoteTitle.key).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let plan = settings.plan, let kind = settings.files.kind {
                // The panel reports no edit of its name field, so the line reads it again.
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    let prefix = SplitTarget.prefix(of: name())
                    let line = plan.line(
                        kind, options: settings.options, prefix: prefix, pathExtension: settings.fileExtension)
                    Text(verbatim: line?.text ?? "").foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if settings.showsLoudnessNote {
                    Text(L10n.panelExportLoudnessNote.key).foregroundStyle(.secondary)
                }
            }
            SaveAsPresetRow(settings: settings, save: savePreset)
        }
        .padding()
        // The panel can set a wider window. A width that sets it back loops with the panel and freezes the app.
        .frame(minWidth: 420, idealWidth: 420, maxWidth: .infinity)
        .onChange(of: settings.format) { changed() }
        .onChange(of: settings.files) { changed() }
    }

    private func filesPicker(_ plan: ExportSplitPlan) -> some View {
        Picker(L10n.panelExportFiles.key, selection: $settings.files) {
            Text(verbatim: plan.title(.one)).tag(ExportFiles.one)
            ForEach([ExportFiles.chapters, .markers], id: \.self) { files in
                let help = files.kind.flatMap { plan.help($0) }
                Text(verbatim: plan.title(files)).tag(files).disabled(help != nil).help(help.map(\.text) ?? "")
            }
        }
    }
}
