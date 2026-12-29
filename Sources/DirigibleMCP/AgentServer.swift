import DirigibleAudio
import DirigibleCore
import Foundation
import Observation

/// A window that an agent call can reach: its studio, why the app refuses agent edits now
/// (C4), or nil, and the consent sheet of `record` (decision 0048), or nil. With `sheetCause`, the
/// window cannot show the export sheet of an agent `export` or `render`: the call is refused
/// (decision 0049). `commit` saves the typed values of the window before a long job, as a take start does.
/// The server makes a target in the same main-actor turn as its busy test, so `editBusy` is a value.
package struct AgentTarget {
    package typealias Record = @MainActor (RecordRequest, AgentName, AgentConnection) async -> RecordAnswer

    package let studio: Studio
    package let busy: AgentBusy?
    /// Why the app refuses work that can change the session: `busy`, else the dialog of the window.
    package let editBusy: AgentBusy?
    /// Why the window cannot show a sheet now, or nil. `.dialog` is an alert, a sheet, or a panel
    /// that only the user can finish or close; `.export` is an export of the window. A live job
    /// reads it again after each await.
    package let sheetCause: @MainActor () -> AgentBusy?
    package let record: Record?
    package let commit: @MainActor () -> Void

    package init(
        studio: Studio, busy: AgentBusy? = nil, dialog: AgentBusy? = nil,
        sheetCause: @escaping @MainActor () -> AgentBusy? = { nil }, record: Record? = nil,
        commit: @escaping @MainActor () -> Void = {}
    ) {
        editBusy = busy ?? dialog
        (self.studio, self.busy, self.sheetCause, self.record, self.commit) = (studio, busy, sheetCause, record, commit)
    }
}

/// Why the app refuses a live agent edit (C4). The CLI keeps the text of `StudioError.busy`.
package enum AgentBusy: Sendable {
    /// The studio is not idle: a take, an import, a level, a tag write, or the settle of a close.
    case task
    case drag
    case closing
    case quit
    /// A record request waits for the user (decision 0048).
    case asking
    /// The window shows an alert, a sheet, or a panel that only the user can finish or close.
    case dialog
    /// An export of the window runs: a second export waits for its end.
    case export
    /// A take of the package is not finalized.
    case pendingTake

    package func message(package: String) -> String {
        let later = "Try again later."
        let (cause, step) =
            switch self {
            case .task: ("a take, an import, a level, a tag write, or a close runs", later)
            case .drag: ("a drag runs in its window", later)
            case .closing: ("its window closes", later)
            case .quit: ("Dirigible quits", later)
            case .asking: ("a record request waits for the user", later)
            case .dialog:
                (
                    "its window shows an alert, a sheet, or a panel",
                    "Ask the user to finish or close it in Dirigible, then try again."
                )
            case .export: ("an export runs in its window", later)
            case .pendingTake: ("a take is not finalized", later)
            }
        return "\(package) is busy in Dirigible: \(cause). \(step)"
    }
}

/// The app server of decision 0046: the face of `AgentListener` for the app and its views. The
/// app owns one, and starts and stops it with the Settings switch.
@MainActor @Observable
package final class AgentServer {
    package enum State: Equatable, Sendable {
        case off
        case listening
        /// Another copy of the app holds the lock and serves the agents (C9).
        case servedElsewhere
        /// The folder, the lock, or the socket failed, for example a path over 103 bytes (C10).
        case failed
    }

    package private(set) var state = State.off
    /// The number of open bridge connections, for the agent mark (C12).
    package private(set) var connected = 0

    private let socket: URL
    private let log: DiagnosticLog
    private let targets: @MainActor () -> [AgentTarget]
    @ObservationIgnored private(set) var listener: AgentListener?
    /// True from a stop until its listener freed the lock. A start in that time waits for it.
    @ObservationIgnored private(set) var draining = false
    @ObservationIgnored private var startAfterDrain = false
    /// One more for each start, so a count of a stopped listener does not change `connected`.
    @ObservationIgnored private var generation = 0
    /// The calls with no reply yet. A stop cancels them in its own turn: the cancel of the listener comes
    /// later, from its queue, and an edit or a take could land before it.
    @ObservationIgnored private var running: Set<Task<AgentReply, Never>> = []

    /// `targets` gives the windows of the app on each call. `log` gets one line for each call.
    package init(
        socket: URL = agentSocketPath(), log: DiagnosticLog = .disabled,
        targets: @escaping @MainActor () -> [AgentTarget]
    ) {
        (self.socket, self.log, self.targets) = (socket, log, targets)
    }

    package func start() {
        guard listener == nil else { return }
        guard !draining else {
            startAfterDrain = true
            return
        }
        // A second guard after MSG_NOSIGNAL and SO_NOSIGPIPE (C16). It is of the whole process,
        // and a child process of the app gets it too.
        signal(SIGPIPE, SIG_IGN)
        generation += 1
        let generation = generation
        let opening = AgentListener.open(
            socket: socket,
            handle: { [weak self] call, report in
                await self?.answer(call, generation: generation, report: report) ?? .notOpen
            },
            counted: { [weak self] count in
                // The main queue is FIFO, so the last count of the listener is the last one set.
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.generation == generation, self.listener != nil else { return }
                        self.connected = count
                    }
                }
            })
        switch opening {
        case .listening(let listener):
            self.listener = listener
            state = .listening
        case .servedElsewhere: state = .servedElsewhere
        case .failed: state = .failed
        }
    }

    /// Closes the listener and the socket file soon, with no wait; each connection closes after
    /// its running call answers. A start during the stop opens when the old lock is free.
    package func stop() {
        startAfterDrain = false
        for call in running { call.cancel() }
        if let listener {
            draining = true
            listener.stop { [weak self] in
                guard let self else { return }
                draining = false
                if startAfterDrain {
                    startAfterDrain = false
                    start()
                }
            }
        }
        listener = nil
        state = .off
        connected = 0
    }

    /// Writes `agent call` with the tool, the ms, and the error flag, and never an argument
    /// (decision 0059).
    private func answer(_ call: AgentCall, generation: Int, report: @escaping @Sendable (Double) -> Void) async
        -> AgentReply
    {
        let start = ContinuousClock.now
        let work = Task { await self.reply(to: call, generation: generation, report: report) }
        running.insert(work)
        let reply = await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
        running.remove(work)
        let failed = if case .result(_, isError: true) = reply { true } else { false }
        log.note(
            .agent, "call",
            [
                "tool": .text(call.tool), "ms": .milliseconds((ContinuousClock.now - start) / .milliseconds(1)),
                "error": .text(failed ? "true" : "false"),
            ])
        return reply
    }

    /// Runs the call. On an archived window (decision 0072) it runs `Studio.unarchive`, with
    /// `report` as its progress, then runs the call once more.
    private func reply(to call: AgentCall, generation: Int, report: @escaping @Sendable (Double) -> Void) async
        -> AgentReply
    {
        let target: AgentTarget
        switch await openTarget(of: call) {
        case .window(let found): target = found
        case .reply(let reply): return reply
        }
        let first = await dispatch(call, target: target, generation: generation, report: report)
        guard first == .archived else { return withSaveFault(first, of: call, in: target.studio) }
        do throws(StudioError) {
            _ = try await target.studio.unarchive { report($0) }
        } catch .busy {
            return .result(text: (target.busy ?? .task).message(package: call.path), isError: true)
        } catch {
            if error == .archive(.cancelled), let ended = endedReply(call, generation) { return ended }
            return .result(text: error.message(package: call.path), isError: true)
        }
        let again: AgentTarget
        switch await openTarget(of: call) {
        case .window(let found): again = found
        case .reply(let reply): return reply
        }
        let second = await dispatch(call, target: again, generation: generation, report: report)
        guard second == .archived else { return withSaveFault(second, of: call, in: again.studio) }
        return .result(text: StudioError.archived.message(package: call.path), isError: true)
    }

    /// `reply` with the text of a failed save under it, for work that can change the session. A short
    /// edit replies before its own save, so the text names the last save. An error gets it only from a job over
    /// all tracks (`keepsFinishedTracks`).
    private func withSaveFault(_ reply: AgentReply, of call: AgentCall, in studio: Studio) -> AgentReply {
        guard call.work.canChangeSession, let error = studio.saveError,
            case .result(let text, isError: let isError) = reply, !isError || call.work.keepsFinishedTracks
        else { return reply }
        return .result(text: "\(text)\n\(notSavedMessage(error, package: call.path))", isError: isError)
    }

    private enum Opened {
        case window(AgentTarget)
        /// The reply of a call that has no window, or whose window must not run it.
        case reply(AgentReply)
    }

    /// The window of the package of `call`. A window whose path and identity match is it, with no wait.
    /// Else its package can have moved since its last write, so the lock says where the package is now.
    /// When the lock finds no package, a read still gets the window. An edit is refused: "not open"
    /// would let the bridge edit the files under the window.
    private func openTarget(of call: AgentCall) async -> Opened {
        let path = call.identity.path
        let windows = targets()
        if let target = windows.first(where: {
            $0.studio.url.path == path && PackageID.same(call.package, $0.studio.identity)
        }) {
            return .window(target)
        }
        for studio in windows.map(\.studio)
        where studio.url.path == path || PackageID.same(call.package, studio.identity) {
            let now = await studio.packagePath()
            // The window can close in the wait, and its busy state can change.
            guard let target = targets().first(where: { $0.studio === studio }) else { continue }
            switch now {
            case .success(let package) where package.path == path: return .window(target)
            case .failure where studio.url.path == path && !call.work.canChangeSession: return .window(target)
            case .failure(let error) where studio.url.path == path:
                return .reply(.result(text: error.message(package: call.path), isError: true))
            default: continue
            }
        }
        return .reply(.notOpen)
    }

    /// The reply of a call that a stop of this server or its bridge ended, or nil.
    private func endedReply(_ call: AgentCall, _ generation: Int) -> AgentReply? {
        if listener == nil || self.generation != generation {
            return .result(text: serverStopMessage(call.work), isError: true)
        }
        return Task.isCancelled ? .result(text: cancelledMessage, isError: true) : nil
    }

    /// Runs the call, but not when it ended before its turn: its agent reads no reply, or reads that
    /// nothing ran. Nothing waits between this test and a short edit.
    private func dispatch(
        _ call: AgentCall, target: AgentTarget, generation: Int, report: @escaping @Sendable (Double) -> Void
    ) async -> AgentReply {
        if let ended = endedReply(call, generation) { return ended }
        if case .record(let request) = call.work { return await liveRecord(request, call, target: target) }
        if case .transport(let work) = call.work { return await liveTransport(work, call, target: target) }
        if case .info(let tracks, let range, let compact) = call.work {
            return await liveInfo(tracks: tracks, range: range, compact: compact, call, target: target)
        }
        guard call.work.isLong else { return liveCall(call, target: target) }
        let reply = await liveJob(call, target: target, report: report)
        // A stop of the server cancels the job too, but the agent did not cancel it (decision 0049).
        guard reply == .result(text: cancelledMessage, isError: true) else { return reply }
        return endedReply(call, generation) ?? reply
    }
}
