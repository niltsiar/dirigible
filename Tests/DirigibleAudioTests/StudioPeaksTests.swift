import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A package with track `t1` on `mic` and clip `c1` of pool file `f1`: 600,000 frames of a 0.5
/// tone (3 compute blocks). The cache folder is next to the package. The package is written
/// off the main actor (learning 9a203ff).
final class PeakPackage: @unchecked Sendable {
    let package: MixPackage
    let cache: URL
    var url: URL { package.url }
    static let mic = usbMic

    init(files: [FileID] = ["f1"]) throws {
        package = try MixPackage()
        cache = package.folder.url.appending(path: "Peaks")
        let tone = sine(seconds: 12.5, rate: 48_000, frequency: 375)
        for file in files { try package.addFile(file, channels: [tone]) }
        try package.addTrack("t1", clip: "c1", file: files[0], start: 0, offset: 0, length: 600_000)
        try package.session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: "t1")
        try package.session.write(to: package.url)
    }

    static func make(files: [FileID] = ["f1"]) async throws -> PeakPackage {
        try await Task.detached { try PeakPackage(files: files) }.value
    }

    func wav(_ id: FileID) -> URL { url.appending(path: "Clips/\(id.rawValue).wav") }

    func cacheFiles() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: cache.path)) ?? [] }

    /// Opens a Studio with the cache folder (or none), the test HAL, and `hook` before each block.
    @MainActor
    func studio(
        at url: URL? = nil, cache: Bool = true, hook: @escaping @Sendable () async -> Void = {}
    ) async throws -> Studio {
        let studio = try await Studio.open(url ?? self.url, peakCache: cache ? self.cache : nil)
        studio.environment = .test(TestHAL([Self.mic]))
        studio.environment.beforePeakBlock = { _ in await hook() }
        return studio
    }
}

@MainActor
func peaksOf(_ studio: Studio, _ id: FileID) -> Peaks? {
    if case .ready(let peaks) = studio.peaks[id] { return peaks }
    return nil
}

/// Waits until the peaks of `id` are ready: the pass hops to the main actor at each file and
/// block, and the window tests of the suite hold the main actor.
@MainActor
func waitForPeaks(_ studio: Studio, _ id: FileID = "f1") async -> Peaks? {
    await until("the peaks of \(id) are not ready") { peaksOf(studio, id) != nil }
    return peaksOf(studio, id)
}

/// The Studio peak loader of decision 0017 (timeline-view criteria 3, 6, 7, 22, and 23). The
/// tests run one at a time: in parallel, their package writes slowed the timed tests of other suites.
@Suite(.serialized)
struct StudioPeaksTests {
    @Test @MainActor func aShortWavGivesItsRealFrames() async throws {
        let fixture = try await PeakPackage.make()
        let real = try fixture.package.truncate("f1", toBytes: 900_000)

        let peaks = try #require(await waitForPeaks(try await fixture.studio()))

        #expect(real > 0 && real < 600_000)
        #expect(peaks.frames == Frames(real))
    }

    /// Every write error of the cache has one result: the peaks stay in memory. The package does
    /// not change.
    @Test @MainActor func aCacheWriteErrorKeepsThePeaksInMemory() async throws {
        let fixture = try await PeakPackage.make()
        try FileManager.default.createDirectory(at: fixture.cache, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: fixture.cache.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fixture.cache.path) }
        let studio = try await fixture.studio()
        // The open adds the lock file; the pass has not run yet.
        let names = try FileManager.default.subpathsOfDirectory(atPath: fixture.url.path).sorted()
        let xml = try Data(contentsOf: fixture.url.appending(path: "session.xml"))

        #expect(await waitForPeaks(studio)?.frames == 600_000)
        #expect(fixture.cacheFiles() == [])
        #expect(try FileManager.default.subpathsOfDirectory(atPath: fixture.url.path).sorted() == names)
        #expect(try Data(contentsOf: fixture.url.appending(path: "session.xml")) == xml)
    }

    /// Plan gate 1: the main actor never reads a WAV. The `peakRead` step runs on the thread of
    /// each read: the file start (the open and the cache read) and each of the 3 block reads.
    @Test @MainActor func theComputeRunsOffTheMainThread() async throws {
        let fixture = try await PeakPackage.make()
        let (onMain, reads) = (StepCounter(), StepCounter())
        let studio = try await fixture.studio()
        studio.environment.peakRead = {
            _ = reads.next()
            if pthread_main_np() != 0 { _ = onMain.next() }
        }

        #expect(await waitForPeaks(studio) != nil)
        #expect(reads.calls == 4)
        #expect(onMain.calls == 0)
    }
}
