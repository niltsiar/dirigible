import AVFoundation
import AppKit
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp

/// The English strings table, read once.
let englishStrings = Result { try stringsTable("en") }

/// The locale of the English (US) texts.
let usLocale = Locale(identifier: "en_US")

/// The English text of `key`, or the key when the table has no row for it.
func englishText(_ key: L10n) -> String { (try? englishStrings.get())?[key.rawValue] ?? key.rawValue }

/// The selection of the clips `ids`, or no selection with no ID.
func set(_ ids: ClipID...) -> Selection { ClipSet(Set(ids)).map { .clips($0) } ?? .none }

/// A titled 300 x 100 pt window of the class of a session window.
@MainActor func sessionWindow() -> UndoRoutingWindow {
    UndoRoutingWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered,
        defer: false)
}

/// Sends a mouse event at the document point (`x`, `y`) of `view` to its lanes.
@MainActor func laneMouse(
    _ type: NSEvent.EventType, _ x: Double, _ y: Double, in view: TimelineScrollView,
    flags: NSEvent.ModifierFlags = [], clicks: Int = 1
) throws {
    let event = try mouse(type, NSPoint(x: x, y: y), in: view, flags: flags, clicks: clicks)
    switch type {
    case .leftMouseDown: view.lanes.mouseDown(with: event)
    case .leftMouseDragged: view.lanes.mouseDragged(with: event)
    case .leftMouseUp: view.lanes.mouseUp(with: event)
    case .mouseMoved: view.lanes.mouseMoved(with: event)
    default: Issue.record("the lanes have no handler for the mouse event \(type.rawValue)")
    }
}

/// Writes `Voice.wav` in `folder`: `frames` frames of mono 48 kHz audio, silent with no `sample`.
func voiceFile(in folder: URL, frames: AVAudioFrameCount = 192_000, sample: ((Int) -> Float)? = nil) throws -> URL {
    let url = folder.appending(path: "Voice.wav")
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    buffer.frameLength = frames
    if let sample { for frame in 0..<Int(frames) { buffer.floatChannelData![0][frame] = sample(frame) } }
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    return url
}

/// A new, empty defaults suite. The caller removes it with `removePersistentDomain(forName: suite)`.
func temporaryDefaults(_ prefix: String) throws -> (defaults: UserDefaults, suite: String) {
    let suite = "\(prefix).\(UUID().uuidString)"
    return (try #require(UserDefaults(suiteName: suite)), suite)
}
