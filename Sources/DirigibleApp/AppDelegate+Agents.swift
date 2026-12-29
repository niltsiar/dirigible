import AppKit
import DirigibleAudio
import DirigibleMCP

/// The agent server of the app (decision 0046): the Settings switch and the windows that an
/// agent call can reach.
extension AppDelegate {
    static let agentsKey = "agents.edit.open.sessions"

    /// The Settings switch. Off when no value is stored (C1).
    var agentsOn: Bool { defaults?.bool(forKey: Self.agentsKey) ?? false }

    /// Stores the switch, and starts or stops the server. Off ends each window grant in the same turn: the
    /// cancel of the calls comes later, from the queue of the listener.
    func setAgents(_ on: Bool) {
        defaults?.set(on, forKey: Self.agentsKey)
        guard !on else { return agents.start() }
        agents.stop()
        for window in windows.values { window.alwaysAskAgain() }
    }

    /// At launch, and after a cancelled Quit.
    func startAgentsIfOn() {
        if agentsOn { agents.start() }
    }

    /// Why the app refuses the agent calls on `window` now, or nil (C4): during a Quit, while the window
    /// is not open, while a record request waits or starts (decision 0048), and while a lane drag runs
    /// (an edit then cannot join the undo step of the drag).
    private func windowBusy(_ window: SessionWindow) -> AgentBusy? {
        if terminating { return .quit }
        guard case .open = window.phase else { return .closing }
        if window.consent != nil { return .asking }
        return window.timelineView?.gesture.isActive == true ? .drag : nil
    }

    /// Each window with a studio. `record` shows the consent sheet, and a long agent job saves the
    /// drafts first. A job reads `sheetCause` after its waits, so it starts with `windowBusy(_:)`.
    func agentTargets() -> [AgentTarget] {
        windows.values.compactMap { window in
            guard let studio = window.studio else { return nil }
            let sheetCause = { @MainActor [weak self, weak window] () -> AgentBusy? in
                guard let self, let window else { return .closing }
                return windowBusy(window) ?? window.sheetCause
            }
            return AgentTarget(
                studio: studio, busy: windowBusy(window), dialog: window.dialogCause, sheetCause: sheetCause
            ) { [weak window] request, agent, connection in
                await window?.askRecord(request, agent: agent, connection: connection) ?? .closed
            } commit: { [weak window] in
                window?.commitDrafts()
            }
        }
    }
}
