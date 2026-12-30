import AppKit
import DirigibleAudio
import DirigibleCore
import TestSupport
import Testing

@testable import DirigibleApp

/// One gate for each pause after a letter.
@MainActor private final class Pauses {
    var gates: [AsyncGate] = []

    func wait() async {
        let gate = AsyncGate()
        gates.append(gate)
        await gate.wait()
    }
}

/// VoiceOver in the search of the Transcript tab.
extension TranscriptFindTests {
    @Test func voiceOverSaysTheCountAfterAPauseAndTheMatchOfAStep() async throws {
        let (model, _, window, _) = try await open()
        let find = model.transcriptFind
        #expect(find.field?.accessibilityLabel() == L10n.transcriptFindLabel.text)
        var said: [String] = []
        let pauses = Pauses()
        find.announce = { said.append($0) }
        find.typingPause = { await pauses.wait() }

        await self.find("wor", model, window)
        press("d", 2, in: window)
        await until("each result has its pause") { pauses.gates.count == 2 }
        #expect(said.isEmpty, "a letter spoke before the pause: \(said)")
        for gate in pauses.gates { gate.open() }
        await until("VoiceOver says the count") { !said.isEmpty }
        await runLoopPass()
        #expect(said == [L10n.transcriptFindCount.text], "one count for all letters")

        pressReturn(in: window)
        pressReturn(in: window)
        let place = L10n.transcriptFindPlace.text
        #expect(said.dropFirst() == ["Word, \(place)", "word,, \(place)"])
        await model.close()
    }
}
