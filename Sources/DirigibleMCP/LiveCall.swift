import DirigibleAudio
import DirigibleCore
import Foundation

/// The two refusals of a live edit whose body has its own error: a `StudioError` of the core,
/// and the error of the body.
private enum LiveEditError<Body: Error>: Error {
    case studio(StudioError)
    case body(Body)
}

/// Runs one agent call on the studio of an open window (decision 0046 Live tools). An edit is one
/// `Studio.edit`: one undo entry with the agent name and one autosave. A read reads the studio. A
/// call that copies files, and `file_prune` (decision 0047), give the "open in Dirigible" error,
/// and `session_create` runs on the files, where the package exists.
@MainActor
func liveCall(_ call: AgentCall, target: AgentTarget) -> AgentReply {
    let (studio, path) = (target.studio, call.path)
    let refusedOpen = AgentReply.result(text: openInAppMessage(path), isError: true)
    /// The one busy guard of a live edit.
    func refuseBusy() throws(StudioError) { if target.editBusy != nil { throw .busy } }
    func edit<Result>(ripple: RippleNeed, _ body: (inout Session) throws(SessionError) -> Result) throws(StudioError)
        -> Result
    {
        try refuseBusy()
        return try studio.edit(ripple: ripple.isNeeded(studio.session), agent: call.agent, body)
    }
    /// A live edit whose body has its own error: a studio refusal throws, and a body error comes
    /// back as `.failure`, so the case gives its own text.
    func edit<Value, Body: Error>(_ body: (inout Session) throws(Body) -> Value) throws(StudioError)
        -> Swift.Result<Value, Body>
    {
        try refuseBusy()
        do throws(LiveEditError<Body>) {
            return .success(
                try studio.edit(agent: call.agent, refused: LiveEditError.studio) {
                    session throws(LiveEditError<Body>) in
                    do throws(Body) { return try body(&session) } catch { throw .body(error) }
                })
        } catch {
            switch error {
            case .studio(let error): throw error
            case .body(let error): return .failure(error)
            }
        }
    }
    do throws(StudioError) {
        switch call.work {
        case .edit(let ripple, let body):
            let revision = studio.sessionRevision
            let ids = try edit(ripple: ripple, body)
            let note = TakeWork.note(studio, after: revision, agent: call.agent)
            return .result(text: ((ids.isEmpty ? ["OK"] : ids) + note).joined(separator: "\n"), isError: false)
        case .takeImport(let take, let body):
            let read = studio.takeMap
            if let fault = read.fault(take: take, in: studio.session) {
                return .result(text: TakeImportError.anchor(fault).message, isError: true)
            }
            let lines = try edit(ripple: false) { session throws(SessionError) in try body(&session, read.map) }
            return .result(text: lines.joined(separator: "\n"), isError: false)
        case .marker(let work):
            if let image = work.image, !image.isEmpty { return refusedOpen }
            let set = try edit { session throws(MarkerEditError) in try work.edit(&session) }
            switch set {
            case .success(let id): return .result(text: id.rawValue, isError: false)
            case .failure(let error): return .result(text: error.message, isError: true)
            }
        case .episode(let work):
            if let artwork = work.artwork, !artwork.isEmpty { return refusedOpen }
            try edit(ripple: false) { session in work.edit(&session) }
            return .result(text: "OK", isError: false)
        case .episodeInfo:
            // EpisodeView holds only strings, numbers, and a flag, so the encode does not fail.
            return .result(text: (try? EpisodeView(studio.session.episode).json(pretty: false)) ?? "{}", isError: false)
        case .words(let query):
            do throws(ToolError) {
                return .result(text: try TranscriptWork.wordsText(studio.session, query), isError: false)
            } catch {
                return .result(text: error.message, isError: true)
            }
        case .takeMap(let query):
            do throws(TakeMapError) {
                return .result(
                    text: try TakeWork.text(studio.takeMap, session: studio.session, query: query), isError: false)
            } catch {
                return .result(text: error.message, isError: true)
            }
        case .bins:
            return .result(text: BinWork.list(studio.session), isError: false)
        case .readings:
            return .result(text: ReadingWork.list(studio.session), isError: false)
        case .backups:
            let names = studio.backups.map(\.fileName)
            return .result(text: names.isEmpty ? "No backups." : names.joined(separator: "\n"), isError: false)
        case .batch(let work):
            let revision = studio.sessionRevision
            let results: [[String]]
            let ran = try edit { session throws(BatchWork.Failure) in
                try work.run(&session, canRipple: { studio.canRipple($0) })
            }
            switch ran {
            case .success(let value): results = value
            case .failure(let failure):
                let split = StudioError.rippleBlocked.message(package: path)
                return .result(text: failure.message(rippleBlocked: split), isError: true)
            }
            let note = TakeWork.note(studio, after: revision, agent: call.agent)
            return .result(text: (work.lines(results) + note).joined(separator: "\n"), isError: false)
        case .paste, .favorite, .revert, .prune, .archive: return refusedOpen
        // `AgentServer` sends `record` to `liveRecord`, `transport` to `liveTransport`, `info` to
        // `liveInfo`, and long work to `liveJob`.
        case .create, .record, .transport, .info, .loudness, .export, .stems, .level, .duck, .ride, .sync, .matchVoice,
            .importFile, .importSession,
            .splitStereo,
            .clipRender,
            .chapters,
            .transcriptExport, .episodeTag,
            .read, .transcribe:
            return .notOpen
        }
    } catch .busy {
        return .result(text: (target.editBusy ?? .task).message(package: path), isError: true)
    } catch {
        return .refusal(error, package: path)
    }
}

extension AgentReply {
    /// The reply of a refused live studio call: `.archived` for an archived window, else the error text.
    static func refusal(_ error: StudioError, package: String) -> AgentReply {
        error == .archived ? .archived : .result(text: error.message(package: package), isError: true)
    }
}

/// `session_info` on the studio of an open window. The raw verdicts read file headers and
/// sidecars, so they are read off the main actor, on the session of the call (decision 0071). They
/// come from the path of the call: `studio.url` follows a rename only at the next save.
@MainActor
func liveInfo(
    tracks: [TrackID]?, range: Range<Frames>?, compact: Bool, _ call: AgentCall, target: AgentTarget
) async -> AgentReply {
    let studio = target.studio
    let (session, media, takeMap) = (studio.session, studio.missingMedia, studio.takeMap)
    // They come before the keys of the session. `MCPServer.encode` sorts them, so `notSaved` is the first one.
    var liveKeys: [String: Any] = [:]
    if let error = studio.saveError { liveKeys["notSaved"] = error.message(package: call.path) }
    let warnings = liveTakeWarnings(studio, package: call.path)
    if !warnings.isEmpty { liveKeys["takeWarnings"] = warnings }
    let (raw, archive) = await rawVerdicts(of: session, in: call.identity)
    do throws(ToolError) {
        let text = try infoText(
            session, media: media, takeMap: takeMap, raw: raw, archive: archive, tracks: tracks, range: range,
            compact: compact)
        guard !liveKeys.isEmpty else { return .result(text: text, isError: false) }
        // Each form of the text is one JSON object that is not empty.
        return .result(text: "\(MCPServer.encode(liveKeys).dropLast()),\(text.dropFirst())", isError: false)
    } catch {
        return .result(text: error.message, isError: true)
    }
}

/// The last line of the reply of an edit while the last save of the window failed. The save of the edit can
/// still come, so the text says nothing of it.
func notSavedMessage(_ error: StudioError, package: String) -> String {
    "The last save failed: \(error.message(package: package)) Until a save works, the changes are only in the open "
        + "window of Dirigible. Tell the user."
}

@concurrent nonisolated private func rawVerdicts(of session: Session, in package: URL) async
    -> ([SegmentName: RawVerdict], ArchiveState?)
{
    (rawCaptures(of: session, in: package), ArchiveState(session, in: package))
}

/// Asks the window of the package to record (decision 0048). The reply waits for the answer of
/// the user, so it is an async live call, as `liveTransport`. A target with no consent sheet runs on the files,
/// which refuse it.
@MainActor
func liveRecord(_ request: RecordRequest, _ call: AgentCall, target: AgentTarget) async -> AgentReply {
    if let busy = target.busy { return RecordAnswer.busy(busy).reply(package: call.path) }
    guard let record = target.record else { return .notOpen }
    let answer = await record(request, call.agent, call.connection)
    return answer == .refused(.archived)
        ? .archived : answer.reply(package: call.path, overRange: request.timed.range != nil)
}
