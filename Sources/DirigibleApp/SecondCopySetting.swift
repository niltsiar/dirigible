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
        for window in windows.values { window.studio?.secondCopyFolder = folder }
    }

    /// Choose Folder... of the Settings pop-up: a cancel changes nothing.
    func chooseSecondCopyFolder() {
        chooseSecondCopy { [weak self] url in
            if let url { self?.setSecondCopyFolder(url) }
        }
    }
}

/// The Second Copy pop-up of Settings: Off, the chosen folder by name, and Choose Folder... that opens
/// the folder panel.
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
        Picker(L10n.secondCopySetting.key, selection: $pick) {
            Text(L10n.secondCopyOff.key).tag(Pick.off)
            if let folder { Text(verbatim: folder.lastPathComponent).tag(Pick.folder) }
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
        Text(L10n.secondCopyHelp.key).settingsHelp()
    }
}
