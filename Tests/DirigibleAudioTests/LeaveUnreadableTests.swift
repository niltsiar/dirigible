import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The leave mode of decision 0021 (criteria 6, 14 to 16): a take that an unreadable segment keeps
/// pending ends without that segment only when the user asks for it. The segment stays unplaced,
/// and a placement puts it at its recorded time when it reads again.
///
/// Fixture, made off the main actor: a pending two-arm take 1 (playhead 96,000, first frame 10 ms
/// after the take start, latency 48) with a closed 2.0 s segment on each arm. Each test restores
/// the file modes in a `defer`, so `TemporaryFolder` can remove the files.
struct LeaveUnreadableTests {
    let package: TakePackage
    static let segment = SegmentName(stem: "take1-1-1")!

    init() throws { package = try .twoTracks() }

    func file(_ name: String) -> URL { package.capture.appending(path: name) }

    // MARK: Criterion 15

    enum Unreadable: String, CaseIterable, CustomTestStringConvertible {
        case caf, sidecar
        var testDescription: String { rawValue }
    }

    // MARK: Criterion 6

    /// The segment that the leave mode left unplaced, readable again, goes to the clip that a
    /// strict finalize of the same package gives (`PlaceSegmentTests.recorded`).
    @Test(arguments: Unreadable.allCases)
    @MainActor func aSegmentLeftUnreadableIsPlacedAtItsRecordedTime(unreadable: Unreadable) async throws {
        let path = file("take1-1-1.\(unreadable.rawValue)")
        chmod(path.path, 0o000)
        defer { chmod(path.path, 0o644) }
        let studio = try await Studio.open(package.url)
        try await studio.retryFinalize(leavingUnreadable: true)
        try #require(studio.unplacedSegments == [Self.segment])
        chmod(path.path, 0o644)

        _ = try await studio.place(Self.segment)

        #expect(studio.session.track("t1")?.clips.map { $0 } == [PlaceSegmentTests.recorded])
        #expect(studio.unplacedSegments == [])
    }
}
