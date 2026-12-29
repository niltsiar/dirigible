import DirigibleAudio
import DirigibleCore
import SwiftUI

/// What a transcription job needs. The window keeps it for Transcribe Again.
struct TranscribeRequest: Hashable {
    /// A track of the job, with its name at the start.
    struct Item: Hashable {
        let id: TrackID
        let name: String
    }

    /// In the order of the job.
    var tracks: [Item]
    /// The tracks whose words the user agreed to replace in the sheet, also for Transcribe Again. The job passes
    /// over each other track that has words of a transcript that is not of `written`.
    let replace: Set<TrackID>
    let language: WhisperLanguage
    /// The language choice of the sheet, which the kept file and the model memory follow. It is
    /// `language` unless an English-only file locked the language.
    let choice: WhisperLanguage
    var model: WhisperModelChoice
    /// The transcripts of the jobs before a stop or a fault, so their words do not stop a track that is left.
    var written = JobTranscripts()
    /// The names of the tracks that finished with no words in those jobs, for the banner at the end.
    var noWords: [String] = []
}

/// The values of the Tools > Transcribe... sheet (decision 0065, UI council C-2 to C-6).
struct TranscribeDraft: Equatable {
    static let languageKey = "transcribe.language"
    /// The models that the sheet offers: each catalog model with a title, in catalog order.
    static var models: [WhisperModel] { WhisperModel.allCases.filter { title(key: $0) != nil } }

    struct Choice: Equatable {
        let id: TrackID
        let name: String
        /// The words of all transcripts on the track.
        let words: Int
        /// Why All Tracks leaves out the track while Replace existing words is off; nil when it runs.
        var skip: TranscribeSkip?
    }

    /// The Track pop-up.
    enum Target: Hashable {
        case all
        case one(TrackID)
    }

    private(set) var tracks: [Choice]
    /// The offered models whose file is in the model folder.
    let onDisk: Set<WhisperModel>
    var target: Target
    /// Replace existing words, for All Tracks alone: a track that the user picks always gets new words.
    var replace = false
    var language: WhisperLanguage
    var model: ModelEntry
    /// The model file of the user that the app keeps, and whether it was missing at the sheet open.
    var kept: KeptModelFile?
    var keptMissing = false
    /// The line of a sheet check, in the place of the notes.
    var check: ModelCheckLine?
    /// The language before an English-only file took the pop-up (C26); nil while the pop-up is on.
    var languageBeforeFile: WhisperLanguage?
    /// The entry before Choose Model File..., while the open panel and the check run.
    var beforeChoice: ModelEntry?

    /// Nil with no track. With no `selected` in `tracks`, the sheet starts on All Tracks, or on the one
    /// track of the session. The model is `remembered`, the model of the last job for `language` (U21), else
    /// `WhisperModel.standard(for:)`.
    init?(
        tracks: [Choice], selected: TrackID?, onDisk: Set<WhisperModel>, language: WhisperLanguage,
        kept: KeptModelFile? = nil, remembered: ModelEntry? = nil
    ) {
        guard let first = tracks.first else { return nil }
        self.tracks = tracks
        self.onDisk = onDisk
        self.language = language
        self.kept = kept
        model = .catalog(.standard(for: language))
        if let selected, tracks.contains(where: { $0.id == selected }) {
            target = .one(selected)
        } else {
            target = tracks.count > 1 ? .all : .one(first.id)
        }
        select(Self.firstModel(for: language, kept: kept, remembered: remembered))
    }

    /// The tracks of `session` in its order, with the skips of `TranscribePlan`.
    static func choices(in session: Session) -> [Choice] {
        let skipped = TranscribePlan(session, replace: false).skipped
        let skips = Dictionary(uniqueKeysWithValues: skipped.map { ($0.track, $0.reason) })
        return session.tracks.map {
            Choice(id: $0.id, name: $0.name, words: session.words(on: [$0.id]).count, skip: skips[$0.id])
        }
    }

    /// The model that a sheet with `language` starts on (C19): `remembered`, else the standard model of
    /// the language. A remembered file needs a kept file.
    static func firstModel(for language: WhisperLanguage, kept: KeptModelFile?, remembered: ModelEntry?) -> ModelEntry {
        if let remembered, remembered != .file || kept != nil { return remembered }
        return .catalog(.standard(for: language))
    }

    /// The tracks of the job, in session order.
    var running: [Choice] {
        switch target {
        case .all: tracks.filter { $0.skip == nil || (replace && $0.skip == .hasWords) }
        case .one(let id): tracks.filter { $0.id == id }
        }
    }
    /// The words of the picked track; 0 for All Tracks.
    var words: Int { target == .all ? 0 : running.first?.words ?? 0 }
    /// Replace existing words shows: All Tracks has a track with words that it can run.
    var offersReplace: Bool { target == .all && tracks.contains { $0.skip == .hasWords } }
    /// No track is left, and only because of the words of each one.
    var needsReplace: Bool {
        offersReplace && !replace && tracks.allSatisfy { $0.skip == .hasWords || $0.skip == .noClip }
    }
    var needsDownload: Bool {
        guard case .catalog(let model) = model else { return false }
        return !onDisk.contains(model)
    }
    var isChecking: Bool { if case .running = check { true } else { false } }
    var canStart: Bool { request != nil && !isChecking && !(model == .file && keptMissing) }
    /// Off while an English-only file is selected (C26).
    var languageLocked: Bool { languageBeforeFile != nil }
    /// The language choice of the kept file and the model memory: the language before an
    /// English-only file took the pop-up.
    var choice: WhisperLanguage { languageBeforeFile ?? language }

    /// The words and the skips of `session`: a job that started before the sheet can add words under it.
    mutating func recount(in session: Session) { tracks = Self.choices(in: session) }

    /// Selects `entry`. An English-only file sets the language to English and locks it; another
    /// entry gives back the language before the file.
    mutating func select(_ entry: ModelEntry) {
        if entry == .file, kept?.passed?.facts.isMultilingual == false {
            if languageBeforeFile == nil { languageBeforeFile = language }
            language = .code("en")
        } else if entry != .choose, let before = languageBeforeFile {
            language = before
            languageBeforeFile = nil
        }
        model = entry
    }

    /// The kept file changed at the sheet open: the language rule of `select(_:)` runs again on the
    /// selected entry.
    mutating func keep(_ kept: KeptModelFile) {
        self.kept = kept
        select(model)
    }

    /// A Language pop-up change (C19): the kept file and the model of the new choice take over, as at
    /// a sheet open with that choice.
    mutating func changeLanguage(to language: WhisperLanguage, kept: KeptModelFile?, remembered: ModelEntry?) {
        self.language = language
        self.kept = kept
        keptMissing = false
        beforeChoice = nil
        select(Self.firstModel(for: language, kept: kept, remembered: remembered))
    }

    /// The kept file is missing at the sheet open: a selection of it gives the language rule.
    mutating func keptFileIsMissing() {
        keptMissing = true
        if model == .file { select(.catalog(.standard(for: choice))) }
    }

    /// The entries of the Model pop-up, nil for a divider (U16): the catalog models, the kept
    /// file, and Choose Model File....
    var entries: [ModelEntry?] {
        Self.models.map { .catalog($0) } + (kept == nil ? [] : [nil, .file]) + [nil, .choose]
    }

    /// The note of a track with words: Replace swaps them. It shows whenever a replace applies.
    var replaceNote: String? {
        guard words > 0 else { return nil }
        return words == 1 ? L10n.sheetTranscribeNoteReplaceOne.text : L10n.sheetTranscribeNoteReplaceMany.format(words)
    }

    /// The notes of All Tracks, with the names of the tracks: those with words, then those that are muted or
    /// not soloed. `table` gives the format of a key.
    func trackNotes(locale: Locale = .current, table: (L10n) -> String = { $0.text }) -> [String] {
        guard target == .all, !needsReplace else { return [] }
        func names(_ skip: TranscribeSkip) -> [String] { tracks.filter { $0.skip == skip }.map(\.name) }
        let words = replace ? L10n.sheetTranscribeNoteReplaced : .sheetTranscribeNoteSkipped
        return [
            trackLine(words, names(.hasWords), locale: locale, table: table),
            trackLine(.sheetTranscribeNoteUnheard, names(.unheard), locale: locale, table: table),
        ].compactMap { $0 }
    }

    /// The notes of the model, in the place of the check line: the download, and for a kept file
    /// the facts of its record and the note of a model that is not from the list.
    var modelNotes: [String] {
        var notes: [String] = []
        if needsDownload { notes.append(L10n.sheetTranscribeNoteDownload.text) }
        if model == .file {
            if let facts = kept?.passed?.facts { notes.append(ModelCheckLine.text(of: facts)) }
            notes.append(L10n.sheetTranscribeNoteFile.text)
        }
        return notes
    }

    /// The default button: the download comes first, then Replace for a job that replaces words.
    var buttonTitle: L10n {
        if needsDownload { return .sheetTranscribeDownload }
        return words > 0 || (replace && offersReplace) ? .sheetTranscribeReplace : .sheetTranscribeStart
    }

    /// Nil while All Tracks has no track to run, and while the pop-up has no model to run: Choose Model
    /// File... or a file entry with no kept file.
    var request: TranscribeRequest? {
        let items = running.map { TranscribeRequest.Item(id: $0.id, name: $0.name) }
        guard !items.isEmpty else { return nil }
        let model: WhisperModelChoice
        switch self.model {
        case .catalog(let entry): model = .catalog(entry)
        case .file:
            guard let kept else { return nil }
            model = .file(kept.url, passed: kept.passed)
        case .choose: return nil
        }
        return TranscribeRequest(
            tracks: items, replace: Set(running.filter { target != .all || $0.skip == .hasWords }.map(\.id)),
            language: language, choice: choice, model: model)
    }

    /// The size of the model file in the units of the Finder, from the catalog byte count.
    static func size(of model: WhisperModel, locale: Locale = .current) -> String {
        Int64(model.byteCount).formatted(.byteCount(style: .file).locale(locale))
    }

    /// The title format of a model in the pop-up. A new catalog model needs a case here and a string.
    /// Nil: the model is for the tests only.
    private static func title(key model: WhisperModel) -> L10n? {
        switch model {
        case .base: .sheetTranscribeStandard
        case .smallQ51: .sheetTranscribeAccurate
        case .largeV3TurboQ50: .sheetTranscribeMostAccurate
        case .tinyQ51: nil
        }
    }

    /// "Standard (148 MB)", "More Accurate (190.1 MB, slower)", or "Most Accurate (574 MB, slowest)".
    /// `text` gives the table value of a key.
    static func title(
        of model: WhisperModel, locale: Locale = .current, text: (L10n) -> String = { $0.text }
    ) -> String {
        guard let key = title(key: model) else { return model.rawValue }
        return String(format: text(key), locale: locale, size(of: model, locale: locale))
    }

    /// Keeps the language choice and the model memory of that choice (U21). The choice is the
    /// language before an English-only file.
    func remember(in defaults: UserDefaults?) {
        defaults?.set(TranscribeLanguages.stored(choice), forKey: Self.languageKey)
        TranscribeModelMemory.remember(model, for: choice, in: defaults)
    }
}

/// Tools > Transcribe... (decision 0065): the track, the language, the model, and the notes.
/// Return is the default button, Escape is Cancel. The values are the draft of the window, which
/// the window changes after the open panel and the check of a model file.
struct TranscribeSheet: View {
    let model: SessionWindow
    /// The room of the check line and the model notes, which is fixed so the sheet has one height for
    /// each state of the check line (U17): the facts line and the three-line file note of the German,
    /// Italian, and Dutch tables, 16 + 6 + 48 pt. `TranscribeSheetTests` checks each table against it.
    static let lineRegionHeight: CGFloat = 70
    /// The lines of a note or a refusal in the region; the rest is cut. A refusal shows whole in its help.
    static let noteLineLimit = 3

    private var preferred: [String] { TranscribeLanguages.preferred(Locale.preferredLanguages) }

    var body: some View {
        if let draft = model.transcribe.draft {
            content(draft).onChange(of: model.studio?.sessionRevision) {
                if let session = model.studio?.session { model.transcribe.draft?.recount(in: session) }
            }
        }
    }

    private func content(_ draft: TranscribeDraft) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.sheetTranscribeTitle.key).font(.headline)
            Form {
                Picker(
                    L10n.sheetTranscribeTrack.key,
                    selection: Binding(
                        get: { model.transcribe.draft?.target ?? draft.target },
                        set: { model.transcribe.draft?.target = $0 })
                ) {
                    if draft.tracks.count > 1 {
                        Text(L10n.sheetTranscribeAll.key).tag(TranscribeDraft.Target.all)
                    }
                    ForEach(draft.tracks, id: \.id) {
                        Text(verbatim: $0.name).tag(TranscribeDraft.Target.one($0.id))
                    }
                }
                Picker(
                    L10n.sheetTranscribeLanguage.key,
                    selection: Binding(
                        get: { model.transcribe.draft?.language ?? draft.language }, set: { model.selectLanguage($0) })
                ) {
                    Text(L10n.sheetTranscribeAutomatic.key).tag(WhisperLanguage.automatic)
                    ForEach(preferred, id: \.self) { code in
                        Text(verbatim: TranscribeLanguages.name(code)).tag(WhisperLanguage.code(code))
                    }
                    Divider()
                    ForEach(TranscribeLanguages.byName(WhisperLanguage.codes), id: \.self) { code in
                        Text(verbatim: TranscribeLanguages.name(code)).tag(WhisperLanguage.code(code))
                    }
                }
                .disabled(draft.languageLocked)
                Picker(
                    L10n.sheetTranscribeModel.key,
                    selection: Binding(
                        get: { model.transcribe.draft?.model ?? draft.model }, set: { model.selectModel($0) })
                ) {
                    ForEach(Array(draft.entries.enumerated()), id: \.offset) { _, entry in
                        switch entry {
                        case .catalog(let model)?:
                            Text(verbatim: TranscribeDraft.title(of: model)).tag(ModelEntry.catalog(model))
                        case .file?:
                            Text(verbatim: draft.kept?.title(missing: draft.keptMissing) ?? "").tag(ModelEntry.file)
                                .help(draft.kept?.path ?? "")
                        case .choose?: Text(L10n.sheetTranscribeChoose.key).tag(ModelEntry.choose)
                        case nil: Divider()
                        }
                    }
                }
            }
            .formStyle(.columns)
            if draft.offersReplace {
                Toggle(
                    L10n.sheetTranscribeReplaceExisting.key,
                    isOn: Binding(
                        get: { model.transcribe.draft?.replace ?? draft.replace },
                        set: { model.transcribe.draft?.replace = $0 })
                ).toggleStyle(.checkbox)
            }
            if let replace = draft.replaceNote { note(replace) }
            if draft.needsReplace { note(L10n.sheetTranscribeNoteNone.text) }
            ForEach(draft.trackNotes(), id: \.self) { note($0, limit: 2) }
            VStack(alignment: .leading, spacing: 6) {
                if let check = draft.check {
                    checkLine(check)
                } else {
                    ForEach(draft.modelNotes, id: \.self) { note($0, limit: Self.noteLineLimit) }
                }
            }
            .frame(
                maxWidth: .infinity, minHeight: Self.lineRegionHeight, maxHeight: Self.lineRegionHeight,
                alignment: .topLeading)
            HStack {
                Spacer()
                Button(L10n.alertCancel.key) { model.cancelTranscribeSheet() }.keyboardShortcut(.cancelAction)
                Button(draft.buttonTitle.key) { model.startTranscribe(draft) }.keyboardShortcut(.defaultAction)
                    .disabled(!draft.canStart)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    /// The check line (U17): a running check or a pass with the facts as text, or a refusal with a
    /// warning symbol in the label color. The text is selectable.
    @ViewBuilder private func checkLine(_ line: ModelCheckLine) -> some View {
        switch line {
        case .running, .passed: note(line.text, limit: Self.noteLineLimit)
        case .refused:
            Label {
                Text(verbatim: line.text).textSelection(.enabled).lineLimit(Self.noteLineLimit)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            }
            .help(line.text)
        }
    }

    private func note(_ text: String, limit: Int? = nil) -> some View {
        Text(verbatim: text).foregroundStyle(.secondary).lineLimit(limit).fixedSize(horizontal: false, vertical: true)
    }
}
