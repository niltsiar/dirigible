import DirigibleAudio
import DirigibleCore

/// `transcribe` through `Studio.transcribe`: one undo step for each track with the agent name, after a
/// download of a missing model or the check of a model file. A take start, the banner Cancel, the close of the
/// window, or a cancel of the call ends it: the running track adds no word, and the finished tracks keep
/// theirs (decision 0065). `report` gets the fraction of each stage.
@MainActor
func liveTranscribe(
    _ work: TranscribeWork, studio: Studio, call: AgentCall, report: @escaping @Sendable (Double) -> Void
) async -> AgentReply {
    let plan = TranscribePlan(studio.session, replace: work.replace)
    let (tracks, replacing): ([TrackID], Set<TrackID>) =
        if let track = work.track { ([track], [track]) } else { (plan.tracks, plan.replacing) }
    let outcome: TranscribeOutcome
    do throws(StudioError) {
        outcome = try await studio.transcribe(
            tracks: tracks, replace: replacing, language: work.language, model: work.model, name: work.name,
            agent: call.agent
        ) { stage in report(toolFraction(stage)) }
    } catch .busy {
        return .result(text: AgentBusy.task.message(package: call.path), isError: true)
    } catch {
        return .refusal(error, package: call.path)
    }

    let kept = outcome.done.isEmpty ? "No words were added." : keptWords
    var end: String?
    switch outcome.end {
    case nil: break
    case .transcriptionYielded: end = "Dirigible stopped the transcription for a take. \(kept)"
    // A cancel of the call task: the bridge closed, or `AgentServer` gives the server stop text.
    case .transcriptionCancelled where Task.isCancelled: return .result(text: cancelledMessage, isError: true)
    case .transcriptionCancelled:
        end = "The user cancelled the transcription, or closed the session window, in Dirigible. \(kept)"
    case let error?: end = error.message(package: call.path)
    }

    var results = outcome.done.map { done in
        let lines = TranscribeWork.lines(
            id: done.id, kept: done.kept, skipped: done.skipped, untimed: done.untimed, dropped: done.dropped,
            modelFile: done.modelFile)
        return (done.track, TrackResult.done(lines))
    }
    if work.track != nil {
        end = end ?? outcome.failed.first?.error.message(package: call.path)
    } else {
        results += outcome.failed.map { ($0.track, TrackResult.failed($0.error.message(package: call.path))) }
        let order = Dictionary(uniqueKeysWithValues: tracks.enumerated().map { ($1, $0) })
        results.sort { order[$0.0, default: 0] < order[$1.0, default: 0] }
        results += (plan.skipped + outcome.skipped).map { ($0.track, TrackResult.skipped($0.reason)) }
    }
    let (text, isError) = work.reply(results, end: end)
    return .result(text: text, isError: isError)
}

/// The end of the text of a job that stopped after a finished track.
let keptWords = "Finished tracks keep their words."

/// The tool scale of a transcription stage: the download from 0 to 0.2, the transcription from
/// 0.2 to 1. MCP progress must grow, so the second stage does not start again at 0, and `ProgressGate` drops
/// a smaller value, as for a second download between two tracks. The check of a model file of the user takes
/// the place of the download at 0, and its end gives no new value.
func toolFraction(_ stage: TranscribeProgress) -> Double {
    switch stage {
    case .download(let fraction): 0.2 * fraction
    case .check, .checked: 0
    case .transcribe(let fraction, _, _, _): 0.2 + 0.8 * fraction
    }
}
