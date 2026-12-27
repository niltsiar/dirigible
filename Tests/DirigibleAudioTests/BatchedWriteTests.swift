import AudioToolbox
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

#if DEBUG
    /// The CAF appends of one writer (decision 0004): each drain writes the frames of each file with
    /// one append, and the files are the same as with one append for each record.
    @MainActor
    struct BatchedWriteTests {
        let folder: TemporaryFolder
        let log = ReportLog()
        let duo = duoInput

        init() throws { folder = try TemporaryFolder() }

        /// A started writer of arm 1 on channel 1 and arm 2 on channel 2 of `duo`, into `folder`.
        func writer(_ hal: TestHAL, drain: Duration, into folder: URL) -> DeviceWriter {
            let writer = DeviceWriter(
                device: duo, tracks: [(arm: 1, channels: .mono(1)), (arm: 2, channels: .mono(2))],
                files: TakeFiles(take: 1, folder: { folder }), hal: hal.hal, report: log.closure, drainInterval: drain,
                silenceLimit: noWatchdog, firstRecordLimit: noWatchdog)
            writer.start()
            return writer
        }

        /// Records of `seconds` from `clock` in `layout`: one buffer of 2 channels ([2]) or 2 mono
        /// buffers ([1, 1]). Record number `n`, counted by `next`, has the value n / 1000 on channel 1
        /// and -n / 1000 on channel 2, so a change of order shows in the samples.
        func run(_ clock: inout DeviceClock, _ seconds: Double, layout: [Int], next: inout Int) -> [InputRecord] {
            clock.run(seconds: seconds).map { record in
                var record = record
                let value = Self.value(record: next, arm: 1)
                next += 1
                let frames = record.frameCount
                record.buffers =
                    layout == [2]
                    ? [(0..<frames * 2).map { $0 % 2 == 0 ? value : -value }]
                    : [[Float](repeating: value, count: frames), [Float](repeating: -value, count: frames)]
                return record
            }
        }

        /// The sample value of record `record` for `arm`.
        static func value(record: Int, arm: Int) -> Float {
            let value = Float(record) / 1000
            return arm == 1 ? value : -value
        }

        func samples(_ stem: String, in folder: URL) throws -> [Float] {
            try readAudio(folder.appending(path: "\(stem).caf")).samples
        }

        /// The CAF and sidecar names in `folder`, sorted.
        func files(_ folder: URL) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .filter { $0.hasSuffix(".caf") || $0.hasSuffix(".sidecar") }.sorted()
        }

        /// 3 s of records in one drain (the finish runs it): each file gets an append for each
        /// second of frames, not one for each 10 ms record, and holds every frame.
        @Test func aDrainWritesOneAppendForEachFile() async throws {
            let hal = TestHAL([duo])
            let writer = writer(hal, drain: .seconds(60), into: folder.url)
            let input = SyntheticInput(hal, "duo")
            var clock = DeviceClock()
            var next = 0

            input.play(run(&clock, 3, layout: [2], next: &next), pace: .burst)
            await input.wait()
            await writer.finish()

            for arm in [1, 2] {
                let stats = try #require(writer.tracks.appendStats[arm], "arm \(arm) closed no segment")
                #expect(stats.count <= 4, "arm \(arm) has \(stats.count) appends")
                #expect(stats.largest <= 48_480, "arm \(arm) has an append of \(stats.largest) frames")
                #expect(try samples("take1-\(arm)-1", in: folder.url).count == 144_000)
            }
        }
    }
#endif
