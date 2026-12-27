import Foundation
import Testing
import os

@testable import DirigibleAudio

/// A loader that gives each catalog URL the bytes of a local file, in chunks of 1 MB, and counts
/// the bytes that it gave. It reads a chunk only when the store asks for one.
final class FileLoader: Sendable {
    private let files: [URL: URL]
    private let given = OSAllocatedUnfairLock(initialState: 0)

    init(_ files: [URL: URL]) { self.files = files }

    var bytesGiven: Int { given.withLock { $0 } }

    var load: WhisperModelStore.Loader {
        { url in
            guard let file = self.files[url], let handle = try? FileHandle(forReadingFrom: file) else {
                return AsyncThrowingStream { $0.finish(throwing: URLError(.fileDoesNotExist)) }
            }
            return AsyncThrowingStream {
                guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else {
                    try handle.close()
                    return nil
                }
                self.given.withLock { $0 += chunk.count }
                return chunk
            }
        }
    }
}

/// A loader that gives the first 1 MB of `bytes` and then holds until `release()` gives the rest or
/// `end()` ends the stream. It records the end of the stream, also an end by the store.
final class HeldLoader: Sendable {
    private let bytes: Data
    private let state = OSAllocatedUnfairLock<(AsyncThrowingStream<Data, any Error>.Continuation?, ended: Bool)>(
        initialState: (nil, false))

    init(_ bytes: Data) { self.bytes = bytes }

    var ended: Bool { state.withLock { $0.ended } }

    var load: WhisperModelStore.Loader {
        { _ in
            AsyncThrowingStream { continuation in
                continuation.onTermination = { _ in self.state.withLock { $0.ended = true } }
                continuation.yield(self.bytes.prefix(1 << 20))
                self.state.withLock { $0.0 = continuation }
            }
        }
    }

    func release() {
        guard let continuation = state.withLock({ $0.0 }) else { return }
        var offset = 1 << 20
        while offset < bytes.count {
            continuation.yield(bytes[offset..<min(offset + (1 << 20), bytes.count)])
            offset += 1 << 20
        }
        continuation.finish()
    }

    func end() { state.withLock { $0.0 }?.finish() }
}

func fileNames(_ folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
}

func fileSize(_ url: URL) -> Int? { try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize }

struct WhisperModelStoreTests {
    /// The file also stays out of the backup.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aGoodFileLandsAtItsCatalogName() async throws {
        let fixture = try WhisperFixture.model(.tinyQ51)
        let temporary = try TemporaryFolder()
        let folder = temporary.url.appending(path: "Models")
        let store = WhisperModelStore(folder: folder, load: FileLoader([WhisperModel.tinyQ51.url: fixture.url]).load)

        try await store.download(.tinyQ51, stop: { false })

        #expect(try fileNames(folder) == ["ggml-tiny-q5_1.bin"])
        #expect(WhisperModel.tinyQ51.checked(in: folder) != nil)
        let model = folder.appending(path: "ggml-tiny-q5_1.bin")
        #expect(try model.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    /// C21: only a timeout after 0 bytes is the no-data error with the host. A timeout after 1 byte
    /// and another error after 0 bytes keep the download error.
    @Test(
        .tags(.goodTest),
        arguments: [
            (0, URLError.Code.timedOut, TranscribeError.modelDownloadNoData(host: "huggingface.co")),
            (1, .timedOut, .modelDownload), (0, .notConnectedToInternet, .modelDownload),
        ])
    func aStreamThatTimesOutAfterNoByteGivesNoData(bytes: Int, code: URLError.Code, expected: TranscribeError)
        async throws
    {
        let folder = try TemporaryFolder()
        let store = WhisperModelStore(folder: folder.url) { _ in
            AsyncThrowingStream { continuation in
                if bytes > 0 { continuation.yield(Data(count: bytes)) }
                continuation.finish(throwing: URLError(code))
            }
        }
        var thrown: (any Error)?
        do { try await store.download(.base, stop: { false }) } catch { thrown = error }

        #expect(thrown.map { modelError($0, folder: folder.url) } == expected, "\(String(describing: thrown))")
        #expect(try fileNames(folder.url) == [])
    }

    @Test(.tags(.goodTest)) func aCancelAtHalfLeavesNoFile() async throws {
        let source = try TemporaryFolder()
        let bytes = source.url.appending(path: "zeros.bin")
        try Data(count: WhisperModel.tinyQ51.byteCount).write(to: bytes)
        let folder = try TemporaryFolder()
        let temporary = folder.url.appending(path: "ggml-tiny-q5_1.bin.download")
        let loader = FileLoader([WhisperModel.tinyQ51.url: bytes])
        let store = WhisperModelStore(folder: folder.url, load: loader.load)
        let sizeAtStop = OSAllocatedUnfairLock<Int?>(initialState: nil)

        await #expect(throws: WhisperModelStoreError.stopped) {
            try await store.download(.tinyQ51) {
                guard loader.bytesGiven >= WhisperModel.tinyQ51.byteCount / 2 else { return false }
                sizeAtStop.withLock { $0 = $0 ?? fileSize(temporary) }
                return true
            }
        }
        #expect(sizeAtStop.withLock { $0 } == 15 << 20, "15 chunks were on disk when the stop turned true")
        #expect(loader.bytesGiven == 16 << 20, "the store asked for no chunk after the stop")
        #expect(try fileNames(folder.url) == [])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aStalledLoaderShowsNoFinalName() async throws {
        let fixture = try WhisperFixture.model(.tinyQ51)
        let folder = try TemporaryFolder()
        let loader = HeldLoader(try Data(contentsOf: fixture.url))
        let store = WhisperModelStore(folder: folder.url, load: loader.load)
        let temporary = folder.url.appending(path: "ggml-tiny-q5_1.bin.download")

        let download = Task { try await store.download(.tinyQ51, stop: { false }) }
        await until("chunk 1 is on disk") { fileSize(temporary) == 1 << 20 }
        #expect(try fileNames(folder.url) == ["ggml-tiny-q5_1.bin.download"])
        loader.release()
        try await download.value

        #expect(try fileNames(folder.url) == ["ggml-tiny-q5_1.bin"])
    }

    @Test func aStopDuringAStallDeletesTheTemporaryFile() async throws {
        let folder = try TemporaryFolder()
        let loader = HeldLoader(Data(count: 2 << 20))
        let store = WhisperModelStore(folder: folder.url, load: loader.load)
        let temporary = folder.url.appending(path: "ggml-tiny-q5_1.bin.download")
        let stop = Flag()

        let download = Task { try await store.download(.tinyQ51, stop: { stop.value }) }
        await until("chunk 1 is on disk") { fileSize(temporary) == 1 << 20 }
        stop.set()
        let start = ContinuousClock.now
        // A store that ignores the stop while it waits for a chunk throws only when the stream ends.
        // The test ends the stream only at the hang bound, because the stop takes several pool turns.
        let bound = waitBound
        let endedByTest = Flag()
        let limit = Task {
            try await Task.sleep(for: bound)
            endedByTest.set()
            loader.end()
        }
        defer { limit.cancel() }
        let result = await download.result
        let elapsed = ContinuousClock.now - start

        #expect(
            !endedByTest.value, "the store threw before the test ended the stream (\(elapsed), hang bound \(bound))")
        #expect(throws: WhisperModelStoreError.stopped) { try result.get() }
        #expect(loader.ended, "the store ended the stream")
        #expect(try fileNames(folder.url) == [])
    }

    enum VADPlace: CaseIterable { case bundle, besideTheCLI, models, none }

    /// The VAD model is in the bundle resources, in `<executable folder>/../Resources` of the CLI
    /// that a link in `bin` starts (README), or in the model folder; with none of them, the error
    /// names the three paths.
    @Test(arguments: VADPlace.allCases) func theVADModelIsFoundInEachPlace(place: VADPlace) throws {
        let folder = try TemporaryFolder()
        let root = folder.url.resolvingSymlinksInPath()
        let bundle = root.appending(path: "Bundle/Resources")
        let helper = root.appending(path: "Dirigible.app/Contents/Helpers/dirigible")
        let executable = root.appending(path: "bin/dirigible")
        try FileManager.default.createDirectory(
            at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: helper)
        try FileManager.default.createDirectory(
            at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: executable, withDestinationURL: helper)
        let models = root.appending(path: "Models")
        let paths = [
            bundle.appending(path: vadFileName),
            root.appending(path: "Dirigible.app/Contents/Resources/\(vadFileName)"),
            models.appending(path: vadFileName),
        ]
        let index = VADPlace.allCases.firstIndex(of: place)!
        if index < paths.count {
            try FileManager.default.createDirectory(
                at: paths[index].deletingLastPathComponent(), withIntermediateDirectories: true)
            if place == .models {
                var changed = try Data(contentsOf: Self.bundledVAD)
                changed[0] ^= 0xFF
                try changed.write(to: paths[index])
                #expect(throws: TranscribeError.vadModelChecksum(file: paths[index].path)) {
                    try vadModel(resources: bundle, executable: executable, models: models)
                }
            }
            try (place == .models ? Data(contentsOf: Self.bundledVAD) : Data([1])).write(to: paths[index])
        }

        let found = Result { () throws(TranscribeError) in
            try vadModel(resources: bundle, executable: executable, models: models)
        }

        if index < paths.count {
            #expect(try found.get().path == paths[index].path)
        } else {
            #expect(throws: TranscribeError.vadModelMissing(tried: paths.map(\.path))) { try found.get() }
        }
    }

    /// The VAD model that `scripts/bundle.sh` copies to the app.
    static let bundledVAD = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../Support/Resources/\(vadFileName)").standardized
}
