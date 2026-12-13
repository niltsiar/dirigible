import CoreAudio
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// True when the CAF at `caf` holds a frame. The CAF exists before its `SegmentWriter.init`
/// returns, and the init still opens it and flushes its folder, so only a frame proves the open.
func hasFrames(_ caf: URL) -> Bool { ((try? readAudio(caf))?.samples.count ?? 0) > 0 }

/// A package that moves while a studio has it open (decision 0014, probes P11 and P14): every
/// write goes to the package that the lock holds, and no write makes a folder at an old path.
@MainActor
struct MovedPackageTests {
    let folder: TemporaryFolder
    let url: URL
    let mic = InputDevice(
        uid: "mic", name: "USB Mic", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [1],
        latency: 0)!

    /// Track `t1` on channel 1 of `mic`.
    init() throws {
        folder = try TemporaryFolder()
        url = folder.url.appending(path: "Show.dirigible")
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: "t1")
        try session.write(to: url)
    }

    func studio(_ hal: TestHAL = TestHAL([])) async throws -> Studio {
        let studio = try await Studio.open(url)
        studio.environment = .test(hal)
        return studio
    }

    /// Renames the package with `rename(2)`, the call of a Finder rename, and returns the new URL.
    func move(_ from: URL, to name: String) throws -> URL {
        let to = folder.url.appending(path: name)
        try #require(rename(from.path, to.path) == 0)
        return to
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Records after now, so they are after the take start that the live start saves.
    func clock() -> DeviceClock {
        DeviceClock(hostNanos: Double(AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())) + 100_000_000)
    }

    @Test func anEditAfterARenameLandsInTheMovedPackage() async throws {
        let studio = try await studio()
        let moved = try move(url, to: "Moved.dirigible")

        try studio.edit(ripple: false) { session throws(SessionError) in try session.renameTrack("t1", to: "Guest") }
        await studio.settle()

        #expect(!exists(url))
        #expect(try Session(contentsOf: moved).track("t1")?.name == "Guest")
        #expect(studio.url == packageIdentity(moved))
        #expect(studio.saveError == nil)
    }

    /// Control: a write with no move keeps the URL. The package is in the temporary folder, a
    /// `/var` path, and `F_GETPATH` gives the `/private/var` spelling.
    @Test func anEditWithNoMoveKeepsTheURL() async throws {
        let studio = try await studio()
        let before = studio.url

        try studio.edit(ripple: false) { session throws(SessionError) in try session.renameTrack("t1", to: "Guest") }
        await studio.settle()

        #expect(studio.url == before)
        #expect(try Session(contentsOf: url).track("t1")?.name == "Guest")
    }

    /// Control: a package that left the volume refuses the write, and no folder comes back.
    @Test func aDeletedPackageRefusesTheWrite() async throws {
        let studio = try await studio()
        try FileManager.default.removeItem(at: url)

        try studio.edit(ripple: false) { session throws(SessionError) in try session.renameTrack("t1", to: "Guest") }
        await studio.settle()

        #expect(studio.saveError == .file(.packageMoved))
        #expect(!exists(url))
    }

    @Test func aTakeFinalizesInTheMovedPackage() async throws {
        let hal = TestHAL([mic])
        let studio = try await studio(hal)
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let moved = try move(url, to: "Moved.dirigible")
        let input = SyntheticInput(hal, "mic")
        var clock = clock()
        input.play(clock.run(seconds: 0.5))
        await input.wait()

        try await studio.stopRecording()

        #expect(!exists(url))
        let saved = try Session(contentsOf: moved)
        #expect(saved.recording == nil)
        #expect(saved.track("t1")?.clips.map(\.id) == ["take1-1-1"])
        #expect(exists(moved.appending(path: "Clips/take1-1-1.wav")))
        #expect(studio.url == packageIdentity(moved))
    }

    /// A take whose `Capture/` is gone stays pending: the finalize does not place zero clips.
    @Test func aFinalizeWithoutCaptureStaysPending() async throws {
        let studio = try await studio(TestHAL([mic]))
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        try FileManager.default.removeItem(at: url.appending(path: "Capture"))

        await #expect(throws: StudioError.finalize(.readFailed(file: "Capture", errno: ENOENT))) {
            try await studio.stopRecording()
        }

        #expect(studio.takeError == .finalize(.readFailed(file: "Capture", errno: ENOENT)))
        #expect(studio.pendingTake?.take == 1)
        #expect(try Session(contentsOf: url).recording?.take == 1)
    }

    /// Round 2, item 1: two renames, one before and one during the take, and a device loss and
    /// return after the second. The free space is the live `fstatfs` of the lock descriptor, so
    /// the take does not end as disk low; the second segment opens in the moved `Capture/`.
    @Test func aRenameDuringATakeKeepsRecording() async throws {
        let hal = TestHAL([mic])
        let studio = try await studio(hal)
        studio.environment.freeBytes = CaptureEnvironment.live.freeBytes
        let first = try move(url, to: "First.dirigible")
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let second = try move(first, to: "Second.dirigible")
        let input = SyntheticInput(hal, "mic")
        var clock = clock()

        input.play(clock.run(seconds: 0.5))
        await input.wait()
        hal.set("mic", id: nil)
        studio.writer("mic")?.post(.alive(false), from: hal.current("mic"))
        await until("t1 is not lost") { studio.liveTracks["t1"]?.state == .deviceLost }
        hal.set("mic", id: 1)
        studio.writer("mic")?.post(.devicesChanged, from: nil)
        clock.sampleTime = 0
        input.play(clock.run(seconds: 0.5))
        await input.wait()
        await until("t1 is not recording") { studio.liveTracks["t1"]?.state == .recording }
        try await studio.stopRecording()

        #expect(studio.lastTake?.end == .requested)
        #expect(!exists(url))
        #expect(!exists(first))
        #expect(exists(second.appending(path: "Capture/take1-1-2.caf")))
        let saved = try Session(contentsOf: second)
        #expect(saved.recording == nil)
        #expect(saved.track("t1")?.clips.map(\.id) == ["take1-1-1", "take1-1-2"])
    }

    /// `write` and `F_FULLFSYNC` succeed on a removed file, so the flush at 5 s of device frames
    /// checks the path: a removed session CAF gives `t1` a write error with ENOENT.
    @Test func aRemovedSessionFileFailsAtTheFlush() async throws {
        let logs = folder.url.appending(path: "logs")
        let log = startLog(in: logs)
        let hal = TestHAL([mic])
        let studio = try await studio(hal)
        studio.environment.log = log
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let input = SyntheticInput(hal, "mic")
        var clock = clock()
        input.play(clock.run(seconds: 0.5))
        await input.wait()
        let caf = url.appending(path: "Capture/take1-1-1.caf")
        await until("the segment did not open") { hasFrames(caf) }
        try FileManager.default.removeItem(at: caf)

        input.play(clock.run(seconds: 5))
        await input.wait()
        await until("t1 has no write error") { studio.liveTracks["t1"]?.state == .writeFailed }
        // The finalize refuses a listed CAF that is gone (0014).
        try? await studio.stopRecording()
        await studio.settle()
        log.drain()

        let lines = try journalLines(of: try #require(journalFiles(in: logs).first))
            .filter { $0.contains("\tdisk\twrite-failed\t") }
            .map { fieldValues($0.components(separatedBy: "\t")) }
        #expect(lines == [["device": "USB Mic", "arm": "1", "status": "\(ENOENT)"]])
    }

    /// A copy that replaces the package at its path during a take: each segment path holds a file
    /// of the copy, but the lock no longer holds the package there, so the flush gives `t1` a write
    /// error. The writes would go to the removed files.
    @Test func aReplacedSessionPackageFailsAtTheFlush() async throws {
        let hal = TestHAL([mic])
        let studio = try await studio(hal)
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let input = SyntheticInput(hal, "mic")
        var clock = clock()
        input.play(clock.run(seconds: 0.5))
        await input.wait()
        await until("the segment did not open") { hasFrames(url.appending(path: "Capture/take1-1-1.caf")) }
        let away = folder.url.appending(path: "Away.dirigible")
        try FileManager.default.copyItem(at: url, to: away)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: away, to: url)

        input.play(clock.run(seconds: 5))
        await input.wait()
        await until("t1 has no write error") { studio.liveTracks["t1"]?.state == .writeFailed }
        try? await studio.stopRecording()
        await studio.settle()
    }

    /// A session package whose lock holds no descriptor (an SMB share) gets no per-file check:
    /// a removed CAF gives no fault. Control: with the check, the flush gives ENOENT.
    @Test(arguments: [false, true])
    func aRemovedFileFaultsOnlyWithThePathCheck(pathCheck: Bool) async throws {
        let capture = folder.url.appending(path: "Capture")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: false)
        let hal = TestHAL([mic])
        let reports = ReportLog()
        let writer = DeviceWriter(
            device: mic, tracks: [(arm: 1, channels: .mono(1))],
            files: TakeFiles(take: 1, folder: { capture }, pathCheck: pathCheck), hal: hal.hal,
            report: reports.closure, silenceLimit: noWatchdog, firstRecordLimit: noWatchdog)
        writer.start()
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock()
        input.play(clock.run(seconds: 0.5))
        await input.wait()
        let caf = capture.appending(path: "take1-1-1.caf")
        await until("the segment did not open") { hasFrames(caf) }
        try FileManager.default.removeItem(at: caf)

        input.play(clock.run(seconds: 5))
        await input.wait()
        if pathCheck {
            await until("arm 1 has no write error") { reports.states(arm: 1).contains(.writeFailed) }
        }
        await drained(hal, "mic")
        let gaps = await writer.finish()

        #expect(gaps == (pathCheck ? [1: .writeFailed] : [:]))
        #expect(reports.statuses(arm: 1) == (pathCheck ? [nil, ENOENT] : [nil]))
    }

    /// The session take of a lock with no descriptor (an SMB share) has no per-file check: a removed
    /// CAF gives no fault. A package folder with no write access and no `.lock` gives such a lock.
    /// Control: a held lock gives ENOENT at the flush.
    @Test(arguments: [false, true])
    func aRemovedFileOfASessionTakeFaultsOnlyWithALockDescriptor(held: Bool) async throws {
        let package = folder.url.appending(path: "Take.dirigible")
        let capture = package.appending(path: "Capture")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        if !held { chmod(package.path, 0o555) }
        defer { chmod(package.path, 0o755) }
        let lock = try PackageLock(package)
        try #require(lock.isHeld == held)
        let hal = TestHAL([mic])
        let reports = ReportLog()
        let writer = DeviceWriter(
            device: mic, tracks: [(arm: 1, channels: .mono(1))], files: .session(take: 1, lock: lock), hal: hal.hal,
            report: reports.closure, silenceLimit: noWatchdog, firstRecordLimit: noWatchdog)
        writer.start()
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock()
        input.play(clock.run(seconds: 0.5))
        await input.wait()
        let caf = capture.appending(path: "take1-1-1.caf")
        await until("the segment did not open") { hasFrames(caf) }
        try FileManager.default.removeItem(at: caf)

        input.play(clock.run(seconds: 5))
        await input.wait()
        if held {
            await until("arm 1 has no write error") { reports.states(arm: 1).contains(.writeFailed) }
        }
        await drained(hal, "mic")
        let gaps = await writer.finish()

        #expect(gaps == (held ? [1: .writeFailed] : [:]))
        #expect(
            reports.statuses(arm: 1) == (held ? [nil, ENOENT] : [nil]),
            "the removed CAF gave the wrong statuses (held lock: \(held))")
    }

    /// The flush check of the session take faults only when two reads agree that the package is
    /// gone. A read that fails is no fault: here the package moves during the first read, and a link
    /// loop at the old path gives ELOOP to its `stat`. Control: a package that is gone faults
    /// (`aReplacedSessionPackageFailsAtTheFlush`).
    @Test func aFailedPathReadAtTheFlushIsNoFault() async throws {
        let package = folder.url.appending(path: "Take.dirigible")
        let away = folder.url.appending(path: "Away.dirigible")
        try FileManager.default.createDirectory(
            at: package.appending(path: "Capture"), withIntermediateDirectories: true)
        let lock = try PackageLock(package)
        try #require(lock.isHeld)
        let read = OSAllocatedUnfairLock(initialState: (armed: false, moved: Bool?.none))
        let files = TakeFiles.session(take: 1, lock: lock) {
            guard read.withLock({ $0.armed }) else { return }
            let moved = rename(package.path, away.path) == 0 && symlink(package.lastPathComponent, package.path) == 0
            read.withLock {
                $0.armed = false
                $0.moved = moved
            }
        }
        let hal = TestHAL([mic])
        let reports = ReportLog()
        let writer = DeviceWriter(
            device: mic, tracks: [(arm: 1, channels: .mono(1))], files: files, hal: hal.hal, report: reports.closure,
            silenceLimit: noWatchdog, firstRecordLimit: noWatchdog)
        writer.start()
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock()
        input.play(clock.run(seconds: 0.5))
        await input.wait()
        await until("the segment did not open") { hasFrames(package.appending(path: "Capture/take1-1-1.caf")) }
        read.withLock { $0.armed = true }

        input.play(clock.run(seconds: 5))
        await input.wait()
        await until("the flush did not read the path") { read.withLock { $0.moved } != nil }
        await drained(hal, "mic")
        let gaps = await writer.finish()

        #expect(read.withLock { $0.moved } == true, "the package did not move during the read")
        #expect(reports.statuses(arm: 1) == [nil], "a failed path read faulted the take")
        #expect(gaps == [:])
    }
}
