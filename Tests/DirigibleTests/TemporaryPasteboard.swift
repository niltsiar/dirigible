import AppKit

/// A new pasteboard with its own name. The pasteboard server keeps a named pasteboard after the process
/// ends, so the deinit releases it.
final class TemporaryPasteboard {
    let board = NSPasteboard.withUniqueName()

    deinit { board.releaseGlobally() }
}
