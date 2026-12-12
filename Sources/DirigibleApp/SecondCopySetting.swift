import AppKit
import SwiftUI

extension AppDelegate {
    static let secondCopyKey = "record.secondCopy.folder"

    /// The folder of a stored value: an absolute path in text, which need not exist, because the disk
    /// can be away at launch. Any other value reads as Off (nil).
    static func secondCopyFolder(stored: Any?) -> URL? {
        guard let path = stored as? String, path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// The one writer of the second-copy folder (decision 0082): the preference and the studio of each
    /// open window. A window opened later reads `secondCopyFolder` in `adopt`. Nil is Off.
    func setSecondCopyFolder(_ url: URL?) {
        let folder = url.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
        if let folder {
            defaults?.set(folder.path, forKey: Self.secondCopyKey)
        } else {
            defaults?.removeObject(forKey: Self.secondCopyKey)
        }
        secondCopyFolder = folder
        forgetSecondCopyFolderAnswer()
        for window in windows.values { window.studio?.secondCopyFolder = folder }
    }

    /// The folder panel of Choose Folder...: folders only, and its message says what the folder is for.
    static func secondCopyPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = L10n.secondCopyPanelMessage.text
        panel.prompt = L10n.startFolderChoose.text
        return panel
    }

    /// Choose Folder... of the Settings pop-up: a cancel changes nothing.
    func chooseSecondCopyFolder() {
        chooseSecondCopy { [weak self] url in
            if let url { self?.setSecondCopyFolder(url) }
        }
    }
}

/// What Settings shows for the second-copy folder. `checking` is a stored folder before a check of it
/// returns: the name shows and the help line is hidden.
enum SecondCopyFolderState: Equatable {
    case off
    case checking(URL)
    case there(URL)
    case missing(URL)

    /// The title of the folder item of the pop-up. Nil for Off, which has no folder item.
    var itemTitle: String? {
        switch self {
        case .off: nil
        case .checking(let folder), .there(let folder): folder.lastPathComponent
        case .missing(let folder): L10n.secondCopyFolderMissing.format(folder.lastPathComponent)
        }
    }

    /// The help line below the pop-up. `checking` keeps the line of a folder that is there, hidden.
    var help: L10n {
        switch self {
        case .off: .secondCopyHelpOff
        case .checking, .there: .secondCopyHelp
        case .missing: .secondCopyHelpMissing
        }
    }

    var showsHelp: Bool {
        if case .checking = self { false } else { true }
    }
}

/// The queue of each folder check. A check that a hung disk holds keeps a thread of this queue, not one
/// of the main actor or of the concurrency pool, which has one thread for each core.
private let secondCopyFolderQueue = DispatchQueue(label: "Dirigible.SecondCopyFolder", attributes: .concurrent)

/// Whether the second-copy folder is a folder. The disk can hang, so `isFolder` runs on a queue of its
/// own.
nonisolated func secondCopyFolderExists(_ folder: URL, isFolder: @escaping @Sendable (URL) -> Bool) async -> Bool {
    await withCheckedContinuation { continuation in
        secondCopyFolderQueue.async { continuation.resume(returning: isFolder(folder)) }
    }
}

extension AppDelegate {
    /// The state that Settings shows. A stored folder is `checking` until a check of that folder returns.
    var secondCopyFolderState: SecondCopyFolderState {
        guard let folder = secondCopyFolder else { return .off }
        guard let answer = secondCopyFolderAnswer, answer.folder == folder else { return .checking(folder) }
        return answer.exists ? .there(folder) : .missing(folder)
    }

    /// Returns when the state is no longer `checking`. It starts a check only when none of its folder is
    /// in flight, else it waits for that one, so a slow disk holds one check, not one for each open of
    /// Settings. A check of an old folder that hangs does not hold a new folder. A cancelled refresh
    /// stops after the check that it waits for.
    func refreshSecondCopyFolderState() async {
        while !Task.isCancelled, case .checking(let folder) = secondCopyFolderState {
            let inFlight = secondCopyFolderCheck.flatMap { $0.folder == folder ? $0.task : nil }
            await (inFlight ?? startSecondCopyFolderCheck(folder)).value
        }
    }

    /// The close of Settings, and each change of the folder: the next state is `checking`. A check in
    /// flight drops its answer.
    func forgetSecondCopyFolderAnswer() {
        secondCopyFolderAnswer = nil
        secondCopyFolderCheck?.task.cancel()
    }

    private func startSecondCopyFolderCheck(_ folder: URL) -> Task<Void, Never> {
        let isFolder = isFolder
        let id = UUID()
        let check = Task {
            let there = await secondCopyFolderExists(folder, isFolder: isFolder)
            if secondCopyFolderCheck?.id == id { secondCopyFolderCheck = nil }
            if !Task.isCancelled, secondCopyFolder == folder { secondCopyFolderAnswer = (folder, there) }
        }
        secondCopyFolderCheck = (id, folder, check)
        return check
    }
}

/// The Second Copy pop-up of Settings: Off, the chosen folder by name, and Choose Folder... that opens
/// the folder panel. The view reads `secondCopyFolderState` and starts its refresh; the app delegate
/// owns the check.
struct SecondCopySettingsView: View {
    let app: AppDelegate

    private enum Pick: Hashable {
        case off, folder, choose
    }

    @State private var pick: Pick

    init(app: AppDelegate) {
        self.app = app
        _pick = State(initialValue: app.secondCopyFolder == nil ? .off : .folder)
    }

    var body: some View {
        let folder = app.secondCopyFolder
        let state = app.secondCopyFolderState
        Picker(L10n.secondCopySetting.key, selection: $pick) {
            Text(L10n.secondCopyOff.key).tag(Pick.off)
            if let title = state.itemTitle { Text(verbatim: title).tag(Pick.folder) }
            Divider()
            Text(L10n.secondCopyChoose.key).tag(Pick.choose)
        }
        .onChange(of: pick) { _, new in
            switch new {
            case .off: app.setSecondCopyFolder(nil)
            case .folder: break
            case .choose:
                pick = app.secondCopyFolder == nil ? .off : .folder
                app.chooseSecondCopyFolder()
            }
        }
        .onChange(of: folder) { _, new in pick = new == nil ? .off : .folder }
        .task(id: folder) { await app.refreshSecondCopyFolderState() }
        .onDisappear { app.forgetSecondCopyFolderAnswer() }
        let help = Text(state.help.key).settingsHelp()
        if state.showsHelp { help } else { help.hidden() }
    }
}
