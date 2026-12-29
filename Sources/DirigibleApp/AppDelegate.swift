import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleMCP
import DirigibleTimeline
import Observation

/// The registry of session windows: one window per package, keyed by `packageIdentity`
/// (decision 0014). Finder, Open, Open Recent, and the launch reopen all come to `open`.
@Observable @MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var windows: [URL: SessionWindow] = [:]
    /// The one Copy and Cut of the app (decision 0042): in memory, not on `NSPasteboard`. A window
    /// close keeps it; a quit drops it.
    @ObservationIgnored var clipboard: Clipboard?
    /// The Favorites store of all windows (decision 0081): none in a test app.
    let favorites: FavoritesModel
    /// The window whose `NSWindow` is key. The commands act on it.
    var key: SessionWindow?
    /// The recent sessions, the newest first: the start window and File > Open Recent read it. The
    /// app preferences keep it as absolute paths (decision 0027). The list of
    /// `NSDocumentController` belongs to one code signature, and each ad-hoc build has a new one.
    var recent: [URL]
    static let recentKey = "recent.sessions"
    static let recentLimit = 10
    /// The folder of new sessions that the user chose with Change…, a `String` absolute path.
    static let folderKey = "session.folder"
    /// View > Snap (snap run): one value for all windows, kept in the app preferences. On when
    /// no value is stored.
    var snaps: Bool { didSet { defaults?.set(snaps, forKey: Self.snapKey) } }
    static let snapKey = "timeline.snaps"
    /// View > Grid (snap-to-grid run): one value for all windows, kept in the app preferences. Off
    /// when no value is stored. `toggleGrid` is the one writer.
    var showsGrid: Bool { didSet { defaults?.set(showsGrid, forKey: Self.gridKey) } }
    static let gridKey = "timeline.grid"
    /// Edit > Drag Mode: one value for all windows, kept in the app preferences. Overwrite when no
    /// value or an unknown value is stored.
    var dragMode: DragMode { didSet { defaults?.set(dragMode.rawValue, forKey: Self.dragModeKey) } }
    static let dragModeKey = "timeline.dragMode"
    /// The range of the waveform that a new window opens at and that Reset Waveform Zoom goes back to:
    /// one value for all windows, kept in the app preferences as the dB. An open window keeps its range
    /// when this changes; only its Reset target and its readout follow.
    var waveformRangeDefault: WaveformRange {
        didSet { defaults?.set(waveformRangeDefault.rawValue, forKey: Self.waveformRangeKey) }
    }
    static let waveformRangeKey = "timeline.waveform.range"
    /// The optional columns of the session index list: one value for all windows, kept in the app
    /// preferences. Name and Start always show.
    var indexColumns: IndexColumns { didSet { defaults?.set(indexColumns.stored, forKey: Self.indexColumnsKey) } }
    static let indexColumnsKey = "index.columns"
    /// The folder of the second copy of each take: one value for all windows, kept in the app
    /// preferences. Nil is Off. `setSecondCopyFolder` is the one writer.
    var secondCopyFolder: URL?
    /// The last answer of a check of `secondCopyFolder`: the folder that was checked, and whether it exists.
    var secondCopyFolderAnswer: (folder: URL, exists: Bool)?
    /// The newest check of a folder in flight, with the ID of its start. A refresh of the state joins it
    /// only when it checks the same folder.
    @ObservationIgnored var secondCopyFolderCheck: (id: UUID, folder: URL, task: Task<Void, Never>)?
    /// The speed that Period turns on (decision 0052): the last speed other than 1.
    var lastSpeed: Speed { didSet { defaults?.set(lastSpeed.factor, forKey: Self.speedKey) } }
    static let speedKey = "playback.lastSpeed"

    @ObservationIgnored let recordings: ActiveRecordings?
    /// The peak cache folder of every studio (decision 0017). Nil: no peaks (tests).
    @ObservationIgnored let peakCache: URL?
    /// The app preferences that a session window reads at open and writes (the header width).
    /// The Settings language pick writes `AppleLanguages` here too, so the app passes `.standard`:
    /// the runtime reads the language from the app domain at launch, never from a suite.
    /// Nil: the defaults of each value and no writes (tests, learning 4475c89).
    @ObservationIgnored let defaults: UserDefaults?
    /// The packages of the list at launch that exist, read once off the main actor (decision
    /// 0004).
    @ObservationIgnored let listedAtLaunch: Task<Set<URL>, Never>
    /// The folder of new sessions when the user chose none (decision 0027). Nil: no start
    /// window (tests).
    @ObservationIgnored let defaultFolder: URL?
    /// The start window while it shows (decision 0027). A close sets it to nil.
    @ObservationIgnored private(set) var start: StartWindow?
    /// True from the Quit decision until a cancel: no start window shows (decision 0027), each
    /// agent edit is refused (decision 0046), and no take starts (decision 0082).
    @ObservationIgnored private(set) var terminating = false
    /// Sets the Dock badge (decision 0050). Tests give their own.
    @ObservationIgnored var dockBadge: @MainActor (String?) -> Void = { NSApp.dockTile.badgeLabel = $0 }
    /// The socket of the agent server. Tests give a short path of their own.
    @ObservationIgnored let agentSocket: URL
    /// The folder of the journal (decision 0059). Tests give a temporary folder.
    @ObservationIgnored let logFolder: URL
    /// The environment that sets the `audio-output` line of the journal. Tests give their own.
    @ObservationIgnored let audioEnvironment: [String: String]
    /// The journal of this launch: `applicationWillFinishLaunching` starts it, and each studio of
    /// the app gets it.
    @ObservationIgnored private(set) var log = DiagnosticLog.disabled
    /// Starts the hang watchdog after the journal. Off in tests: a test that calls
    /// `applicationWillFinishLaunching` starts no timer on the main queue of the test process.
    @ObservationIgnored let watchesHangs: Bool
    @ObservationIgnored private var watchdog: HangWatchdog?
    /// The windows and the collect of Report a Problem. Tests give their own.
    @ObservationIgnored var panels = ReportPanels()
    /// The template copies that no studio holds yet: a take start in any window ends them (decision 0079).
    @ObservationIgnored let copyJobs = CopyJobs()
    /// The copy writers of every window and take that have not ended: Quit asks while one writes (decision 0082).
    @ObservationIgnored let secondCopyWriters = SecondCopyWriters()
    /// The device writers of every window and take that missed the stop limit: Quit names them (decision 0030).
    @ObservationIgnored let lateWriters = LateWriters()
    /// The sheets and the Trash call of Save as Template. Tests give their own.
    @ObservationIgnored var templatePanels = TemplatePanels()
    @ObservationIgnored var presetPanels = PresetPanels()
    /// The notice after an unclean end of the earlier launch (decision 0059).
    var uncleanNotice = UncleanNotice(previousEndedUnclean: false)
    /// True after the first window show or report read the end of the earlier journal. The
    /// journal queue checks that end after the launch, so the launch never waits for it.
    @ObservationIgnored var noticeRead = false
    /// The agent server (decision 0046). The Settings switch starts and stops it. Its first use
    /// comes after `applicationWillFinishLaunching`, so it gets the started log.
    @ObservationIgnored private(set) lazy var agents = AgentServer(socket: agentSocket, log: log) { [weak self] in
        self?.agentTargets() ?? []
    }
    /// Tests replace the Quit question (message, button, true after a failed save; true for the button)
    /// and the answer to `.terminateLater`, so no alert shows and the test process does not quit.
    @ObservationIgnored var confirmQuit: @MainActor (String, String, Bool) -> Bool = { message, button, unsaved in
        quitQuestion(message, button: button, unsaved: unsaved).runModal() == .alertFirstButtonReturn
    }
    /// Tests replace the Quit question of a second copy that still writes (true for Wait).
    @ObservationIgnored var confirmWaitForCopy: @MainActor () -> Bool = {
        copyQuestion().runModal() == .alertFirstButtonReturn
    }
    /// The longest wait of Quit for a copy after Wait, and for the Favorites edits. Tests give their own.
    @ObservationIgnored var copyWaitLimit = Duration.seconds(10)
    @ObservationIgnored var replyToTerminate: @MainActor (Bool) -> Void = {
        NSApp.reply(toApplicationShouldTerminate: $0)
    }
    /// The open events whose windows are not in the registry yet. The launch shows the start
    /// window only when none waits.
    @ObservationIgnored private var openEvents = 0
    /// The J and L hold of the key monitor (decision 0016).
    @ObservationIgnored private var hold = ShuttleHold<Studio>()
    @ObservationIgnored private var keyMonitor: Any?
    /// Shows files in Finder. Tests give their own.
    @ObservationIgnored var reveal: ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    /// Opens a file in its default app. Tests give their own.
    @ObservationIgnored var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// The first free name of a new session, "Episode 2" for 2. Tests give their own: in the test
    /// process, `L10n` gives the key.
    @ObservationIgnored var nameFormat: @Sendable (Int) -> String = { L10n.startNameDefault.format($0) }
    /// The file checks of the start window, off the main actor. Tests give their own.
    @ObservationIgnored var exists: @Sendable (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    /// The check of the second-copy folder in Settings, off the main actor: a plain file is no folder,
    /// as in the CLI. Tests give their own.
    @ObservationIgnored var isFolder: @Sendable (URL) -> Bool = {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
    /// The folder panel of Change…, as a sheet of the start window, and the answer. Tests give
    /// their own.
    @ObservationIgnored var chooseFolder: (NSWindow, @escaping @MainActor (URL?) -> Void) -> Void = { window, done in
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L10n.startFolderChoose.text
        panel.beginSheetModal(for: window) { done($0 == .OK ? panel.url : nil) }
    }
    /// The folder panel of Second Copy in Settings, and the answer. Tests give their own.
    @ObservationIgnored var chooseSecondCopy: (@escaping @MainActor (URL?) -> Void) -> Void = { done in
        let panel = AppDelegate.secondCopyPanel()
        panel.begin { done($0 == .OK ? panel.url : nil) }
    }
    /// The alert of a failed Create. Tests give their own: `runModal()` blocks.
    @ObservationIgnored var showError: @MainActor (StudioError) -> Void = { error in
        let alert = NSAlert()
        alert.messageText = L10n.message(for: error)
        alert.runModal()
    }
    /// The open panel of File > Import Audio… as a sheet of a window: one file of `importTypes`.
    /// Tests give their own.
    @ObservationIgnored var chooseImport: (NSWindow, @escaping @MainActor (URL?) -> Void) -> Void = { window, done in
        let panel = NSOpenPanel()
        panel.allowedContentTypes = AppDelegate.importTypes
        panel.beginSheetModal(for: window) { done($0 == .OK ? panel.url : nil) }
    }
    /// The save panel of Export as a sheet of a window: the name, the session rate, the settings of the
    /// pop-ups, the note of unheard tracks, Save as Preset, and the answer. Tests give their own.
    @ObservationIgnored var chooseExport: ExportChoice = {
        ExportPanel.begin(for: $0, name: $1, sessionRate: $2, settings: $3, note: $4, savePreset: $5, done: $6)
    }
    /// The save panel of Export Stems as a sheet of a window: the folder name, the session rate, the
    /// settings of the pop-ups, the message, and the answer. Tests give their own.
    @ObservationIgnored var chooseStemsExport:
        (NSWindow, String, Int, StemSettings, String, @escaping @MainActor (StemsTarget?) -> Void) -> Void = {
            ExportPanel.beginStems(for: $0, name: $1, sessionRate: $2, settings: $3, message: $4, done: $5)
        }
    /// The save panel of Export Chapters as a sheet of a window: the name, the message, and the
    /// answer. Tests give their own.
    @ObservationIgnored var chooseChaptersExport:
        (NSWindow, String, String?, @escaping @MainActor (ChaptersTarget?) -> Void) -> Void = {
            ExportPanel.beginChapters(for: $0, name: $1, message: $2, done: $3)
        }
    /// The save panel of Export Transcript as a sheet of a window: the name, the transcripts of
    /// the session, and the answer. Tests give their own.
    @ObservationIgnored var chooseTranscriptExport:
        (NSWindow, String, [(id: TranscriptID, name: String)], @escaping @MainActor (TranscriptTarget?) -> Void)
            -> Void = { ExportPanel.beginTranscript(for: $0, name: $1, transcripts: $2, done: $3) }

    /// The app: the list of active recordings and the peak cache in the folders of its bundle ID.
    override convenience init() {
        let folders = Self.folders(
            bundleID: Bundle.main.bundleIdentifier, support: .applicationSupportDirectory, caches: .cachesDirectory)
        self.init(
            recordings: ActiveRecordings(file: folders.recordings), peakCache: folders.peakCache, defaults: .standard,
            defaultFolder: FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
                .appending(path: "Dirigible", directoryHint: .isDirectory), watchesHangs: true,
            favorites: Favorites.package(environment: ProcessInfo.processInfo.environment))
    }

    init(
        recordings: ActiveRecordings?, peakCache: URL? = nil, defaults: UserDefaults? = nil, defaultFolder: URL? = nil,
        agentSocket: URL = agentSocketPath(), logFolder: URL = DiagnosticLog.folder(), watchesHangs: Bool = false,
        audioEnvironment: [String: String] = ProcessInfo.processInfo.environment, favorites: URL? = nil
    ) {
        self.favorites = FavoritesModel(store: favorites)
        self.audioEnvironment = audioEnvironment
        self.recordings = recordings
        self.watchesHangs = watchesHangs
        self.agentSocket = agentSocket
        self.logFolder = logFolder
        self.defaultFolder = defaultFolder
        self.peakCache = peakCache
        self.defaults = defaults
        snaps = defaults?.object(forKey: Self.snapKey) as? Bool ?? true
        showsGrid = defaults?.object(forKey: Self.gridKey) as? Bool ?? false
        dragMode = defaults?.string(forKey: Self.dragModeKey).flatMap(DragMode.init(rawValue:)) ?? .overwrite
        waveformRangeDefault = WaveformRange(stored: defaults?.object(forKey: Self.waveformRangeKey))
        indexColumns = IndexColumns(stored: defaults?.object(forKey: Self.indexColumnsKey))
        lastSpeed = Self.lastSpeed(stored: defaults?.object(forKey: Self.speedKey))
        secondCopyFolder = Self.secondCopyFolder(stored: defaults?.object(forKey: Self.secondCopyKey))
        // Only absolute paths, as for the folder preference. The hint reads no file.
        recent = (defaults?.stringArray(forKey: Self.recentKey) ?? []).filter { $0.hasPrefix("/") }.map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
        if let peakCache {
            // A cache file that no pass used for 90 days goes (decision 0017).
            Task.detached(priority: .background) {
                PeakFile.prune(peakCache, before: .now.addingTimeInterval(-PeakFile.unusedLimit))
            }
        }
        listedAtLaunch = Task.detached {
            Set(
                (recordings?.packages() ?? []).map(packageIdentity).filter {
                    FileManager.default.fileExists(atPath: $0.path)
                })
        }
    }

    /// Brings the window of the package to the front, or makes one. The identity reads the file
    /// system (symbolic links), so it resolves off the main actor. `created` is the studio of
    /// New Session, which is open already.
    @discardableResult func open(_ url: URL, created: Studio? = nil) async -> SessionWindow {
        let key: URL
        if let created { key = created.url } else { key = await identity(of: url) }
        // Before the early return: an open of an open session closes it too (plan gate, item 6).
        start?.close()
        if let existing = windows[key] {
            existing.bringToFront()
            return existing
        }
        let window = SessionWindow(url: key, recordings: recordings, app: self)
        // Before the open, so a Quit sees the window.
        windows[key] = window
        window.show()
        if let created {
            window.adopt(created)
        } else {
            let listed = listedAtLaunch
            Task { window.open(recovering: await listed.value.contains(key)) }
        }
        // The Dock menu and Apple menu > Recent Items read the system list.
        NSDocumentController.shared.noteNewRecentDocumentURL(key)
        // By path: two URLs of one package can differ in the trailing slash.
        recent = Array(([key] + recent.filter { $0.path != key.path }).prefix(Self.recentLimit))
        defaults?.set(recent.map(\.path), forKey: Self.recentKey)
        return window
    }

    /// A write found the package of `window` moved on its volume. The entry of another window
    /// stays: its key can be stale until its next write (decision 0014). Then `window` keeps
    /// its old key, and both windows stay in the registry. The recent list gets the new path in
    /// place of the old path (code gate 1, item 2).
    func rekey(_ window: SessionWindow, to new: URL) {
        guard windows[new] == nil, let old = windows.first(where: { $0.value === window })?.key else { return }
        windows[old] = nil
        windows[new] = window
        NSDocumentController.shared.noteNewRecentDocumentURL(new)
        // By path, as in `open`. A stale row at the new path goes, so no path shows two times.
        recent = recent.filter { $0.path != new.path }.map { $0.path == old.path ? new : $0 }
        defaults?.set(recent.map(\.path), forKey: Self.recentKey)
    }

    /// By identity: a move can change the key.
    func forget(_ closed: SessionWindow) {
        windows = windows.filter { $0.value !== closed }
        if key === closed { key = nil }
        if windows.isEmpty { showStart() }
    }

    /// Drops the auto-repeat of J, L, and Space, and pauses at the key-up of a hold (probe H1). The
    /// release calls the pause directly, with no key forward (plan gate 2 item 6), on the Studio
    /// of the key-down, also when the key window changed during the hold.
    private func watchKeys() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            let target = takesTransportKeys(NSApp.keyWindow) ? key?.studio : nil
            switch hold.handle(event, target: target) {
            case .drop: return nil
            case .release(let studio): Task { await studio.perform(.pause) }
            case .pass: break
            }
            return event
        }
    }

    // MARK: Start window

    /// The one path of every trigger (decision 0027), also Window > Start Window with a session
    /// window open: a new window when none shows, else the open one to the front. A `focus` moves
    /// the focus there, and a later result keeps it.
    func showStart(focus: StartField? = nil) {
        guard let defaultFolder, !terminating else { return }
        if start == nil { start = StartWindow(app: self, folder: sessionFolder ?? defaultFolder) }
        if let focus { start?.model.pin(focus) }
        start?.model.loadRows()
        start?.show()
    }

    /// The folder of new sessions that the user chose (Change…), only as an absolute path
    /// (plan gate, item 5). The key never changes its meaning or its type (decision 0027).
    private var sessionFolder: URL? {
        guard let path = defaults?.string(forKey: Self.folderKey), path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// The `windowWillClose(_:)` of the start window.
    func startDidClose() {
        noticeWindowClosed(start?.window)
        start = nil
    }

    // MARK: NSApplicationDelegate

    func application(_ application: NSApplication, open urls: [URL]) {
        openEvents += 1
        Task {
            for url in urls { await open(url) }
            openEvents -= 1
        }
    }

    /// Before the open events of the launch and their recovery (decision 0059).
    func applicationWillFinishLaunching(_ notification: Notification) {
        let facts = Self.buildFacts
        log = DiagnosticLog.start(.app, folder: logFolder, version: facts.version, commit: facts.commit)
        log.noteAudioOutput(environment: audioEnvironment)
        if watchesHangs { watchdog = HangWatchdog.start(log: log) }
        Task { await favorites.reload() }
    }

    /// Open events come before this call (probe P7).
    func applicationDidFinishLaunching(_ notification: Notification) {
        watchKeys()
        watchNotices()
        startAgentsIfOn()
        Task { await openAtLaunch() }
    }

    /// The packages of the list open; with no window and no open event that waits, the start
    /// window shows.
    func openAtLaunch() async {
        for url in await listedAtLaunch.value.sorted(by: { $0.path < $1.path }) { await open(url) }
        if windows.isEmpty && openEvents == 0 { showStart() }
    }

    /// A Dock click.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if windows.isEmpty { showStart() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Marks the Quit decision (`terminating` is true until `cancelQuit`).
    func beginQuit() { terminating = true }

    /// Ends `terminating` after a Quit that a question, a refused draft, or a failed save cancelled.
    func cancelQuit() { terminating = false }

    /// Only a Quit that goes on comes here, so a cancelled Quit writes no `app quit` line.
    /// The watchdog stops first, so no `hang` line comes after `app quit`.
    func applicationWillTerminate(_ notification: Notification) {
        watchdog?.stop()
        log.quit()
    }
}
