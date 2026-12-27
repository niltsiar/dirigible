import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleMCP

/// The argument rules and the texts of `silences`, `nearest_pause`, and `meter` (decision 0062).
/// The package of `LivePackage.addTone` has the 3 s tone clip `c1` on the mono track `t1`, so its
/// session end is frame 144,000.
struct ReadWorkTests {
    static let refusal =
        "file tone \"tone.wav\" is missing; its clips would read as silence, so the read gives no silence or "
        + "pause. Restore the file, or read a range or tracks without it."

    static func silences(from: Int = 0, to: Int? = nil, tracks: [String] = []) throws -> ReadWork {
        try ReadWork.silences(from: from, to: to, tracks: tracks, threshold: nil, minLength: nil).get()
    }

    static func pause(at: Int) throws -> ReadWork {
        try ReadWork.nearestPause(at: at, window: nil, tracks: [], threshold: nil, minLength: nil).get()
    }

    static func meter(from: Int = 0, to: Int? = nil, step: Int? = nil) throws -> ReadWork {
        try ReadWork.meter(from: from, to: to, tracks: [], step: step).get()
    }

    /// The tone package, with its WAV removed when `missing`.
    static func tone(missing: Bool = false) throws -> (LivePackage, Session) {
        let package = try LivePackage()
        try package.addTone()
        if missing { try FileManager.default.removeItem(at: package.url.appending(path: "Clips/tone.wav")) }
        return (package, try Session(contentsOf: package.url))
    }

    /// The scan reads at most 60 s past each edge of the range, and a silence that goes on past
    /// that limit stops there with a warning line. The progress counts the frames past the edges.
    /// The tone plays at 0 to 3 s and at 200 to 203 s, so a read of 100 s to 101 s reads 40 s to 161 s.
    @Test func aSilencePastTheReadLimitStopsThere() throws {
        var (package, session) = try Self.tone()
        try session.place(Clip(id: "c2", file: "tone", start: 9_600_000, offset: 0, length: 144_000), on: "t1")
        func warnings(_ frames: [Int]) -> [String] {
            frames.map {
                "Warning: a silence can go on beyond frame \($0), the read limit 60 s outside the range; its line "
                    + "stops there."
            }
        }
        let progress = Progress()
        let silences = try Self.silences(from: 4_800_000, to: 4_848_000)
            .read(session, package: package.url, progress: progress.add)
        #expect(
            silences == ReadOutput(stdout: ["1920000\t7728000"], stderr: warnings([1_920_000, 7_728_000])),
            "\(silences)")
        let values = progress.values
        #expect(values.count == 121 && values.last == 1 && values == values.sorted(), "\(values.count): \(values)")
        // The asked range of the pause is 4 728 000 ..< 4 920 000.
        let pause = try Self.pause(at: 4_824_000).read(session, package: package.url)
        #expect(
            pause
                == ReadOutput(stdout: ["pause\t1848000\t7800000\t4824000"], stderr: warnings([1_848_000, 7_800_000])),
            "\(pause)")
    }
}

/// The progress values of a read, from any thread.
private struct Progress {
    private let list = OSAllocatedUnfairLock(initialState: [Double]())
    var values: [Double] { list.withLock { $0 } }
    func add(_ value: Double) { list.withLock { $0.append(value) } }
}

extension Result where Failure == ToolError {
    /// The text of a refused parse, or nil.
    fileprivate var refusal: String? {
        guard case .failure(let error) = self else { return nil }
        return error.message
    }
}
