import AppKit
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleApp

/// The off-main build of the pane text and its apply on the main actor (criterion P13).
extension TranscriptPaneTests {
    /// P13: the main actor applies an off-main build only while its revision is the newest one.
    /// An older build that ends before or after the newer build changes nothing.
    @Test func olderBuildIsDropped() async throws {
        let (model, studio, _, _) = try await open(try await package())
        let text = try #require(TranscriptTextView.scrollView().documentView as? TranscriptTextView)
        var cut = studio.session
        try cut.rippleDelete(288_000..<336_000, on: ["t1"], naming: [])
        #expect(text.begin(revision: 1))
        let older = await TranscriptTextView.build(studio.session, notices: [], revision: 1)
        #expect(text.begin(revision: 2))
        let newer = await TranscriptTextView.build(cut, notices: [], revision: 2)
        text.apply(older)
        #expect(text.replacements == 0 && text.string.isEmpty, "an older build that ends first is dropped")
        text.apply(newer)
        #expect(text.replacements == 1 && text.string.contains("Hello") && !text.string.contains("Second"))
        text.apply(older)
        #expect(text.replacements == 1 && !text.string.contains("Second"), "an older build that ends last is dropped")
        await model.close()
    }

    /// P13: at most one build runs, and the last build is of the newest revision. Revisions that
    /// arrive during a build start no build of their own; the build ends, its result is dropped,
    /// and one more build starts for the newest revision.
    @Test func revisionsDuringABuildGiveOneMoreBuild() async throws {
        let (model, studio, _, _) = try await open(try await package())
        let text = try #require(TranscriptTextView.scrollView().documentView as? TranscriptTextView)
        text.update(session: Session(sampleRate: 48_000), revision: 1)
        #expect(text.builds == 1)
        text.update(session: Session(sampleRate: 48_000), revision: 2)
        text.update(session: studio.session, revision: 3)
        text.update(session: studio.session, revision: 3)
        #expect(text.builds == 1, "no build starts while one runs")
        await until("the newest revision shows") { text.shownRevision == 3 }
        #expect(text.builds == 2, "the revisions 1 and 3 built")
        #expect(text.replacements == 1 && text.string.contains("Hello"), "the older result was dropped")
        #expect(text.builtRevision == 3)
        await model.close()
    }

    /// A correction edits the line of its word, not the whole text: the layout of the rest stays.
    @Test func aCorrectionEditsOnlyItsLine() async throws {
        let (model, studio, window, _) = try await open(try await package())
        model.showTranscript()
        let pane = try await waitForPane(window)
        let word = studio.session.words()[2].occurrence
        let edited = OSAllocatedUnfairLock(initialState: [String]())
        let token = NotificationCenter.default.addObserver(
            forName: NSTextStorage.didProcessEditingNotification, object: pane.textStorage, queue: nil
        ) { note in
            guard let storage = note.object as? NSTextStorage, storage.editedMask.contains(.editedCharacters) else {
                return
            }
            let text = (storage.string as NSString).substring(with: storage.editedRange)
            edited.withLock { $0.append(text) }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        try studio.edit(ripple: false) { s throws(SessionError) in
            _ = try s.correctWords([word], to: CorrectedText("Another"))
        }
        await until("the pane shows the correction") { pane.string.contains("Another") }

        #expect(edited.withLock { $0 } == ["Another part\n"])
        await model.close()
    }

    /// The part that changes gives the storage of a full build, for each step from one text to another.
    @Test func eachChangeGivesTheTextOfAFullBuild() async throws {
        let (model, studio, _, _) = try await open(try await package())
        let base = studio.session
        let words = base.words().map(\.occurrence)
        func changed(_ edit: (inout Session) throws -> Void) rethrows -> Session {
            var session = base
            try edit(&session)
            return session
        }
        let guest = try TranscriptSelectionTests.transcript([(1.1, 1.3, "there"), (6.1, 6.3, "yes")])
        func addGuest(_ session: inout Session) throws {
            try session.addFile(AudioFile(id: "f2", path: "f2.wav", layout: .mono, length: 960_000))
            try session.addTrack("t2", name: "Guest", layout: .mono)
            try session.place(Clip(id: "B", file: "f2", start: 0, offset: 0, length: 960_000), on: "t2")
            try session.importTranscript(guest, name: "Guest", track: "t2", at: 0)
        }
        let sessions = [
            base, Session(sampleRate: 48_000),
            try changed { _ = try $0.correctWords([words[0]], to: CorrectedText("Hello Hello")) },
            try changed { _ = try $0.correctWords([words[4]], to: CorrectedText("Host \u{00B7} 0:00:11")) },
            try changed { _ = try $0.correctWords([words[2]], to: CorrectedText("")) },
            // Without the first paragraph, the new text is the end of the old one.
            try changed { _ = try $0.correctWords([words[0], words[1]], to: CorrectedText("")) },
            try changed { try $0.rippleDelete(288_000..<336_000, on: ["t1"], naming: []) },
            try changed { try $0.rippleDelete(0..<96_000, on: ["t1"], naming: []) },
            try changed { try $0.renameTrack("t1", to: "Hello") },
            // The last line is "Guest · 0:00:06: yes" in two of them: words of the host, and a reply of the guest.
            try changed { _ = try $0.correctWords([words[4]], to: CorrectedText("Guest \u{00B7} 0:00:06: yes")) },
            try changed(addGuest),
            try changed {
                try addGuest(&$0)
                _ = try $0.correctWords([words[4]], to: CorrectedText(""))
            },
            // Without the words of the host around it, the reply "yes" gets a header and has no indent.
            try changed {
                try addGuest(&$0)
                _ = try $0.correctWords([words[2], words[3]], to: CorrectedText(""))
            },
        ]
        var built: [TranscriptTextView.Built] = []
        for notices in [[], ["Guest did not load."]] {
            for session in sessions {
                built.append(await TranscriptTextView.build(session, notices: notices, revision: built.count))
            }
        }
        var parts = 0
        for old in built {
            for new in built {
                guard let change = TranscriptTextView.Change(from: old.shown, to: new.shown) else { continue }
                parts += 1
                let text = NSMutableAttributedString(attributedString: old.attributed)
                text.replaceCharacters(in: change.old, with: new.attributed.attributedSubstring(from: change.new))
                #expect(text == new.attributed, "from \(old.revision) to \(new.revision)")
            }
        }
        #expect(parts == 2 * sessions.count * sessions.count, "a change of the notices is no part")
        await model.close()
    }
}
