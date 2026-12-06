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
        (.notAvailable, "Connect the disk of the second-copy folder, or choose the folder again in Settings."),
        (.full, "Free space on the second-copy disk."),
        (.writeFailed(5), "Check the second-copy disk in Disk Utility."),
        (.tooSlow, "Choose a folder on a faster disk in Settings."),
        (.unfinished, "Choose a folder on a faster disk in Settings."),
    ]

    @Test(arguments: causes)
    func aStoppedCopyShowsItsStepDuringTheTake(cause: SecondCopyCause, step: String) {
        #expect(live(.stopped(cause)) == "The second copy stopped. \(step)")
    }

    @Test(arguments: causes)
    func anIncompleteCopyShowsItsStepAfterTheTake(cause: SecondCopyCause, step: String) {
        #expect(rows(.incomplete(package, cause)) == ["The second copy of take 3 isn't complete. \(step)"])
        #expect(rows(.incomplete(nil, cause)) == ["The second copy of take 3 isn't complete. \(step)"])
    }

    /// Each status of `notAvailable` gets the step that is true for it: a disk that is away, a folder
    /// that moved, and a refused access all end with the folder chosen again.
    @Test(arguments: [ENOENT, ENXIO, ENODEV, EPERM, EACCES])
    func eachStatusOfNotAvailableShowsAStepThatFitsIt(status: Int32) {
        let line = live(.stopped(SecondCopyCause(status: status)))

        #expect(line?.contains("choose the folder again in Settings") == true, "\(String(describing: line))")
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
        #expect(lines.last == "The second copy of take 3 isn't complete. Free space on the second-copy disk.")
    }
}
