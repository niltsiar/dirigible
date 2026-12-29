import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A write error on one track (criterion 10): the track reopens after 1 s of device frames, and
/// the other track of the device records on. The fixture is in `DeviceEventTests`.
extension DeviceEventTests {
    /// A directory at the sidecar path of `t1` makes its first segment fail to open. Control:
    /// without it, `t1` has one clip from the take start.
    @Test(arguments: [false, true])
    func aTrackWithAWriteErrorReopensAfterOneSecond(blocked: Bool) async throws {
        let url = folder.url.appending(path: "Show.dirigible")
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.addTrack("t2", name: "Guest", layout: .mono)
        try session.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t1")
        try session.setRoute(Route.device(uid: "duo", channels: .mono(2)), track: "t2")
        try session.write(to: url)
        let studio = try await Studio.open(url)
        let hal = TestHAL([duo])
        studio.environment = .test(hal)
        let writers = try await studio.startTake(
            armed: ["t1", "t2"], devices: [duo], playhead: 0, hostTimeNanos: takeStart)
        // After the start, so the take number stays 1; before the first record, so the open fails.
        if blocked {
            try FileManager.default.createDirectory(
                at: url.appending(path: "Capture/take1-1-1.sidecar"), withIntermediateDirectories: true)
        }
        let input = SyntheticInput(hal, "duo")
        var clock = DeviceClock()

        input.play(run(&clock, 0.5, layout: [2]))
        await input.wait()
        if blocked {
            await until("t1 has no write error") { studio.liveTracks["t1"]?.state == .writeFailed }
        }
        #expect(studio.liveTracks["t2"]?.state == .recording)
        input.play(run(&clock, 1.5, layout: [2]))
        await input.wait()
        await until("t1 is not recording") { studio.liveTracks["t1"]?.state == .recording }
        let gaps = await writers["duo"]?.finish()
        try await studio.stopRecording()

        #expect(gaps == (blocked ? [1: .writeFailed] : [:]))
        let t1 = try #require(clips(studio, "t1").first)
        #expect(clips(studio, "t1").count == 1)
        #expect(t1.id == (blocked ? "take1-1-2" : "take1-1-1"))
        #expect(abs(t1.start.count - (blocked ? 48_000 : 0)) <= 480)
        #expect(t1.length == (blocked ? 48_000 : 96_000))
        #expect(clips(studio, "t2").map(\.id) == ["take1-2-1"])
        #expect(clips(studio, "t2").first?.start == 0)
        #expect(clips(studio, "t2").first?.length == 96_000)
    }

    /// A writer of arm 1 on channel 1 and arm 2 on channel 2 of `duo`, with the drain interval
    /// `drain`.
    func duoWriter(_ hal: TestHAL, drain: Duration) -> DeviceWriter {
        let url = folder.url
        let writer = DeviceWriter(
            device: duo, tracks: [(arm: 1, channels: .mono(1)), (arm: 2, channels: .mono(2))],
            files: TakeFiles(take: 1, folder: { url }), hal: hal.hal, report: log.closure, drainInterval: drain,
            silenceLimit: noWatchdog, firstRecordLimit: noWatchdog)
        writer.start()
        return writer
    }

    /// A directory at the sidecar path of arm 2 makes its first segment fail, and arm 2 reopens
    /// after 1 s of device frames. Before the reopen, arm 2 reports no written span but its peak,
    /// and arm 1 reports its span. After the reopen, arm 2 reports a span from the reopen.
    @Test func aFailedArmReportsNoWrittenSpan() async throws {
        try FileManager.default.createDirectory(
            at: folder.url.appending(path: "take1-2-1.sidecar"), withIntermediateDirectories: true)
        let hal = TestHAL([duo])
        let writer = duoWriter(hal, drain: .milliseconds(50))
        let input = SyntheticInput(hal, "duo")
        var clock = DeviceClock()

        input.play(run(&clock, 0.5, layout: [2]))
        await input.wait()
        // The failure is in an earlier drain than the reopen.
        await drained(hal, "duo")
        input.play(run(&clock, 1.5, layout: [2]))
        await input.wait()
        await writer.finish()

        let reports = log.all
        let failed = try #require(reports.firstIndex { $0.state(arm: 2)?.0 == .writeFailed }, "arm 2 did not fail")
        let reopen = try #require(
            reports[failed...].firstIndex { $0.state(arm: 2)?.0 == .recording }, "arm 2 did not reopen")
        let before = reports[..<reopen].compactMap(\.arms)
        let after = reports[reopen...].compactMap(\.arms)
        #expect(before.contains { $0[1]?.written != nil })
        #expect(
            before.allSatisfy { $0[2]?.written == nil },
            "arm 2 has a span of frames that it did not write (before the reopen)")
        #expect(before.allSatisfy { $0[1]?.written == nil || $0[2]?.peak == 0.25 }, "arm 2 has no peak")
        let reopened = after.compactMap { $0[2]?.written }
        let first = try #require(reopened.first, "arm 2 has no span after its reopen")
        #expect(
            abs(nanos(from: takeStart + 1_000_000_000, to: first.lowerBound)) <= 1000,
            "arm 2 has a span of frames that it did not write (at the reopen)")
        let arm1 = reports.compactMap { $0.arms?[1]?.written }
        #expect(abs(arm1.map { nanos(from: takeStart, to: $0.lowerBound) }.min() ?? .max) <= 1000)
        #expect(abs(arm1.map { nanos(from: takeStart + 2_000_000_000, to: $0.upperBound) }.max() ?? .max) <= 1000)
    }

    /// Arm 2 has a write error, and then the device goes and comes back before arm 2 can open a file
    /// again. The first record shows arm 1 as recording and arm 2 with its write error.
    @Test func aComeBackKeepsTheWriteError() async throws {
        try FileManager.default.createDirectory(
            at: folder.url.appending(path: "take1-2-1.sidecar"), withIntermediateDirectories: true)
        let hal = TestHAL([duo])
        let writer = duoWriter(hal, drain: .milliseconds(50))
        let input = SyntheticInput(hal, "duo")
        var clock = DeviceClock()
        input.play(run(&clock, 0.3, layout: [2]))
        await input.wait()
        await until("arm 2 has no write error") { log.states(arm: 2).last == .writeFailed }

        hal.set("duo", id: nil)
        writer.post(.alive(false), from: hal.current("duo"))
        await until("duo is not lost") { log.states(arm: 2).last == .deviceLost }
        hal.set("duo", id: 1)
        writer.post(.devicesChanged, from: nil)
        await until("duo did not attach again") { hal.inputs("duo").count == 2 }
        clock.sampleTime = 0
        input.play(run(&clock, 0.01, layout: [2]))
        await input.wait()
        await writer.finish()

        #expect(log.states(arm: 1) == [.recording, .deviceLost, .recording])
        #expect(log.states(arm: 2) == [.recording, .writeFailed, .deviceLost, .writeFailed])
    }

    /// Expects that the written spans of `arm` in all level reports start at `first` and end at
    /// `last` (nil: not checked), that one span ends at the start of `gap`, and that no span holds
    /// a time in `gap`. A slow suite can split the records into more drains, so the test asserts
    /// the spans, not their count. The frames after a gap are in a span only when a later drain
    /// has them, so their end is not checked. Each bound has 1 µs of tolerance.
    func expectSpans(_ arm: Int, first: UInt64, last: UInt64?, gap: Range<UInt64>) throws {
        let spans = log.all.compactMap { $0.arms?[arm]?.written }
        let start = try #require(spans.map(\.lowerBound).min(), "arm \(arm) has no span")
        #expect(abs(nanos(from: first, to: start)) <= 1000, "the spans of arm \(arm) do not start at its first record")
        if let last, let end = spans.map(\.upperBound).max() {
            #expect(abs(nanos(from: last, to: end)) <= 1000, "the spans of arm \(arm) do not end at its last record")
        }
        #expect(
            spans.contains { abs(nanos(from: gap.lowerBound, to: $0.upperBound)) <= 1000 },
            "no span of arm \(arm) ends at the gap")
        #expect(
            !spans.contains { $0.upperBound > gap.lowerBound + 1000 && $0.lowerBound + 1000 < gap.upperBound },
            "a span of arm \(arm) holds frames that it did not write")
    }

    /// Arm 2 writes 0.5 s, then a forward jump of 3 s starts a new segment whose open fails for
    /// arm 2, and arm 2 reopens 1 s of device frames later. No span of arm 2 holds that gap. Arm 1
    /// spans the whole take. Split: a drain each 50 ms, so the records are in many drains.
    @Test(.tags(.goodTest), arguments: [false, true])
    func aWriteErrorEndsTheSpanInItsDrain(split: Bool) async throws {
        try FileManager.default.createDirectory(
            at: folder.url.appending(path: "take1-2-2.sidecar"), withIntermediateDirectories: true)
        let hal = TestHAL([duo])
        let writer = duoWriter(hal, drain: split ? .milliseconds(50) : .seconds(60))
        let input = SyntheticInput(hal, "duo")
        var clock = DeviceClock()
        var records = run(&clock, 0.5, layout: [2])
        clock.sampleTime += 3 * 48_000
        records += run(&clock, 1.5, layout: [2])

        input.play(records, pace: split ? .realTime : .burst)
        await input.wait()
        await writer.finish()

        #expect(log.states(arm: 2) == [.recording, .writeFailed, .recording])
        let end = takeStart + 2_000_000_000
        try expectSpans(1, first: takeStart, last: end, gap: end..<end)
        try expectSpans(2, first: takeStart, last: nil, gap: (takeStart + 500_000_000)..<(takeStart + 1_500_000_000))
    }

    /// 0.5 s, then a forward jump of 3 s in the sample time and the host time, then 0.5 s. The
    /// jump opens a new segment and no file holds the 3 s hole, so no span of an arm holds the
    /// hole. Split: a drain each 50 ms, so the records are in many drains.
    @Test(.tags(.goodTest), arguments: [false, true])
    func aHostHoleEndsTheSpanInItsDrain(split: Bool) async throws {
        let hal = TestHAL([duo])
        let writer = duoWriter(hal, drain: split ? .milliseconds(50) : .seconds(60))
        let input = SyntheticInput(hal, "duo")
        var clock = DeviceClock()
        var records = run(&clock, 0.5, layout: [2])
        clock.sampleTime += 3 * 48_000
        clock.hostNanos += 3e9
        records += run(&clock, 0.5, layout: [2])

        input.play(records, pace: split ? .realTime : .burst)
        await input.wait()
        await writer.finish()

        for arm in [1, 2] {
            try expectSpans(
                arm, first: takeStart, last: nil, gap: (takeStart + 500_000_000)..<(takeStart + 3_500_000_000))
        }
    }

    /// Slow: on a disk image, a full disk fails a write of `t1`; after the filler goes, the next
    /// segment opens, so the track has a clip before and after the error.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aTrackReopensAfterAFullDiskHasRoomAgain() async throws {
        let volume = folder.url.appending(path: "volume")
        try await offMainActor { try FullDiskTests.mount(volume) }
        defer { FullDiskTests.run(["detach", volume.path, "-force"]) }
        let url = volume.appending(path: "Show.dirigible")
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: "t1")
        try session.write(to: url)
        let studio = try await Studio.open(url)
        let hal = TestHAL([mic])
        studio.environment = .test(hal)
        _ = try await studio.startTake(armed: ["t1"], devices: [mic], playhead: 0, hostTimeNanos: takeStart)
        let filler = volume.appending(path: "filler")
        // 3 s of mono is 576,000 bytes of CAF.
        try await offMainActor { try FullDiskTests.fill(volume, leaving: 300_000, with: filler) }
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock()

        input.play(run(&clock, 3))
        await input.wait()
        await until("t1 has no write error") { studio.liveTracks["t1"]?.state == .writeFailed }
        try FileManager.default.removeItem(at: filler)
        input.play(run(&clock, 2))
        await input.wait()
        await until("t1 is not recording") { studio.liveTracks["t1"]?.state == .recording }
        try await studio.stopRecording()

        #expect(studio.takeError == nil)
        let placed = clips(studio, "t1")
        #expect(placed.count == 2, "\(placed.map(\.id))")
        #expect(placed.first?.id == "take1-1-1")

        // A short write is a write error: no written span of t1 ends after the last whole frame
        // of its CAF, and the reopened CAF holds no frame of the failed batch. The live store
        // keeps the written spans of the level reports, in frames from the take start.
        let file = try #require(placed.first?.file)
        let covered = try #require(studio.liveFiles[file]?.peaks.covered, "t1 has no live spans")
        let capture = url.appending(path: "Capture")
        let first = try segment(capture, "take1-1-1")
        let second = try segment(capture, "take1-1-2")
        let before = covered.filter { $0.lowerBound < second.start }
        let after = covered.filter { $0.lowerBound >= second.start }
        #expect(!before.isEmpty && !after.isEmpty, "the spans of t1 are \(covered)")
        #expect(before.allSatisfy { $0.upperBound <= first.end }, "a span in \(before) ends after \(first.end)")
        #expect(after.allSatisfy { $0.upperBound <= second.end }, "a span in \(after) ends after \(second.end)")
        #expect(
            second.end - second.start == Frames(Int(second.lastCheckpoint) + 480),
            "take1-1-2 has \(second.end - second.start) frames, its last checkpoint is \(second.lastCheckpoint)")
    }

    /// The first frame and the end of the CAF of `stem` in `capture`, in frames at 48 kHz from
    /// `takeStart` (the header host time plus the CAF frames), and the file frame of its last
    /// checkpoint.
    func segment(_ capture: URL, _ stem: String) throws -> (start: Frames, end: Frames, lastCheckpoint: Int64) {
        let sidecar = try #require(try Sidecar.decode(Data(contentsOf: capture.appending(path: "\(stem).sidecar"))))
        let frames = try readAudio(capture.appending(path: "\(stem).caf")).samples.count
        let start = Int((Double(nanos(from: takeStart, to: sidecar.header.firstHostTimeNanos)) * 48e-6).rounded())
        let last = try #require(sidecar.checkpoints.last, "\(stem) has no checkpoint")
        return (Frames(start), Frames(start + frames), last.fileFrame)
    }
}
