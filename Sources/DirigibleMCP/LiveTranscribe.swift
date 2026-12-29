import DirigibleAudio

/// `transcribe` through `Studio.transcribe`: one undo step with the agent name, after a download of
/// a missing model or the check of a model file. A take start, the banner Cancel, the close of the
/// window, or a cancel of the call ends it with no word added (decision 0065). `report` gets the
/// fraction of each stage.
@MainActor
func liveTranscribe(
    _ work: TranscribeWork, studio: Studio, call: AgentCall, report: @escaping @Sendable (Double) -> Void
) async -> AgentReply {
    let tracks = work.track.map { [$0] } ?? TranscribePlan(studio.session, replace: work.replace).tracks
    do throws(StudioError) {
        let outcome = try await studio.transcribe(
            tracks: tracks, replace: work.replace, language: work.language, model: work.model, name: work.name,
            agent: call.agent
        ) { stage in report(toolFraction(stage)) }
        if let error = outcome.end ?? outcome.failed.first?.error { throw error }
        var lines = outcome.done.flatMap { done in
            TranscribeWork.lines(
                id: done.id, kept: done.kept, skipped: done.skipped, untimed: done.untimed, dropped: done.dropped,
                modelFile: done.modelFile)
        }
        // A track with no clip has no report. Its text is that of a track with no words.
        lines += outcome.skipped.flatMap { _ in
            TranscribeWork.lines(id: nil, kept: 0, skipped: 0, untimed: 0, dropped: [], modelFile: nil)
        }
        return .result(text: lines.joined(separator: "\n"), isError: false)
    } catch .transcriptionYielded {
        return .result(text: "Dirigible stopped the transcription for a take. \(noWords)", isError: true)
    } catch .transcriptionCancelled {
        // A cancel of the call task: the bridge closed, or `AgentServer` gives the server stop text.
        let text =
            Task.isCancelled
            ? cancelledMessage
            : "The user cancelled the transcription, or closed the session window, in Dirigible. \(noWords)"
        return .result(text: text, isError: true)
    } catch .busy {
        return .result(text: AgentBusy.task.message(package: call.path), isError: true)
    } catch {
        return .refusal(error, package: call.path)
    }
}

/// The tool scale of a transcription stage: the download from 0 to 0.2, the transcription from
/// 0.2 to 1. MCP progress must grow, so the second stage does not start again at 0. The check of a
/// model file of the user takes the place of the download at 0, and its end gives no new value.
func toolFraction(_ stage: TranscribeProgress) -> Double {
    switch stage {
    case .download(let fraction): 0.2 * fraction
    case .check, .checked: 0
    case .transcribe(let fraction, _, _, _): 0.2 + 0.8 * fraction
    }
}

private let noWords = "No words were added."
