import DirigibleAudio
import DirigibleCore
import Foundation

/// `episode_tag` through `Studio.writeTags`: the episode of the window, also an unsaved edit. A take start,
/// the close of the window, or a cancel of the call ends the write, and the file does not change. It has no
/// progress. A running export or a dialog of the window refuses it first, as `export`.
@MainActor
func liveEpisodeTag(_ work: EpisodeTagWork, target: AgentTarget, path: String) async -> AgentReply {
    let studio = target.studio
    if let busy = exportBusy(studio) ?? target.sheetCause() {
        return .result(text: busy.message(package: path), isError: true)
    }
    let file: URL
    do throws(EpisodeTagFailure) { file = try await resolved(work) } catch {
        return .result(text: error.message, isError: true)
    }
    // The user can open a dialog or start an export during the resolve. No await comes between this read
    // and the job slot.
    if let busy = target.sheetCause() { return .result(text: busy.message(package: path), isError: true) }
    let episode = work.episode(of: studio.session.episode)
    do throws(StudioError) {
        let report = try await studio.writeTags(episode, toMP3: file)
        return .result(text: EpisodeTagWork.text(of: work.lines(of: report, episode)), isError: false)
    } catch .tags(.cancelled) {
        // A cancel of the call task: the bridge closed, or `AgentServer` gives the server stop text.
        let text =
            Task.isCancelled
            ? cancelledMessage
            : stopMessage(studio.exportStop, noun: "tag write", nothing: "The file did not change.")
        return .result(text: text, isError: true)
    } catch .tags(let error) {
        return .result(text: work.failure(error).message, isError: true)
    } catch .busy {
        return .result(text: (exportBusy(studio) ?? .task).message(package: path), isError: true)
    } catch {
        return .refusal(error, package: path)
    }
}

/// The resolve of the MP3 path off the main actor: realpath is file I/O.
@concurrent private func resolved(_ work: EpisodeTagWork) async throws(EpisodeTagFailure) -> URL { try work.target() }
