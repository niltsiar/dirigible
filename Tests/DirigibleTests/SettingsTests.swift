import AppKit
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleMCP

/// The agent part of Settings (decision 0046, criteria C1 and C13 of run 2026-10-12-mcp-in-app):
/// the switch and the setup commands.
@MainActor struct SettingsTests {
    /// C1: with no stored value, the app does not listen; the switch starts and stops the server
    /// and stores the choice.
    @Test func agentServerIsOffByDefault() throws {
        let domain = "DirigibleTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let folder = try SocketFolder()
        let socket = folder.socket
        let app = AppDelegate(recordings: nil, defaults: defaults, agentSocket: socket)

        app.startAgentsIfOn()
        #expect(app.agents.state == .off)
        #expect(!FileManager.default.fileExists(atPath: socket.path))

        app.setAgents(true)
        #expect(app.agents.state == .listening)
        #expect(defaults.bool(forKey: AppDelegate.agentsKey))
        #expect(FileManager.default.fileExists(atPath: socket.path))

        app.setAgents(false)
        #expect(app.agents.state == .off)
        #expect(!defaults.bool(forKey: AppDelegate.agentsKey))
    }

    /// C13: each item copies the registration text of its client, with the helper path in single
    /// quotes; a `'` in the path is written as `'\''`.
    @Test(arguments: [
        (
            SetupClient.claudeCode, "/Applications/Dirigible.app",
            "claude mcp add --scope user dirigible -- '/Applications/Dirigible.app/Contents/Helpers/dirigible' mcp"
        ),
        (
            .codex, "/Applications/Dirigible.app",
            "codex mcp add dirigible -- '/Applications/Dirigible.app/Contents/Helpers/dirigible' mcp"
        ),
        (
            .opencode, "/Applications/Dirigible.app",
            "opencode mcp add dirigible -- '/Applications/Dirigible.app/Contents/Helpers/dirigible' mcp"
        ),
        (.anyApp, "/Applications/Dirigible.app", "'/Applications/Dirigible.app/Contents/Helpers/dirigible' mcp"),
        (
            .anyApp, "/Applications/My Apps/Dirigible.app",
            "'/Applications/My Apps/Dirigible.app/Contents/Helpers/dirigible' mcp"
        ),
        (
            .anyApp, "/Applications/Bo's/Dirigible.app",
            #"'/Applications/Bo'\''s/Dirigible.app/Contents/Helpers/dirigible' mcp"#
        ),
    ])
    func setupCommandOfEachClient(client: SetupClient, bundle: String, text: String) {
        #expect(setupCommand(client, bundle: URL(filePath: bundle), readOnly: false, environment: [:]) == text)
    }

    /// C13: the verify copy sets `DIRIGIBLE_MCP_SOCKET` for the server, so the copied text reaches
    /// the copy and not the installed app. C35: it also sets `DIRIGIBLE_FAVORITES`, so the server
    /// writes the store of the copy and not the store of the user.
    @Test func setupCommandKeepsTheSocketOfTheCopy() {
        let bundle = URL(filePath: "/tmp/v/Dirigible.app")
        let text = setupCommand(
            .codex, bundle: bundle, readOnly: false, environment: ["DIRIGIBLE_MCP_SOCKET": "/tmp/v/mcp.sock"])
        #expect(
            text == "codex mcp add dirigible -- env 'DIRIGIBLE_MCP_SOCKET=/tmp/v/mcp.sock' "
                + "'/tmp/v/Dirigible.app/Contents/Helpers/dirigible' mcp")
        let copy = setupCommand(
            .codex, bundle: bundle, readOnly: false,
            environment: [
                "DIRIGIBLE_MCP_SOCKET": "/tmp/v/mcp.sock", "DIRIGIBLE_FAVORITES": "/tmp/v/Favorites.dirigible",
            ])
        #expect(
            copy == "codex mcp add dirigible -- env 'DIRIGIBLE_MCP_SOCKET=/tmp/v/mcp.sock' "
                + "'DIRIGIBLE_FAVORITES=/tmp/v/Favorites.dirigible' '/tmp/v/Dirigible.app/Contents/Helpers/dirigible' mcp",
            "the server of the copy gets its store")
        let store = setupCommand(
            .anyApp, bundle: bundle, readOnly: false,
            environment: ["DIRIGIBLE_FAVORITES": "/tmp/v/Favorites.dirigible"])
        #expect(
            store == "env 'DIRIGIBLE_FAVORITES=/tmp/v/Favorites.dirigible' "
                + "'/tmp/v/Dirigible.app/Contents/Helpers/dirigible' mcp",
            "a store with no socket")
    }

    /// C13: an app in App Translocation or on a read-only volume (a mounted disk image) copies
    /// nothing; an app on an external drive gets its command.
    @Test func translocatedAppCopiesNothing() {
        let translocated = URL(filePath: "/private/var/folders/x/T/AppTranslocation/1234/d/Dirigible.app")
        let external = URL(filePath: "/Volumes/SSD/Applications/Dirigible.app")
        #expect(setupCommand(.claudeCode, bundle: translocated, readOnly: false, environment: [:]) == nil)
        #expect(setupCommand(.claudeCode, bundle: external, readOnly: true, environment: [:]) == nil, "a disk image")
        #expect(
            setupCommand(.claudeCode, bundle: external, readOnly: false, environment: [:]) != nil, "an external drive")
        #expect(
            setupCommand(
                .claudeCode, bundle: URL(filePath: "/Applications/Dirigible.app"), readOnly: false, environment: [:])
                != nil)
    }

    /// C14: the texts of the Undo item name the agent in both languages.
    @Test func agentUndoTextsInBothLanguages() throws {
        let en = try stringsTable("en")
        let es = try stringsTable("es")
        let name = "Claude Code"
        #expect(String(format: try #require(en[L10n.undoAgent.rawValue]), name) == "Undo Claude Code Edit")
        #expect(String(format: try #require(en[L10n.redoAgent.rawValue]), name) == "Redo Claude Code Edit")
        #expect(
            String(format: try #require(es[L10n.undoAgent.rawValue]), name) == "Deshacer edición de Claude Code")
        #expect(
            String(format: try #require(es[L10n.redoAgent.rawValue]), name) == "Rehacer edición de Claude Code")
    }

    /// The Default waveform range pop-up has the nine ranges in order, shows the app default, and a
    /// pick sets the app default.
    @Test func theWaveformRangePopUpListsTheNineRanges() async throws {
        let app = AppDelegate(recordings: nil)
        app.waveformRangeDefault = .db36
        let window = NSWindow(contentViewController: NSHostingController(rootView: WaveformRangeSettingsView(app: app)))
        window.contentView?.layoutSubtreeIfNeeded()
        func popUp(in view: NSView) -> NSPopUpButton? {
            (view as? NSPopUpButton) ?? view.subviews.lazy.compactMap(popUp(in:)).first
        }
        let popUp = try #require(window.contentView.flatMap(popUp(in:)), "the pop-up")
        #expect(popUp.numberOfItems == WaveformRange.allCases.count && popUp.numberOfItems == 9)
        #expect(popUp.indexOfSelectedItem == 1, "36 dB is the second range")

        try #require(popUp.menu).performActionForItem(at: 8)
        await until(limit: .seconds(10), "the pick sets the default") { app.waveformRangeDefault == .db145 }
        #expect(app.waveformRangeDefault == .db145)
    }
}

/// A new folder `/tmp/dmcp-<pid>-XXXXXX`, short enough for a socket path (`sun_path` holds 104
/// bytes, and the temporary folder of the account is longer). Unlike the class of `DirigibleMCPTests`,
/// it is removed at deinit off the calling thread, through `FolderRemovals`. `scripts/sweep-test-temp.sh`
/// removes it after a kill. `atexit` runs handlers in reverse order, so `init` reads `TestTemp.root`
/// first: the removal of the root then runs after the wait for `FolderRemovals`.
final class SocketFolder {
    let url: URL
    var socket: URL { url.appending(path: "mcp.sock") }

    init() throws {
        _ = TestTemp.root
        var template = Array("/tmp/dmcp-\(getpid())-XXXXXX".utf8CString)
        guard let made = mkdtemp(&template) else { throw POSIXError(.EIO) }
        url = URL(filePath: String(cString: made))
    }

    deinit { FolderRemovals.remove(url) }
}
