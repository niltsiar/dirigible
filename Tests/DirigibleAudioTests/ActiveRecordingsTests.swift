import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The active-recordings hint of decision 0004 (criterion 7). Each test has its own list file in a
/// temporary folder, and the list starts with an entry of another package, which must stay.
@MainActor
struct ActiveRecordingsTests {
    let folder: TemporaryFolder
    let url: URL
    let list: ActiveRecordings
    let other = "/Volumes/Other/Other.dirigible"
    var entry: String { packageIdentity(url).path }
    let mic = usbMic

    /// Track `t1` on channel 1 of `mic`. The list file is in a folder that exists.
    init() throws {
        folder = try TemporaryFolder()
        url = try writeShow(in: folder)
        list = ActiveRecordings(file: folder.url.appending(path: "active-recordings.plist"))
        try seed([other])
    }

    /// Writes `paths` as the list file, the plist array of decision 0004.
    func seed(_ paths: [String]) throws {
        try PropertyListEncoder().encode(paths).write(to: list.file)
    }

    /// The listed paths, read off the main actor.
    func listed(_ list: ActiveRecordings? = nil) async -> [String] {
        let list = list ?? self.list
        return await Task.detached { list.packages().map(\.path) }.value
    }

    func studio(_ list: ActiveRecordings? = nil) async throws -> Studio {
        let studio = try await Studio.open(url, recordings: list ?? self.list)
        studio.environment = .test(TestHAL([mic]))
        return studio
    }

    @Test func aStopWhoseFinalizeFailsKeepsTheEntry() async throws {
        let studio = try await studio()
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        try FileManager.default.removeItem(at: url.appending(path: "Capture"))

        await #expect(throws: StudioError.finalize(.readFailed(file: "Capture", errno: ENOENT))) {
            try await studio.stopRecording()
        }

        #expect(await listed() == [other, entry])
    }

    @Test func aStartMakesTheListFolder() async throws {
        let list = ActiveRecordings(file: folder.url.appending(path: "Missing/Dirigible/active-recordings.plist"))
        let studio = try await studio(list)

        try await studio.startRecording(armed: ["t1"], playhead: 0)

        #expect(await listed(list) == [entry])
        try await studio.stopRecording()
    }

    // The file lock across processes (decision 0004, amended).

    /// Runs `set` of `package` (default: the test package) on a dispatch thread, so a waiting `set`
    /// holds no thread of the pool. The result is the time that `set` took, once it ended.
    func startSet(_ package: URL? = nil, active: Bool = true) -> OSAllocatedUnfairLock<Duration?> {
        let took = OSAllocatedUnfairLock<Duration?>(initialState: nil)
        let (list, package) = (list, package ?? packageIdentity(url))
        DispatchQueue.global().async {
            let start = ContinuousClock.now
            list.set(package, active: active)
            took.withLock { $0 = ContinuousClock.now - start }
        }
        return took
    }
}
