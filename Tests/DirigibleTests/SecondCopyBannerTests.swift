import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Criterion C11 (run 2026-12-05-second-disk-copy): a stopped second copy shows one line in the take banner
/// while the take records, and an incomplete copy shows one row after the stop. The text is the English
/// table, as the banner shows it.
struct SecondCopyBannerTests {
    private let table: [String: String]
    private let package = URL(filePath: "/Volumes/Backup/Show take 3.dirigible")

    init() throws { table = try stringsTable("en") }

    private func text(_ key: L10n) -> String { table[key.rawValue] ?? key.rawValue }

    private func live(_ state: SecondCopyState?) -> String? { state?.bannerLine(text: text) }

    private func rows(_ outcome: SecondCopyOutcome?) -> [String] {
        TakeResult(take: 3, end: .requested, gaps: [:], secondCopy: outcome)
            .bannerLines(name: { $0.rawValue }, text: text)
    }

    private static let causes: [(SecondCopyCause, String)] = [
        (.notAvailable, "the folder isn't available"),
        (.full, "the disk is full"),
        (.writeFailed(5), "the disk reported a write error"),
        (.tooSlow, "the disk is too slow"),
        (.unfinished, "the copy didn't finish in time"),
    ]

    @Test(arguments: causes)
    func aStoppedCopyShowsItsCauseDuringTheTake(cause: SecondCopyCause, words: String) {
        #expect(live(.stopped(cause)) == "The second copy stopped (\(words)). The take goes on.")
    }

    @Test(arguments: causes)
    func anIncompleteCopyShowsItsCauseAfterTheTake(cause: SecondCopyCause, words: String) {
        #expect(rows(.incomplete(package, cause)) == ["The second copy of take 3 isn't complete (\(words))."])
        #expect(rows(.incomplete(nil, cause)) == ["The second copy of take 3 isn't complete (\(words))."])
    }

    @Test func aRecordingCopyAndANilStateShowNoLine() {
        #expect(live(.recording) == nil)
        #expect(live(nil) == nil)
    }

    @Test func aCompleteCopyAndNoCopyShowNoRow() {
        #expect(rows(.complete(package)) == [])
        #expect(rows(nil) == [])
    }

    /// The copy row comes after the rows of the session take.
    @Test func theCopyRowIsTheLastRow() {
        let take = TakeResult(
            take: 3, end: .diskLow, gaps: ["t1": .deviceLost], droppedFrames: ["t1": 512], lateStarts: ["t2"],
            secondCopy: .incomplete(package, .full))
        let lines = take.bannerLines(name: { $0.rawValue }, text: text)

        #expect(lines.count == 5, "\(lines)")
        #expect(lines.last == "The second copy of take 3 isn't complete (the disk is full).")
    }
}
