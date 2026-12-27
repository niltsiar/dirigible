import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// C18: the keys of Roll Edit to Playhead (Shift-X), Slip Content Left (Shift-Option-Left), and
/// Slip Content Right (Shift-Option-Right) with and without a focused track name field. Close Gaps
/// has no key. Track t1 holds c1 at 0 ..< 48,000, c2 at 48,000 ..< 96,000, and c3 at 96,000 ..< 144,000, all touching.
@Suite(.serialized) @MainActor struct TimelineEditKeyTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func package() async throws -> URL {
        let url = try await timelinePackage(in: folder.url, tracks: 1, seconds: 3)
        var session = try Session(contentsOf: url)
        _ = try session.split("c1", at: 48_000, rightID: "c2")
        _ = try session.split("c2", at: 96_000, rightID: "c3")
        try session.write(to: url)
        return url
    }

    /// The key-down of each new key, as a keyboard sends it.
    func event(_ command: TimelineCommand, in window: NSWindow) throws -> NSEvent {
        let (characters, plain, flags, code): (String, String, NSEvent.ModifierFlags, UInt16) =
            switch command {
            case .rollToPlayhead: ("X", "x", .shift, 7)
            case .slipLeft: ("\u{F702}", "\u{F702}", [.shift, .option, .numericPad, .function], 123)
            default: ("\u{F703}", "\u{F703}", [.shift, .option, .numericPad, .function], 124)
            }
        return try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: plain, isARepeat: false,
                keyCode: code))
    }

    static let keyed: [TimelineCommand] = [.rollToPlayhead, .slipLeft, .slipRight]

    /// With the focus in a track name field, the field gets Shift-X as "X" and the two arrow keys as a
    /// selection of the word before the caret, and a key makes no edit and no undo entry. Control: a
    /// case with `forwardsKey` false rolls and slips while the user types.
    @Test func aFocusedFieldGetsEachNewKey() async throws {
        let (model, studio, window, _) = try await openLanes(app, try await package())
        await studio.perform(.seek(.frame(60_000)))
        model.timeline.selection = .range(Marks(tracks: ["t1"]))
        let editor = try await focusName(in: window)
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        let (session, revision) = (studio.session, studio.sessionRevision)

        let text = editor.string
        app.timeline(.rollToPlayhead, event: try event(.rollToPlayhead, in: window), in: window)
        #expect(editor.string == text + "X", "the field got the capital letter")
        for command in [TimelineCommand.slipLeft, .slipRight] {
            editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
            app.timeline(command, event: try event(command, in: window), in: window)
            let range = editor.selectedRange()
            if command == .slipLeft {
                #expect(range.length > 0, "Shift-Option-Left selected the word before the caret: \(range)")
            } else {
                #expect(range.length == 0, "Shift-Option-Right at the end of the text selects nothing: \(range)")
            }
        }

        #expect(studio.session == session && studio.sessionRevision == revision, "no key made an edit")
        #expect(Self.keyed.allSatisfy { $0.forwardsKey }, "each case forwards its key")
        #expect(
            [TimelineCommand.replace, .fill, .duplicate].allSatisfy { $0.forwardsKey },
            "Replace, Fill, and Duplicate forward their keys")
        await model.close()
    }

    /// With no field focused, each key runs its item.
    @Test func withNoFieldFocusedEachNewKeyReachesItsItem() async throws {
        let (model, studio, window, _) = try await openLanes(app, try await package())
        await studio.perform(.seek(.frame(60_000)))
        model.timeline.selection = .range(Marks(tracks: ["t1"]))

        app.timeline(.rollToPlayhead, event: try event(.rollToPlayhead, in: window), in: window)
        #expect(studio.session.clip("c1")?.clip.length == 60_000, "Shift-X rolled the join to the playhead")
        try studio.undo()

        model.timeline.selection = .clips(ClipSet("c2"))
        let offset = studio.session.clip("c2")?.clip.offset ?? 0
        app.timeline(.slipLeft, event: try event(.slipLeft, in: window), in: window)
        #expect(studio.session.clip("c2")?.clip.offset == offset + 480, "Shift-Option-Left slipped the content left")
        app.timeline(.slipRight, event: try event(.slipRight, in: window), in: window)
        #expect(studio.session.clip("c2")?.clip.offset == offset, "Shift-Option-Right slipped it back")
        await model.close()
    }
}
