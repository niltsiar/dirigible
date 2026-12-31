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

    /// One speech in two paragraphs: "omegazzz." ends the first one and "alphazzzz" starts the second one.
    static let longSpeech: [(Double, Double, String)] = (0..<80).map { index in
        let text =
            switch index {
            case 69: "omegazzz."
            case 70: "alphazzzz"
            default: index % 10 == 9 ? "abcdefgh." : "abcdefghi"
            }
        return (1 + Double(index) * 0.2, 1.2 + Double(index) * 0.2, text)
    }

    /// A match over two paragraphs of one speech has a header inside its range, and VoiceOver reads only the words.
    @Test func voiceOverReadsNoHeader() async throws {
        let (model, _, window, _) = try await open(Self.longSpeech)
        var said: [String] = []
        model.transcriptFind.announce = { said.append($0) }

        await find("omegazzz alphazzzz", model, window)
        pressReturn(in: window)

        #expect(model.transcriptFind.matches == [69..<71])
        let step = "omegazzz. alphazzzz, \(L10n.transcriptFindPlace.format(1, 1))"
        #expect(said.contains(step), "\(said)")
        await model.close()
    }
}
