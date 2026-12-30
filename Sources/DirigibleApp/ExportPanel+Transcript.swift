import AppKit
import DirigibleCore
import SwiftUI
import UniformTypeIdentifiers

/// The answer of the save panel of Export Transcript: the file, its form, the transcript number (nil is all
/// transcripts), and true for a file with the speaker names.
struct TranscriptTarget {
    let url: URL
    let form: TranscriptForm
    let transcript: Int?
    let speakers: Bool
}

/// The line about the tracks with words that are not heard: a file of all transcripts leaves them out. Nil when each
/// one is heard.
func transcriptNote(_ tracks: TranscriptTracks) -> ExportNote? {
    guard tracks.unheard > 0 else { return nil }
    if tracks.heard == 0 { return ExportNote(key: .errorTranscriptUnheard, count: tracks.unheard) }
    return ExportNote(key: tracks.unheard == 1 ? .panelExportNoteOne : .panelExportNoteMany, count: tracks.unheard)
}

extension ExportPanel {
    /// The arguments of `beginTranscript`.
    typealias ChooseTranscript = (
        NSWindow, String, [(id: TranscriptID, name: String)], TranscriptTracks?,
        @escaping @MainActor (TranscriptTarget?) -> Void
    ) -> Void

    /// The save panel of Export Transcript: a form pop-up (SRT, WebVTT, Podcasting 2.0 JSON, or Text),
    /// whose extension the name follows, and a check box for one subtitle for each word. `transcripts` has
    /// one or more, and `tracks` is nil for one. With two or more, a transcript pop-up and the box of the
    /// speaker names show. Each panel starts with SRT, one subtitle for each word off, and all transcripts
    /// with the names. The panel asks before it replaces a file.
    @MainActor static func beginTranscript(
        for window: NSWindow, name: String, transcripts: [(id: TranscriptID, name: String)], tracks: TranscriptTracks?,
        done: @escaping @MainActor (TranscriptTarget?) -> Void
    ) {
        let choice = TranscriptChoice(transcript: tracks == nil ? transcripts[0].id.number : nil)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [choice.contentType]
        panel.accessoryView = NSHostingView(
            rootView: TranscriptAccessory(choice: choice, transcripts: transcripts, tracks: tracks) {
                [weak panel] type in
                panel?.allowedContentTypes = [type]
            })
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return done(nil) }
                done(
                    TranscriptTarget(
                        url: url, form: choice.form, transcript: choice.transcript, speakers: choice.speakers))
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
    /// The open panel of Import Transcript: a JSON, WebVTT, or SRT file, and a Track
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
@Observable @MainActor final class TranscriptChoice {
    /// Nil is Text.
    var format: SubtitleFormat? = .srt
    var eachWord = false
    /// Nil is All Transcripts.
    var transcript: Int?
    /// The box as the user left it.
    private var keptSpeakers = true

    init(transcript: Int?) { self.transcript = transcript }

    /// The Speaker names box. It is off with one transcript, and All Transcripts gives the kept value back.
    var speakers: Bool {
        get { transcript == nil && keptSpeakers }
        set { keptSpeakers = newValue }
    }

    /// The type of the panel: its extension follows a form change, as in Export (probe P11).
    var contentType: UTType { UTType(filenameExtension: form.pathExtension) ?? .data }

    var form: TranscriptForm { format.map { TranscriptForm.subtitles($0, eachWord: eachWord) } ?? .text }
}

private struct TranscriptAccessory: View {
    @Bindable var choice: TranscriptChoice
    let transcripts: [(id: TranscriptID, name: String)]
    /// Nil with one transcript.
    let tracks: TranscriptTracks?
    let typeChanged: (UTType) -> Void

    var body: some View {
        Form {
            Picker(L10n.panelExportFormat.key, selection: $choice.format) {
                Text(L10n.panelTranscriptFormatSRT.key).tag(SubtitleFormat?.some(.srt))
                Text(L10n.panelTranscriptFormatVTT.key).tag(SubtitleFormat?.some(.vtt))
                Text(L10n.panelTranscriptFormatJSON.key).tag(SubtitleFormat?.some(.json))
                Text(L10n.panelTranscriptFormatText.key).tag(SubtitleFormat?.none)
            }
            Toggle(L10n.panelTranscriptEachWord.key, isOn: $choice.eachWord).disabled(choice.format == nil)
            if let tracks {
                Picker(L10n.panelTranscriptChoice.key, selection: $choice.transcript) {
                    Text(L10n.panelTranscriptAll.key).tag(Int?.none)
                    ForEach(transcripts, id: \.id) { transcript in
                        Text(verbatim: "\(transcript.id.number). \(transcript.name)")
                            .tag(Int?.some(transcript.id.number))
                    }
                }
                Toggle(L10n.panelTranscriptSpeakers.key, isOn: $choice.speakers).disabled(choice.transcript != nil)
                let names = tracks.speakers.joined(separator: ", ")
                if choice.speakers, !names.isEmpty {
                    Text(verbatim: names).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail).help(names)
                }
                if choice.transcript == nil, let note = transcriptNote(tracks) {
                    // With no full width, a note of two lines moves the rows above it to the left.
                    Text(verbatim: note.text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                }
            }
        }
        .padding()
        .frame(width: 420)
        .onChange(of: choice.format) { typeChanged(choice.contentType) }
    }
}
