import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// Holds each copy job that starts after `hold()` until the test opens the gate. A job before it
/// passes, so the copy package exists before the hold.
final class CopyHold: @unchecked Sendable {
    let gate = Gate()
    private let held = OSAllocatedUnfairLock(initialState: false)

    var closure: @Sendable () -> Void {
        { [self] in if held.withLock({ $0 }) { gate.waitOnce() } }
    }

    func hold() { held.withLock { $0 = true } }
}

/// The copy package of a take in the studio (C2, C4, C5, C7, C8): `t1` and `t2` on the two
/// channels of `duo`, and the copy folder `Copies/`.
@MainActor
struct SecondCopyTests {
    let folder: TemporaryFolder
    let url: URL
    let copies: URL
    let duo = InputDevice(
        uid: "duo", name: "Duo", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [2],
        latency: 0)!

    init() throws {
        folder = try TemporaryFolder()
        url = folder.url.appending(path: "Show.dirigible")
        copies = folder.url.appending(path: "Copies")
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.addTrack("t2", name: "Guest", layout: .mono)
        try session.setRoute(.device(uid: "duo", channels: .mono(1)), track: "t1")
        try session.setRoute(.device(uid: "duo", channels: .mono(2)), track: "t2")
        try session.write(to: url)
    }

    /// The copy package of take 1.
    var package: URL { copies.appending(path: "Show take 1.dirigible") }

    func studio(_ hal: TestHAL, copyFolder: URL?, log: DiagnosticLog = .disabled) async throws -> Studio {
        let studio = try await Studio.open(url)
        studio.environment = .test(hal)
        studio.environment.log = log
        studio.secondCopyFolder = copyFolder
        return studio
    }

    /// Starts take 1 on `t1` and `t2`, and returns the input of `duo`.
    func start(_ studio: Studio, _ hal: TestHAL) async throws -> SyntheticInput {
        _ = try await studio.startTake(armed: ["t1", "t2"], devices: [duo], playhead: 0, hostTimeNanos: takeStart)
        return SyntheticInput(hal, "duo")
    }

    /// Records of `seconds` of `clock` on the two channels of `duo`.
    func run(_ clock: inout DeviceClock, _ seconds: Double) -> [InputRecord] {
        let records = clock.run(seconds: seconds)
        let buffers = [[Float](repeating: 0.25, count: (records.first?.frameCount ?? 0) * 2)]
        return records.map { record in
            var record = record
            record.buffers = buffers
            return record
        }
    }

    /// Plays `seconds`, stops, and returns after the copy wait.
    func recordTake(_ studio: Studio, _ hal: TestHAL, seconds: Double = 2) async throws {
        let input = try await start(studio, hal)
        var clock = DeviceClock()
        input.play(run(&clock, seconds))
        await input.wait()
        try await studio.stopRecording()
        await studio.secondCopyWait?.value
    }

    /// Each clip of take 1: the track, the clip ID, the start, and the length.
    func takeClips(_ session: Session) -> [String] {
        session.tracks.flatMap { track in
            track.clips.map { "\(track.id) \($0.id) \($0.start.count) \($0.length.count)" }
        }.sorted()
    }

    func names(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    // MARK: C2

    /// The copy package has the armed tracks and `<recording>`, and its open finalizes the take
    /// with the clips of the session take, also when the session package is gone.
    @Test func theCopyOpensWithTheTake() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let input = try await start(studio, hal)
        let recording = try #require(studio.session.recording)
        let tracks = studio.session.tracks.map { "\($0.id) \($0.name) \($0.layout) \(String(describing: $0.route))" }
        var clock = DeviceClock()
        input.play(run(&clock, 2))
        await input.wait()
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(studio.lastTake?.secondCopy == .complete(package))
        #expect(try names(copies) == ["Show take 1.dirigible"])
        let copied = try Session(contentsOf: package)
        #expect(copied.recording == recording)
        #expect(copied.tracks.map { "\($0.id) \($0.name) \($0.layout) \(String(describing: $0.route))" } == tracks)
        #expect(copied.tracks.flatMap(\.clips).isEmpty)
        let clips = takeClips(studio.session)
        #expect(clips.count == 2)
        await studio.settle()
        try FileManager.default.removeItem(at: url)

        let copy = try await Studio.open(package)
        #expect(takeClips(copy.session) == clips)
        await copy.settle()
    }

    /// A package name that exists gets the next number; with ` 2` to ` 99` taken too, the copy
    /// stops with EEXIST and the session take is whole.
    @Test(arguments: [false, true])
    func aNameThatExistsGetsANumber(allTaken: Bool) async throws {
        let taken = ["Show take 1.dirigible"] + (allTaken ? (2...99).map { "Show take 1 \($0).dirigible" } : [])
        for name in taken {
            try FileManager.default.createDirectory(
                at: copies.appending(path: name), withIntermediateDirectories: false)
        }
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let input = try await start(studio, hal)
        var clock = DeviceClock()
        input.play(run(&clock, 2))
        await input.wait()
        if allTaken {
            await until("the copy did not stop") { studio.secondCopyState == .stopped(.writeFailed(EEXIST)) }
        }
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        if allTaken {
            #expect(studio.lastTake?.secondCopy == .incomplete(nil, .writeFailed(EEXIST)))
            #expect(try names(copies).count == 99)
        } else {
            let second = copies.appending(path: "Show take 1 2.dirigible")
            #expect(studio.lastTake?.secondCopy == .complete(second))
            #expect(try names(copies) == ["Show take 1 2.dirigible", "Show take 1.dirigible"])
            #expect(try names(copies.appending(path: "Show take 1.dirigible")).isEmpty)
        }
        #expect(takeClips(studio.session) == ["t1 take1-1-1 0 96000", "t2 take1-2-1 0 96000"])
        await studio.settle()
    }

    // MARK: C4

    /// A directory at the session sidecar path of `t1` gives the session a 1 s gap and the copy one
    /// segment of the whole take. Control: without it, both have 96,000 frames.
    @Test(arguments: [false, true])
    func aSessionWriteErrorLeavesTheCopyWhole(blocked: Bool) async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let input = try await start(studio, hal)
        if blocked {
            try FileManager.default.createDirectory(
                at: url.appending(path: "Capture/take1-1-1.sidecar"), withIntermediateDirectories: true)
        }
        var clock = DeviceClock()
        input.play(run(&clock, 0.5))
        await input.wait()
        if blocked { await until("t1 has no write error") { studio.liveTracks["t1"]?.state == .writeFailed } }
        input.play(run(&clock, 1.5))
        await input.wait()
        await until("t1 is not recording") { studio.liveTracks["t1"]?.state == .recording }
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        let session = takeClips(studio.session).filter { $0.hasPrefix("t1 ") }
        #expect(session.count == 1)
        #expect(session.first?.hasSuffix(blocked ? " 48000" : " 0 96000") == true, "\(session)")
        #expect(studio.lastTake?.secondCopy == .complete(package))
        await studio.settle()
        let copy = try await Studio.open(package)
        #expect(takeClips(copy.session) == ["t1 take1-1-1 0 96000", "t2 take1-2-1 0 96000"])
        await copy.settle()
    }

    // MARK: C5

    /// A copy folder that does not exist: the take records, and nothing is made at that path.
    @Test func aMissingFolderKeepsTheTake() async throws {
        let missing = folder.url.appending(path: "Missing")
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: missing)
        let input = try await start(studio, hal)
        var clock = DeviceClock()
        input.play(run(&clock, 2))
        await input.wait()
        await until("the copy did not stop") { studio.secondCopyState == .stopped(.notAvailable) }
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(takeClips(studio.session) == ["t1 take1-1-1 0 96000", "t2 take1-2-1 0 96000"])
        #expect(studio.lastTake?.secondCopy == .incomplete(nil, .notAvailable))
        #expect(!FileManager.default.fileExists(atPath: missing.path))
        await studio.settle()
    }

    /// A directory at the copy sidecar path of `t1`: the copy stops with EISDIR, opens again 1 s of
    /// device frames later, and the journal has one line for it.
    @Test func aCopyWriteErrorReopensAfterOneSecond() async throws {
        let logs = folder.url.appending(path: "logs")
        let log = startLog(in: logs)
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies, log: log)
        let sidecar = package.appending(path: "Capture/take1-1-1.sidecar")
        studio.environment.secondCopyFault = { step in
            if step == "flush" {
                try? FileManager.default.createDirectory(at: sidecar, withIntermediateDirectories: false)
            }
            return nil
        }
        let input = try await start(studio, hal)
        #expect(studio.secondCopyState == .recording)
        var clock = DeviceClock()
        input.play(run(&clock, 0.5))
        await input.wait()
        await until("the copy did not stop") { studio.secondCopyState == .stopped(.writeFailed(EISDIR)) }
        input.play(run(&clock, 1.5))
        await input.wait()
        await until("the copy did not open again") { studio.secondCopyState == .recording }
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(takeClips(studio.session) == ["t1 take1-1-1 0 96000", "t2 take1-2-1 0 96000"])
        #expect(studio.lastTake?.secondCopy == .incomplete(package, .writeFailed(EISDIR)))
        await studio.settle()
        log.drain()
        let lines = try journalLines(of: try #require(journalFiles(in: logs).first))
            .filter { $0.contains("\tdisk\tsecond-copy-stopped\t") }
        #expect(lines.count == 1, "\(lines)")
        #expect(
            lines.first.map { $0.contains("device=Duo") && $0.contains("arm=1") && $0.contains("cause=writeFailed") }
                == true)
    }

    /// ENOSPC once at the `session.xml` step: the copy stops as full, then the next open runs the
    /// steps left in the same package folder.
    @Test func aFailedPackageStepRetriesInPlace() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let failed = OSAllocatedUnfairLock(initialState: false)
        studio.environment.secondCopyFault = { step in
            guard step == "session.xml" else { return nil }
            return failed.withLock { done in
                defer { done = true }
                return done ? nil : ENOSPC
            }
        }
        let input = try await start(studio, hal)
        var clock = DeviceClock()
        input.play(run(&clock, 0.5))
        await input.wait()
        await until("the copy did not stop") { studio.secondCopyState == .stopped(.full) }
        input.play(run(&clock, 1.5))
        await input.wait()
        await until("the copy did not open again") { studio.secondCopyState == .recording }
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(try names(copies) == ["Show take 1.dirigible"])
        #expect(studio.lastTake?.secondCopy == .incomplete(package, .full))
        await studio.settle()
    }

    // MARK: C3 (the outcome)

    /// A copy buffer of 1 s with the gate closed for 2 s of records: the outcome keeps `tooSlow`,
    /// also after the copy writes again.
    @Test func aSlowCopyIsIncomplete() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let gate = Gate()
        defer { gate.open() }
        studio.environment.secondCopySeconds = 1
        studio.environment.secondCopyGate = { gate.waitOnce() }
        let input = try await start(studio, hal)
        var clock = DeviceClock()
        input.play(run(&clock, 2))
        await input.wait()
        await until("the copy is not too slow") { studio.secondCopyState == .stopped(.tooSlow) }
        gate.open()
        await until("the copy did not write its buffer") { studio.writer("duo")?.copy?.heldFrames == 0 }
        input.play(run(&clock, 1))
        await input.wait()
        await until("the copy did not write again") { studio.secondCopyState == .recording }
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(studio.lastTake?.secondCopy == .incomplete(package, .tooSlow))
        await studio.settle()
    }

    // MARK: C7, C8

    /// The copy package is locked from its make to the end of its copy writers.
    @Test func theCopyIsLockedDuringTheTake() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let input = try await start(studio, hal)
        var clock = DeviceClock()
        input.play(run(&clock, 1))
        await input.wait()
        // The first copy segment opens after the make returns, so the open meets the lock that the
        // package keeps, not the lock that the make holds until it returns.
        await until("the copy segment did not open") {
            FileManager.default.fileExists(atPath: package.appending(path: "Capture/take1-1-1.caf").path)
        }
        await #expect(throws: StudioError.locked) { _ = try await Studio.open(package) }
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(studio.lastTake?.secondCopy == .complete(package))
        let copy = try await Studio.open(package)
        await copy.settle()
        await studio.settle()
    }

    /// With no copy folder, a take makes nothing outside the session package.
    @Test func offWritesNoCopy() async throws {
        let before = try names(folder.url)
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: nil)
        let input = try await start(studio, hal)
        #expect(studio.secondCopyState == nil)
        var clock = DeviceClock()
        input.play(run(&clock, 1))
        await input.wait()
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(studio.lastTake?.take == 1)
        #expect(studio.lastTake?.secondCopy == nil)
        #expect(studio.secondCopyState == nil)
        #expect(try names(folder.url) == before)
        #expect(try names(copies).isEmpty)
        await studio.settle()
    }
}
