import DirigibleAudio
import SwiftUI

/// The key of each menu item outside the timeline tables (F16). The menus use these values, and
/// `EditKeyTests` checks that no two items of the app share a key and modifiers.
enum MenuKeys {
    static let newSession = KeyboardShortcut("n")
    static let open = KeyboardShortcut("o")
    /// Window > Start Window, as Xcode has Window > Welcome to Xcode (decision 0027).
    static let startWindow = KeyboardShortcut("1", modifiers: [.command, .shift])
    static let addTrack = KeyboardShortcut("n", modifiers: [.command, .option])
    static let record = KeyboardShortcut("r")
    /// Record > Record with Pre-roll (decision 0070): a plain key, so a focused text field gets it first.
    static let preRoll = KeyboardShortcut("p", modifiers: [])
    static let stop = KeyboardShortcut(".")
    static let monitor = KeyboardShortcut("m", modifiers: [.command, .shift])
    /// Track > Monitor Track (record monitor run 1b). A text field has no Control-Command-M, so the
    /// track name field keeps its keys.
    static let monitorTrack = KeyboardShortcut("m", modifiers: [.command, .control])
    static let retry = KeyboardShortcut("r", modifiers: [.command, .option])
    static let play = KeyboardShortcut(.space, modifiers: [])
    static let stopAndReturn = KeyboardShortcut(.space, modifiers: .shift)
    static let reverse = KeyboardShortcut("j", modifiers: [])
    static let pause = KeyboardShortcut("k", modifiers: [])
    static let forward = KeyboardShortcut("l", modifiers: [])
    static let slowReverse = KeyboardShortcut("j", modifiers: .shift)
    static let slowForward = KeyboardShortcut("l", modifiers: .shift)
    static let start = KeyboardShortcut(.home, modifiers: [])
    static let end = KeyboardShortcut(.end, modifiers: [])
    static let previousClip = KeyboardShortcut(.leftArrow, modifiers: .shift)
    static let nextClip = KeyboardShortcut(.rightArrow, modifiers: .shift)
    /// Transport > Go to Take Time... (decision 0061). It has Command, so it can be off, and the J
    /// shuttle skips it.
    static let takeTime = KeyboardShortcut("j")
    /// Command-= runs Zoom In (U1). The window takes it, not a menu item (`UndoRoutingWindow`).
    static let zoomInEquals = KeyboardShortcut("=")
    /// View > Show Loudness Meter, as the Audio Meters of Final Cut Pro (decision 0033).
    static let loudnessMeter = KeyboardShortcut("8", modifiers: [.command, .shift])
    /// View > Show Inspector, as the inspector of Final Cut Pro and Xcode (run 11b-2).
    static let inspector = KeyboardShortcut("i", modifiers: [.command, .option])
    /// View > Show Session Index, the leading pane of the index list.
    static let showIndex = KeyboardShortcut("2", modifiers: [.command, .shift])
    /// Edit > Find in Session Index: shows the pane and focuses its search field.
    static let findInIndex = KeyboardShortcut("f", modifiers: [.command, .shift])
    /// The find field of the Transcript tab. The window takes it, only with the focus in that tab
    /// (`UndoRoutingWindow`). It is not in `all`: with the focus elsewhere, the key is Edit > Fade.
    static let findInTranscript = KeyboardShortcut("f")
    static let findNext = KeyboardShortcut("g")
    static let findPrevious = KeyboardShortcut("g", modifiers: [.command, .shift])
    /// View > Show Bins, the Bins segment of the leading pane (F22): the Clipboard key of Hindenburg.
    static let showBins = KeyboardShortcut("c", modifiers: [.command, .option])
    /// View > Show Transcript (landing 2 of the transcript run).
    static let transcript = KeyboardShortcut("t", modifiers: [.command, .shift])
    /// View > Snap (snap run): a plain key, so a focused text field gets it first.
    static let snap = KeyboardShortcut("n", modifiers: [])
    /// View > Grid (snap-to-grid run): Shift-G, so a focused text field types "G" first.
    static let grid = KeyboardShortcut("g", modifiers: .shift)
    /// Transport > Playback Speed (decision 0052): the Hindenburg keys. The items match the
    /// characters, so ">" and "<" are Shift-Period and Shift-Comma on a US keyboard and the key
    /// left of Z on a Spanish ISO keyboard. Plain keys, so a focused text field gets them first.
    static let variSpeed = KeyboardShortcut(".", modifiers: [])
    static let faster = KeyboardShortcut(">", modifiers: [])
    static let slower = KeyboardShortcut("<", modifiers: [])

    /// The keys of the items that macOS and SwiftUI add: Undo, Redo, Close, Quit, Hide, Hide
    /// Others, Minimize, Enter Full Screen, Show/Hide Toolbar (`ToolbarCommands`), and Settings.
    /// Then the keys that macOS takes before the app (U6): Accessibility Zoom (Option-Command-=,
    /// -minus, -8), the emoji viewer, Lock Screen, Look Up, the Control-Command copy and paste of the
    /// screenshot tools, and Mission Control and the Spaces (Control with the arrows).
    static let system =
        [
            KeyboardShortcut("z"), KeyboardShortcut("z", modifiers: [.command, .shift]), KeyboardShortcut("w"),
            KeyboardShortcut("q"), KeyboardShortcut("h"), KeyboardShortcut("h", modifiers: [.command, .option]),
            KeyboardShortcut("m"), KeyboardShortcut("f", modifiers: [.command, .control]),
            KeyboardShortcut("t", modifiers: [.command, .option]), KeyboardShortcut(","),
            KeyboardShortcut("=", modifiers: [.command, .option]),
            KeyboardShortcut("-", modifiers: [.command, .option]),
            KeyboardShortcut("8", modifiers: [.command, .option]),
            KeyboardShortcut(.space, modifiers: [.command, .control]),
            KeyboardShortcut("q", modifiers: [.command, .control]),
            KeyboardShortcut("d", modifiers: [.command, .control]),
            KeyboardShortcut("c", modifiers: [.command, .control]),
            KeyboardShortcut("v", modifiers: [.command, .control]),
        ]
        + [KeyEquivalent.leftArrow, .rightArrow, .upArrow, .downArrow].map { KeyboardShortcut($0, modifiers: .control) }

    static let all =
        [
            newSession, open, startWindow, addTrack, record, preRoll, stop, monitor, monitorTrack, retry, play,
            stopAndReturn,
            reverse, pause,
            forward, slowReverse, slowForward, start, end, previousClip, nextClip, takeTime, zoomInEquals,
            loudnessMeter, inspector, showIndex, findInIndex, findNext, findPrevious, showBins, transcript, snap,
            grid, variSpeed, faster, slower,
        ] + system
}

/// The plain-key items of the Transport menu (decision 0016), in groups. The menu is built from
/// this table, and a toolbar item of a transport command takes its title and key from it.
enum TransportMenu {
    struct Item {
        let title: L10n
        let command: TransportCommand
        let key: KeyboardShortcut
    }

    static let groups: [[Item]] = [
        [
            Item(title: .menuTransportPlay, command: .playStop, key: MenuKeys.play),
            Item(title: .menuTransportReturn, command: .stopAndReturn, key: MenuKeys.stopAndReturn),
        ],
        [
            Item(title: .menuTransportReverse, command: .reverse, key: MenuKeys.reverse),
            Item(title: .menuTransportPause, command: .pause, key: MenuKeys.pause),
            Item(title: .menuTransportForward, command: .forward, key: MenuKeys.forward),
            Item(title: .menuTransportSlowReverse, command: .slowReverse, key: MenuKeys.slowReverse),
            Item(title: .menuTransportSlowForward, command: .slowForward, key: MenuKeys.slowForward),
        ],
        [
            Item(title: .menuTransportStart, command: .seek(.start), key: MenuKeys.start),
            Item(title: .menuTransportEnd, command: .seek(.end), key: MenuKeys.end),
            Item(title: .menuTransportPrevious, command: .seek(.previousClip), key: MenuKeys.previousClip),
            Item(title: .menuTransportNext, command: .seek(.nextClip), key: MenuKeys.nextClip),
        ],
    ]
}

/// The plain-key items of Transport > Playback Speed (decision 0052). The submenu adds a radio
/// item for each speed.
enum SpeedMenu {
    struct Item {
        let title: L10n
        let change: SpeedChange
        let key: KeyboardShortcut
    }

    static let items = [
        Item(title: .menuTransportVariSpeed, change: .toggle, key: MenuKeys.variSpeed),
        Item(title: .menuTransportFaster, change: .faster, key: MenuKeys.faster),
        Item(title: .menuTransportSlower, change: .slower, key: MenuKeys.slower),
    ]
}
