import DirigibleAudio
import DirigibleCore
import Foundation

/// Why a transcription on the files changes nothing.
package enum TranscribeFailure: Error {
    case session(SessionError)
    /// No file at the path of the model. `option` is the option that gives another catalog model, or nil
    /// for a model file of the user.
    case noModel(String, option: String?)
    /// The model file does not have the byte count and the SHA-256 of the catalog: its path.
    case checksum(String)
    case engine(TranscribeError)
    case cancelled

    package var message: String {
        switch self {
        case .session(let error): error.message
        case .noModel(let path, let option):
            "no whisper model at \(path)"
                + (option.map { ". Put the file there, or give \($0) with another model." } ?? "")
        case .checksum(let path): "the whisper model at \(path) does not match its checksum"
        case .engine(let error): error.message
        case .cancelled: "the transcription was cancelled."
        }
    }
}

/// The words of `track`: the check of the model, then the engine. `passed` is the record of the track before.
/// The closure sets it when the check passes, so it stays when the engine part then fails.
package typealias TranscribeOne = (
    _ track: Track, _ session: Session, _ package: URL, _ passed: inout PassedModelFile?,
    _ progress: @escaping (Double) -> Void, _ isCancelled: @escaping @Sendable () -> Bool
) throws(TranscribeFailure) -> TranscribedWords

/// What a transcription on the files gives for one track.
package enum TrackResult: Hashable, Sendable {
    /// The lines of `TranscribeWork.lines`. The words are saved.
    case done([String])
    /// The audio of the track could not be read: the text of the cause. The next track runs.
    case failed(String)
    case skipped(TranscribeSkip)
}

/// The work of a `transcribe` call or command after its arguments are checked (decision 0065). It
/// is the one owner of the model check, the steps on the files, and the texts of
/// `dirigible transcribe` and the tool `transcribe`. In the app, `liveJob` runs `Studio.transcribe`,
/// which downloads a missing model; on the files, nothing downloads.
package struct TranscribeWork: Sendable {
    /// Nil for the tracks of `TranscribePlan`.
    let track: TrackID?
    /// With no `track`, also the tracks that have words. One track that the caller names always gets new words.
    let replace: Bool
    let language: WhisperLanguage
    let model: WhisperModelChoice
    /// The transcript name. Nil is the track name.
    let name: String?
    let spelling: OptionSpelling

    /// No `model` and no `modelFile` is `WhisperModel.standard(for:)`. The error text: an unknown language, an
    /// unknown model name, both a model and a model file, both a track and `replace`, or a name with no track,
    /// named as `spelling` spells them.
    package init(
        track: String?, replace: Bool = false, language: String, model: String?, modelFile: String?, name: String?,
        spelling: OptionSpelling = .tool
    ) throws(ToolError) {
        guard let parsed = WhisperLanguage(language) else {
            throw ToolError("unknown language \(language): give auto or a whisper language code, for example es")
        }
        let choice: WhisperModelChoice
        switch (model, modelFile) {
        case (.some, .some): throw ToolError("Give \(spelling("model")) or \(spelling("model_file")), not both.")
        case (nil, let file?): choice = .file(URL(filePath: file), passed: nil)
        case (let given?, nil):
            guard let catalog = WhisperModel(rawValue: given) else { throw ToolError("unknown model \(given)") }
            choice = .catalog(catalog)
        case (nil, nil): choice = .catalog(.standard(for: parsed))
        }
        if track != nil, replace {
            throw ToolError("Give \(spelling("track")) or \(spelling("replace")), not both.")
        }
        if track == nil, name != nil {
            throw ToolError("Give \(spelling("name")) only with \(spelling("track")).")
        }
        (self.track, self.replace) = (track.map { TrackID($0) }, replace)
        (self.language, self.model, self.name, self.spelling) = (parsed, choice, name, spelling)
    }

    /// The lines of a transcription, as `importLines` gives them for an import, then the SHA-256 of
    /// a model file of the user.
    static func lines(
        id: TranscriptID?, kept: Int, skipped: Int, untimed: Int, dropped: [String], modelFile: PassedModelFile?
    ) -> [String] {
        TranscriptWork.importLines((id, kept, skipped, untimed, 0, dropped), kind: .words, speakers: 0)
            + (modelFile.map { ["Model file SHA-256: \($0.sha256)"] } ?? [])
    }

    /// The output of `result` on `track`. With no `track` in the work, each line starts with the track ID.
    package func output(_ track: TrackID, _ result: TrackResult) -> (stdout: [String], stderr: [String]) {
        let output: (stdout: [String], stderr: [String])
        switch result {
        case .done(let lines): output = TranscriptWork.importOutput(lines)
        case .failed(let message): output = ([], ["Error: \(message)"])
        case .skipped(let reason): output = ([], ["Skipped: \(skipText(track, reason))"])
        }
        guard self.track == nil else { return output }
        return (output.stdout.map { "\(track): \($0)" }, output.stderr.map { "\(track): \($0)" })
    }

    /// The text of the tool: the lines of `results`, then `end`, why the job stopped, then the lines of the
    /// skipped tracks.
    func reply(_ results: [(TrackID, TrackResult)], end: String?) -> (text: String, isError: Bool) {
        var (lines, skips): ([String], [String]) = ([], [])
        var isError = end != nil
        for (track, result) in results {
            let (stdout, stderr) = output(track, result)
            if case .skipped = result { skips += stderr } else { lines += stdout + stderr }
            if case .failed = result { isError = true }
        }
        if let end { lines.append(end) }
        lines += skips
        return (lines.isEmpty ? "The session has no track." : lines.joined(separator: "\n"), isError)
    }

    private func skipText(_ track: TrackID, _ reason: TranscribeSkip) -> String {
        switch reason {
        case .gone: "the track is not in the session now."
        case .noClip: "the track has no clip."
        case .unheard: "the track is muted or not soloed."
        case .hasWords:
            "the track has words. To transcribe it again, also for new audio, give \(spelling("replace")) or "
                + "\(spelling("track")) \(track)."
        }
    }

    /// Transcribes the track, or each track of `TranscribePlan` in order, on the files. Each track is one edit
    /// under the package lock with its own save, so a stop or a fault keeps the finished tracks. `each` gets
    /// the result of a track after its save, with no lock held. With no `track`, a track that got its first words
    /// since the plan is skipped, and a track whose audio cannot be read lets the next one run; each other fault
    /// ends the job. No kept word writes nothing. The Mac does not sleep during the job. `progress` gets the
    /// fraction of the whole job, weighted by the audio length of each track. True when the audio of a track
    /// could not be read.
    package func run(
        _ package: URL, log: () -> DiagnosticLog, progress: @escaping (Double) -> Void = { _ in },
        isCancelled: @escaping @Sendable () -> Bool = { false }, one: TranscribeOne? = nil,
        each: (TrackID, TrackResult) -> Void
    ) throws(EditFailure<TranscribeFailure>) -> Bool {
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Dirigible transcribes audio")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let (tracks, replacing): ([(id: TrackID, length: Int)], Set<TrackID>)
        if let track {
            (tracks, replacing) = ([(track, 1)], [track])
        } else {
            let plan: TranscribePlan
            (plan, tracks) = try editPackageCore(
                package, ripple: false, touchesClips: false, writeUnchanged: false, log: log
            ) { session, _ throws(TranscribeFailure) -> (TranscribePlan, [(id: TrackID, length: Int)]) in
                let plan = TranscribePlan(session, replace: replace)
                return (plan, plan.tracks.map { ($0, session.transcribeLength($0)) })
            }
            replacing = plan.replacing
            for skip in plan.skipped { each(skip.track, .skipped(skip.reason)) }
        }
        let total = Double(tracks.reduce(0) { $0 + $1.length })
        var before = 0
        var written = JobTranscripts()
        var passed: PassedModelFile?
        var hasFailed = false
        for (id, length) in tracks {
            guard !isCancelled() else { throw .body(.cancelled) }
            let start = Double(before)
            before += length
            let result: TrackResult
            do throws(EditFailure<TranscribeFailure>) {
                result = try editPackageCore(
                    package, ripple: false, touchesClips: true, writeUnchanged: false, log: log
                ) { session, _ throws(TranscribeFailure) -> TrackResult in
                    let replaces = replacing.contains(id)
                    if track == nil, let skip = session.transcribeSkip(id, replace: replaces, job: written) {
                        return .skipped(skip)
                    }
                    guard let now = session.track(id) else { throw .session(.unknownTrack(id)) }
                    let part = { (fraction: Double) in progress((start + fraction * Double(length)) / total) }
                    // Not `one ?? liveWords`: macOS 14 has no generic operator over a function with a typed throw.
                    let words: TranscribedWords
                    if let one {
                        words = try one(now, session, package, &passed, part, isCancelled)
                    } else {
                        words = try liveWords(now, session, package, &passed, part, isCancelled)
                    }
                    // The flag is read last before the save: a cancel keeps the package as it was.
                    guard !isCancelled() else { throw .cancelled }
                    return .done(
                        try add(
                            words, of: now, replace: replaces, to: &session, modelFile: passed, written: &written))
                }
            } catch {
                guard track == nil, case .body(.engine(.audioRead)) = error else { throw error }
                result = .failed(error.message(package: package.path))
                hasFailed = true
            }
            each(id, result)
        }
        return hasFailed
    }

    /// Adds `words` to `session` as a transcript of the job, and gives its lines.
    private func add(
        _ words: TranscribedWords, of track: Track, replace: Bool, to session: inout Session,
        modelFile: PassedModelFile?, written: inout JobTranscripts
    ) throws(TranscribeFailure) -> [String] {
        let added: (id: TranscriptID?, kept: Int, skipped: Int, dropped: [String])
        do throws(SessionError) {
            added = try session.addTranscript(
                words.words, name: name ?? track.name, derived: [], replace: replace, job: &written)
        } catch {
            throw .session(error)
        }
        return Self.lines(
            id: added.id, kept: added.kept, skipped: added.skipped, untimed: words.untimed, dropped: added.dropped,
            modelFile: modelFile)
    }

    /// The live `TranscribeOne`: the model of the model folder (decision 0065 D2), or a model file of the user
    /// after its check in the helper `dirigible model check` (D8), then whisper.cpp.
    private func liveWords(
        _ track: Track, _ session: Session, _ package: URL, _ passed: inout PassedModelFile?,
        _ progress: @escaping (Double) -> Void, _ isCancelled: @escaping @Sendable () -> Bool
    ) throws(TranscribeFailure) -> TranscribedWords {
        let checked: CheckedModel
        switch model {
        case .catalog(let entry):
            let file = WhisperModelStore.folder().appending(path: entry.fileName)
            guard FileManager.default.fileExists(atPath: file.path) else {
                throw .noModel(file.path, option: spelling("model"))
            }
            guard let model = entry.checked(at: file) else { throw .checksum(file.path) }
            checked = model
        case .file(let url, _):
            do throws(ModelFileCheckError) {
                checked = try ModelFileCheck.run(url, passed: passed, stop: isCancelled)
            } catch {
                switch error {
                case .unreadable(errno: ENOENT): throw .noModel(url.path, option: nil)
                case .stopped: throw .cancelled
                default: throw .engine(.modelFile(error))
                }
            }
            if case .file(let record) = checked.source { passed = record }
        }
        let result: TranscribedWords?
        do throws(TranscribeError) {
            result = try transcribeTrack(
                track, of: session, package: package, language: language, model: checked, log: .disabled,
                isCancelled: isCancelled, progress: progress)
        } catch {
            throw .engine(error)
        }
        guard let words = result else { throw .cancelled }
        return words
    }

    /// The job of a tool call on the files. The error has the lines of the finished tracks too.
    func run(_ package: URL, path: String, control: CallControl, one: TranscribeOne? = nil) throws(ToolError)
        -> String
    {
        var results: [(TrackID, TrackResult)] = []
        var end: String?
        do throws(EditFailure<TranscribeFailure>) {
            _ = try run(
                package, log: control.log, progress: { control.report($0) },
                isCancelled: { control.isCancelled() }, one: one, each: { results.append(($0, $1)) })
        } catch {
            end = error.message(package: path)
        }
        let (text, isError) = reply(results, end: end)
        guard !isError else { throw ToolError(text) }
        return text
    }
}
