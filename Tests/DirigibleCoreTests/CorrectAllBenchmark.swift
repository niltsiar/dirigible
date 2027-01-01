import Foundation
import Testing

@testable import DirigibleCore

/// One correction of all places over the 27 000 words of `TranscriptSaveBenchmark`, with another count of words, in one
/// undo entry (`make bench FILTER=CorrectAllBenchmark`). With 100 places it takes 250 ms p90 or less with -O, the limit
/// of the main actor in decision 0063.
struct CorrectAllBenchmark {
    #if DEBUG
        static let budget = Duration.seconds(5)
    #else
        static let budget = Duration.milliseconds(250)
    #endif

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aHundredPlacesFitTheMainActorLimit() throws {
        let base = try TranscriptSaveBenchmark.session()
        let words = try #require(base.transcripts[TranscriptID(1)]?.words?["h"]?.all)
        let typed = try CorrectedText("Claude Code")
        var report: [String] = []
        for count in [10, 30, 100] {
            var session = base
            let named = words.enumerated().map { index, word in
                index % (words.count / count) == 7
                    ? Anchor(number: word.number, range: word.range, text: "cloud,") : word
            }
            session.setWords(named, file: "h", transcript: TranscriptID(1))
            var times: [Duration] = []
            for _ in 0..<10 {
                var history = History(session)
                let start = ContinuousClock.now
                let result = history.edit { $0.correctAll("cloud", to: typed) }
                times.append(ContinuousClock.now - start)
                #expect(result.corrected == count && result.staying.isEmpty)
                #expect(history.session.words().count == 27_000 + count)
            }
            let p90 = TranscriptSaveBenchmark.p90(times)
            report.append("\(count) places p90 \(p90)")
            if count == 100 { expectWithinBudget(p90, Self.budget, "100 places p90 \(p90)") }
        }
        print("bench report: CorrectAllBenchmark " + report.joined(separator: ", "))
    }
}
