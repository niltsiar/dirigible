import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

/// Each scan of a take file in a debleed analysis reads the cancel before each block (decision 0087
/// D12), criterion C6 of run 2026-12-23-release-9-hardening. The cancel comes at the third read.
struct DebleedCancelScanTests {
    typealias Level = DebleedLevelTests

    /// A block source that counts its reads.
    final class CountedSource: BleedBlockSource {
        let samples: BleedArraySource
        private(set) var reads = 0

        init(_ samples: [Float]) { self.samples = BleedArraySource(samples) }

        var frames: Int { samples.frames }

        func read(_ range: Range<Int>, into buffer: UnsafeMutableBufferPointer<Float>) {
            reads += 1
            samples.read(range, into: buffer)
        }
    }

    static var parameters: BleedCanceller.Parameters { BleedCanceller.Parameters(sampleRate: 8_000) }
    /// The frames of a copy block of the stitched files.
    static let block = 65_536

    static func scratch() throws -> URL {
        let folder = TestTemp.root.appending(path: "cancel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// The names of the files in `folder`.
    static func names(_ folder: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    /// The bytes of the file at `path`, or 0 with no file.
    static func bytes(_ path: String) -> Int {
        var status = stat()
        return stat(path, &status) == 0 ? Int(status.st_size) : 0
    }

    /// 20 s of noise at 8 kHz, all of it speech for the scan.
    static let noise = seededNoise(frames: 160_000, level: 0.3, seed: 7)

    /// C6 a: the speech scan alone, and as the first part of a drift pass.
    @Test func theSpeechScanStopsAtTheCancel() throws {
        let scratch = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let (alone, reference, mic) = (
            CountedSource(Self.noise), CountedSource(Self.noise), CountedSource(Self.noise)
        )
        var (calls, steps) = (0, 0)

        let speech = BleedCanceller.speechBlocks(alone, Self.parameters) {
            calls += 1
            return calls >= 3
        }
        _ = try BleedDrift.measure(
            mic: mic, reference: reference, parameters: Self.parameters, scratch: scratch,
            step: { _ in
                steps += 1
                return steps < 3
            })

        #expect(calls == 3 && alone.reads == 2 && speech.count == 2, "\(alone.reads) reads after \(calls) calls")
        #expect(steps == 3 && reference.reads == 2 && mic.reads == 0, "\(reference.reads) reads after \(steps) steps")
    }

    /// C6 b: the stitched reference, in the blocks of a pair and in the silence before a pair.
    @Test func theStitchedReferenceStopsAtTheCancel() throws {
        let frames = 10 * Self.block
        for first in [0, 8 * Self.block] {
            let scratch = try Self.scratch()
            defer { try? FileManager.default.removeItem(at: scratch) }
            let source = CountedSource([Float](repeating: 0, count: frames - first))
            let pair = DebleedReference.Pair(
                reference: "take1-2-1", span: first..<frames, outcome: .renders(lag: 0, drift: 0))
            var (calls, largest) = (0, 0)

            #expect(throws: ClipRenderError.cancelled, "a pair from \(first)") {
                _ = try DebleedReference.stitch(
                    [pair], sources: [0: source], frames: frames, scratch: scratch,
                    isCancelled: {
                        calls += 1
                        for name in Self.names(scratch) {
                            largest = max(largest, Self.bytes(scratch.appending(path: name).path))
                        }
                        return calls >= 3
                    })
            }

            #expect(calls == 3 && source.reads == (first == 0 ? 2 : 0), "\(source.reads) reads after \(calls) calls")
            #expect(largest <= 2 * Self.block * 4, "\(largest) bytes")
        }
    }

    /// C6 b: the stitched mic of a clip on a de-clip level.
    @Test func theStitchedMicStopsAtTheCancel() throws {
        let silence = [Float](repeating: 0, count: 10 * Self.block)
        let made = try Level.package([(silence, silence)])
        let package = made.package
        var session = made.fixture.session
        try Level.addDeclip("mic DC", offset: 0, silence, to: &session, in: package)
        try session.removeClips(["take1-1-1"])
        try session.place(
            Clip(id: "take1-1-1", file: "mic DC", start: 0, offset: 0, length: Frames(silence.count)), on: "mic")
        let runs = try session.clipRuns(of: ["take1-1-1"])
        let path = package.appending(path: "mic.f32").path
        var calls = 0

        #expect(throws: ClipRenderError.cancelled) {
            _ = try DebleedReference.stitchedMic(
                "take1-1-1", runs: runs, channel: 0, of: session, in: package, path: path,
                isCancelled: {
                    calls += 1
                    return calls >= 3
                })
        }

        #expect(calls == 3 && Self.bytes(path) <= 2 * Self.block * 4, "\(Self.bytes(path)) bytes after \(calls) calls")
    }

    /// C6 d: the speech scan of a drift pass gives `step` 0 for each block, so the progress moves only
    /// with the canceller pass, and no value falls.
    @Test func theSpeechScanReportsNoFrames() throws {
        let scratch = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let reference = CountedSource(Self.noise)
        var calls: [(frames: Int, reads: Int)] = []

        _ = try BleedDrift.measure(
            mic: BleedArraySource(Self.noise), reference: reference, parameters: Self.parameters, scratch: scratch,
            step: { frames in
                calls.append((frames, reference.reads))
                return true
            })

        let size = Self.parameters.blockSize
        let blocks = (Self.noise.count + size - 1) / size
        let scan = calls.filter { $0.reads < blocks }.map(\.frames)
        let rises = zip(calls, calls.dropFirst()).allSatisfy { $0.frames <= $1.frames }
        #expect(scan.count == blocks && scan.allSatisfy { $0 == 0 }, "\(scan.count) steps, to \(scan.max() ?? 0)")
        // The scan reads each block once, and the pass reads its first block before a value over 0.
        #expect(calls.first { $0.frames > 0 }?.reads == blocks + 1)
        #expect(rises, "a value falls")
    }

    /// C6 e: a cancel before the first snapshot of the lag loop, after the read of the middle one. The
    /// step cuts the snapshot file to 0 bytes, so a later read of it is a fault of the measure.
    @Test func theSnapshotLoopStopsAtTheCancel() throws {
        let scratch = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        var (ends, cut) = (0, 0)

        _ = try BleedDrift.measure(
            mic: BleedArraySource(Self.noise), reference: BleedArraySource(Self.noise), parameters: Self.parameters,
            scratch: scratch,
            step: { frames in
                guard frames == Self.noise.count else { return true }
                ends += 1
                for name in Self.names(scratch) {
                    let path = scratch.appending(path: name).path
                    if Self.bytes(path) > 0, truncate(path, 0) == 0 { cut += 1 }
                }
                return false
            })

        #expect(ends == 1 && cut == 1, "\(ends) steps at the end of the pass, \(cut) snapshot files")
    }

    /// C6, the analysis: a cancel at the start of the directions step ends in the speech scan of the
    /// stitched reference, so no direction starts.
    @Test func aCancelInTheLastScanStartsNoDirection() throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let resolved = try Level.request().resolved(["take1-1-1"], in: fixture.session, package: package)
        let debleed = try #require(resolved.treatment.debleed)
        let scratch = try makeDebleedScratch(in: package)
        let cancelled = OSAllocatedUnfairLock(initialState: false)

        #expect(throws: ClipRenderError.cancelled) {
            _ = try debleedAnalysis(
                ["take1-1-1"], debleed, of: fixture.session, in: package, scratch: scratch, progress: { _ in },
                stepped: { step in
                    guard step == .directions else { return }
                    cancelled.withLock { $0 = true }
                },
                isCancelled: { cancelled.withLock { $0 } })
        }

        let directions = Self.names(scratch).filter { $0.contains("-direction-") }
        #expect(cancelled.withLock { $0 } && directions.isEmpty, "\(directions)")
    }

    /// C6 b, the alignment: `align` reads the cancel once after each progress value, and `stitch` reads it
    /// with no new value. So a read past the count of the values is a read of `stitch`.
    @Test func theAlignmentGivesTheStitchItsCancel() throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let scratch = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        var (values, calls) = (0, 0)

        #expect(throws: ClipRenderError.cancelled) {
            _ = try fixture.resolve().align(
                fixture.session, map: fixture.map, clips: ["take1-1-1"], package: package, scratch: scratch,
                progress: { _ in values += 1 },
                isCancelled: {
                    calls += 1
                    return calls > values
                })
        }

        #expect(calls == values + 1, "the stitch read the cancel \(calls - values) times")
    }

    /// C6 b, the analysis: a cancel from the start of the stitched mic of a clip on a de-clip level, so no
    /// direction starts.
    @Test func aCancelInTheStitchedMicStartsNoDirection() throws {
        let made = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        var session = made.fixture.session
        try Level.addDeclip("mic DC", offset: 0, Level.bleed.mic, to: &session, in: made.package)
        try session.removeClips(["take1-1-1"])
        let length = Frames(Level.bleed.mic.count)
        try session.place(Clip(id: "take1-1-1", file: "mic DC", start: 0, offset: 0, length: length), on: "mic")
        let resolved = try Level.request().resolved(["take1-1-1"], in: session, package: made.package)
        let debleed = try #require(resolved.treatment.debleed)
        let scratch = try makeDebleedScratch(in: made.package)
        let mic = scratch.appending(path: "run-0-channel-0-mic.f32").path

        #expect(throws: ClipRenderError.cancelled) {
            _ = try debleedAnalysis(
                ["take1-1-1"], debleed, of: session, in: made.package, scratch: scratch, progress: { _ in },
                isCancelled: { FileManager.default.fileExists(atPath: mic) })
        }

        let directions = Self.names(scratch).filter { $0.contains("-direction-") }
        #expect(directions.isEmpty, "the directions made \(directions)")
    }
}
