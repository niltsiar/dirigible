import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The disk rule of decision 0004 (criteria 11 and 12): 1 GB of margin, and 7 bytes for each
/// sample and channel.
@MainActor
struct DiskRuleTests {
    static let margin: Int64 = 1_000_000_000
    let folder: TemporaryFolder
    let url: URL
    var sessionXML: URL { url.appending(path: "session.xml") }
    let mic = usbMic

    /// Mono tracks `t1` and `t2` at 48 kHz; `t1` on channel 1 of `mic`.
    init() throws {
        folder = try TemporaryFolder()
        url = folder.url.appending(path: "Show.dirigible")
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.addTrack("t2", name: "Guest", layout: .mono)
        try session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: "t1")
        try session.write(to: url)
    }

    func studio(_ hal: TestHAL, free: FreeBytes) async throws -> Studio {
        let studio = try await Studio.open(url)
        studio.environment = .test(hal, free: free)
        return studio
    }

    // MARK: Criterion 11

    /// 0.5 s of mono is 72,000 WAV bytes. One byte less than those bytes and the margin stops
    /// the take. Control: 2 GB free, and the take runs until `stopRecording`.
    @Test(arguments: [false, true])
    func theTakeStopsWhenTheDiskIsAlmostFull(low: Bool) async throws {
        let free = FreeBytes(2_000_000_000)
        let hal = TestHAL([mic])
        let studio = try await studio(hal, free: free)
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let input = SyntheticInput(hal, "mic")
        // The live start saves the host time of now as the take start.
        var clock = DeviceClock(hostNanos: Double(try #require(studio.session.recording).takeStartHostTimeNanos))

        input.play(clock.run(seconds: 0.5))
        await input.wait()
        if low {
            free.value = Self.margin + 72_000 - 1
            // A watcher tick, three hops, and the finalize: a full suite holds the main actor for
            // seconds at each hop. The silence watchdog (60 s) is longer than the limit.
            await until("the take did not stop") { studio.transport == .idle }
        } else {
            try await Task.sleep(for: .milliseconds(300))
            #expect(studio.transport == .recording(take: 1))
            // The transport bar value: 1 mono track, 72,000 WAV bytes (timeline-playback criterion 20).
            let left = Duration.seconds(Double(2_000_000_000 - Self.margin - 72_000) / 336_000)
            await until("no record time left") { studio.recordTimeLeft == left }
            try await studio.stopRecording()
            #expect(studio.recordTimeLeft == nil)
        }

        #expect(studio.lastTake == TakeResult(take: 1, end: low ? .diskLow : .requested, gaps: [:], secondCopy: nil))
        #expect(studio.session.track("t1")?.clips.map(\.id) == ["take1-1-1"])
        #expect(studio.session.track("t1")?.clips.first?.length == 24_000)
        #expect(try Session(contentsOf: url).recording == nil)
    }

    /// A mono device with the UID of `mic`, at `rate`.
    func device(rate: Double) -> InputDevice {
        InputDevice(
            uid: "mic", name: "USB Mic", nominalRate: rate, availableRates: [rate...rate], channelsPerBuffer: [1],
            latency: 0)!
    }

    /// 0.5 s of a 24 kHz mono device is 24,000 frames at the 48 kHz of the session: 72,000 WAV bytes.
    /// One byte less than those bytes and the margin stops the take. Control: with those bytes and
    /// the margin free, the watcher reads no time left, and it still runs at the next read.
    @Test(arguments: [false, true])
    func aSlowDeviceCountsItsWAVBytesAtTheSessionRate(low: Bool) async throws {
        let free = FreeBytes(2_000_000_000)
        let hal = TestHAL([device(rate: 24_000)])
        let studio = try await studio(hal, free: free)
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock(
            hostNanos: Double(try #require(studio.session.recording).takeStartHostTimeNanos), headerRate: 24_000,
            realRate: 24_000)

        input.play(clock.run(seconds: 0.5))
        await input.wait()
        if low {
            free.value = Self.margin + 72_000 - 1
            await until("the take did not stop") { studio.transport == .idle }
        } else {
            free.value = Self.margin + 72_000
            await until("the watcher did not count 72,000 bytes") { studio.recordTimeLeft == .zero }
            free.value = 2_000_000_000
            let left = Duration.seconds(Double(2_000_000_000 - Self.margin - 72_000) / 336_000)
            await until("the watcher ended") { studio.recordTimeLeft == left }
            #expect(studio.transport == .recording(take: 1))
            try await studio.stopRecording()
        }

        #expect(studio.lastTake?.end == (low ? .diskLow : .requested))
    }

    /// The live count of a take is the audio bytes of its finalized WAV, or up to 2 frames more, for
    /// a device under and over the session rate. A 100 ms jump of the sample time gets silence,
    /// which the WAV holds too.
    @Test(arguments: [24_000.0, 44_100, 96_000])
    func theLiveCountIsTheSizeOfTheFinalizedWAV(rate: Double) async throws {
        let hal = TestHAL([device(rate: rate)])
        let studio = try await studio(hal, free: FreeBytes())
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let writer = try #require(studio.writer("mic"))
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock(
            hostNanos: Double(try #require(studio.session.recording).takeStartHostTimeNanos), headerRate: rate,
            realRate: rate)
        var records = clock.run(seconds: 0.2)
        clock.sampleTime += rate / 10
        clock.hostNanos += 1e8
        records += clock.run(seconds: 0.2)

        input.play(records)
        await input.wait()
        await drained(hal, "mic")
        try await studio.stopRecording()

        let wav = try AVAudioFile(forReading: url.appending(path: "Clips/take1-1-1.wav")).length * 3
        #expect(wav > 0)
        #expect((wav..<wav + 6).contains(writer.wavBytes), "\(writer.wavBytes) bytes for a WAV of \(wav)")
    }

    /// Take 1 ends while its watcher reads the volume of an export of another studio. The read then
    /// gives false, and the watcher of take 1 does not stop take 2.
    @Test func theWatcherOfAnEndedTakeDoesNotStopTheNextTake() async throws {
        let free = FreeBytes(2_000_000_000)
        let studio = try await studio(TestHAL([mic]), free: free)
        let read = EventGate()
        defer { read.open() }
        studio.environment.onVolume = { _, _ in
            await read.wait()
            return false
        }
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let watcher = try #require(studio.diskWatcher)
        // After the start, which ends each export of another studio.
        let chunk = Gate()
        defer { chunk.open() }
        let (other, fixture, export) = try await StudioExportYieldTests().exportB(chunk)
        studio.otherStudios = { [other] }
        free.value = 0
        await until("the watcher read no volume") { read.waiting }

        try await studio.stopRecording()
        other.cancelExport()
        chunk.open()
        await #expect(throws: StudioError.export(.cancelled)) { try await export.value }
        free.value = 2_000_000_000
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        read.open()
        await watcher.value

        #expect(studio.transport == .recording(take: 2))
        try await studio.stopRecording()
        #expect(studio.lastTake?.end == .requested)
        withExtendedLifetime(fixture) {}
    }

    /// Take 1 ends while its watcher reads the volume of an export of another studio. The read then
    /// gives true, and the export goes on to its end.
    @Test func theWatcherOfAnEndedTakeEndsNoExportOfAnotherStudio() async throws {
        let free = FreeBytes(2_000_000_000)
        let studio = try await studio(TestHAL([mic]), free: free)
        let read = EventGate()
        defer { read.open() }
        studio.environment.onVolume = { _, _ in
            await read.wait()
            return true
        }
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let watcher = try #require(studio.diskWatcher)
        // After the start, which ends each export of another studio.
        let chunk = Gate()
        defer { chunk.open() }
        let (other, fixture, export) = try await StudioExportYieldTests().exportB(chunk)
        studio.otherStudios = { [other] }
        free.value = 0
        await until("the watcher read no volume") { read.waiting }

        try await studio.stopRecording()
        let ended = LockedBox<Bool>()
        let end = Task {
            await watcher.value
            ended.value = true
        }
        read.open()
        // A watcher that ends the export waits for the held chunk, so it does not end before `chunk`.
        await until("the watcher did not go on") { ended.value == true || other.exportStop != nil }

        #expect(other.exportStop == nil)
        chunk.open()
        await end.value
        _ = try await export.value
        try await ExportStudioFixture.expectTheExport(at: fixture.out)
        withExtendedLifetime(fixture) {}
    }

    /// F152: the take start gives the record time left from the free bytes of its start check, for
    /// the channels of the take, before the first disk check: 1 GB over the margin for 2 mono
    /// tracks is 1_000_000_000 / 672_000 s. `t2` needs a second device: `mic` has one channel.
    @Test func theTakeStartGivesTheRecordTimeLeft() async throws {
        let mic2 = InputDevice(
            uid: "mic2", name: "USB Mic 2", nominalRate: 48_000, availableRates: [48_000...48_000],
            channelsPerBuffer: [1], latency: 0)!
        var session = try Session(contentsOf: url)
        try session.setRoute(Route.device(uid: mic2.uid, channels: .mono(1)), track: "t2")
        try session.write(to: url)
        let studio = try await studio(TestHAL([mic, mic2]), free: FreeBytes(2_000_000_000))
        studio.environment.diskCheckInterval = .seconds(60)

        try await studio.startRecording(armed: ["t1", "t2"], playhead: 0)

        #expect(studio.recordTimeLeft == .seconds(1_000_000_000.0 / 672_000))
        try await studio.stopRecording()
    }

    // MARK: Criterion 12

    /// 2 mono tracks x 48,000 x 7 bytes = 672,000 bytes each second.
    @Test func theRemainingRecordTimeUsesSevenBytesPerSampleAfterTheMargin() async throws {
        let studio = try await studio(TestHAL([mic]), free: FreeBytes(Self.margin + 40_320_000))

        #expect(await studio.remainingRecordTime(armed: ["t1", "t2"]) == .seconds(60))
    }

    /// A pending take 1 with a CAF of `caf` bytes, and `free` bytes. With `rate`, the CAF has a sidecar
    /// of that device rate.
    func pendingStudio(free: Int64, caf: Int = 4_000_000, rate: Double? = nil) async throws -> Studio {
        var session = try Session(contentsOf: url)
        try session.setRecording(
            Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: takeStart, armedTracks: ["t1"]))
        try session.write(to: url)
        let capture = url.appending(path: "Capture")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        try Data(count: caf).write(to: capture.appending(path: "take1-1-1.caf"))
        if let rate {
            try Sidecar.encode(TakePackage.header(rate: rate)).write(to: capture.appending(path: "take1-1-1.sidecar"))
        }
        // An earlier recovery died, so the open keeps the take pending.
        try Data().write(to: marker(in: url))
        let studio = try await studio(TestHAL([mic]), free: FreeBytes(free))
        try #require(studio.pendingTake?.take == 1)
        return studio
    }

    /// The WAV of a pending take needs 3 bytes for each 4 CAF bytes.
    @Test func aPendingTakeTakesItsWAVBytesFromTheRemainingTime() async throws {
        let studio = try await pendingStudio(free: Self.margin + 40_320_000)

        let left = try #require(await studio.remainingRecordTime(armed: ["t1", "t2"]))

        let expected = 60 - 3_000_000.0 / 672_000
        #expect(abs(Double(left.components.seconds) + Double(left.components.attoseconds) / 1e18 - expected) < 1e-6)
    }

    /// Record-ui criterion 11: the finalize of 4,000,000 CAF bytes needs 3,000,000 WAV bytes.
    @Test func pendingSpaceGivesTheWAVBytesAndTheFreeBytes() async throws {
        let studio = try await pendingStudio(free: 5_000_000_000)

        let space = try #require(await studio.pendingSpace())

        #expect(space.needed == 3_000_000)
        #expect(space.free == 5_000_000_000)
    }

    /// 48,000 CAF bytes are 36,000 WAV bytes at the device rate. The 48 kHz session doubles them for a
    /// 24 kHz device and halves them for a 96 kHz device.
    @Test(arguments: [(24_000.0, Int64(72_000)), (96_000.0, Int64(18_000))])
    func pendingSpaceCountsTheWAVBytesAtTheSessionRate(rate: Double, needed: Int64) async throws {
        let studio = try await pendingStudio(free: 5_000_000_000, caf: 48_000, rate: rate)

        #expect(await studio.pendingSpace()?.needed == needed)
    }

    /// The need of a pending take with a real CAF is not less than the audio bytes of the WAV that
    /// its finalize writes. In the last case, the header rate lagged: the device ran at 24 kHz, and
    /// the WAV has 2 frames for each CAF frame.
    @Test(arguments: [(24_000.0, 24_000.0), (44_100.0, 44_100.0), (96_000.0, 96_000.0), (48_000.0, 24_000.0)])
    func pendingSpaceHoldsTheFinalizedWAV(headerRate: Double, realRate: Double) async throws {
        let package = try TakePackage()
        var header = TakePackage.header(rate: headerRate)
        header.availableRates = [realRate...realRate, 48_000...48_000]
        // 1 s: the rate fit needs checkpoints over 0.5 s or more.
        try package.segment(
            header: header, samples: sine(seconds: 1, rate: realRate),
            checkpoints: TakePackage.checkpoints(frames: Int(realRate), header: header, realRate: realRate))
        try Data().write(to: marker(in: package.url))
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([]))
        let needed = try #require(await studio.pendingSpace()).needed

        try await studio.retryFinalize()

        let wav = try AVAudioFile(forReading: package.url.appending(path: "Clips/take1-1-1.wav")).length * 3
        #expect(wav > 0)
        #expect(needed >= wav, "\(needed) bytes for a WAV of \(wav)")
        withExtendedLifetime(package) {}
    }

    /// Code gate 1, item 5: after a Finder rename and before the next write, `Studio.url` still
    /// has the old path. The WAV bytes come from the package that the lock holds.
    @Test func aRenamedPackageKeepsThePendingBytes() async throws {
        let studio = try await pendingStudio(free: Self.margin + 40_320_000)
        try #require(rename(url.path, folder.url.appending(path: "Renamed.dirigible").path) == 0)

        #expect(await studio.pendingSpace()?.needed == 3_000_000)
        let left = try #require(await studio.remainingRecordTime(armed: ["t1", "t2"]))
        let expected = 60 - 3_000_000.0 / 672_000
        #expect(abs(Double(left.components.seconds) + Double(left.components.attoseconds) / 1e18 - expected) < 1e-6)
    }

    /// Control: no pending take gives nil.
    @Test func pendingSpaceWithNoPendingTakeIsNil() async throws {
        let studio = try await studio(TestHAL([mic]), free: FreeBytes())

        #expect(await studio.pendingSpace() == nil)
    }

    /// Less than 1 GB free throws and changes nothing. Control: 1 GB + 1 byte starts.
    @Test(arguments: [false, true])
    func aStartWithLessThanOneGBFreeThrowsAndChangesNothing(low: Bool) async throws {
        let before = try Data(contentsOf: sessionXML)
        let studio = try await studio(TestHAL([mic]), free: FreeBytes(low ? Self.margin - 1 : Self.margin + 1))

        guard low else {
            try await studio.startRecording(armed: ["t1"], playhead: 0)
            #expect(studio.transport == .recording(take: 1))
            try await studio.stopRecording()
            return
        }
        await #expect(throws: StudioError.diskLow) { try await studio.startRecording(armed: ["t1"], playhead: 0) }
        #expect(try Data(contentsOf: sessionXML) == before)
        #expect(!FileManager.default.fileExists(atPath: url.appending(path: "Capture").path))
    }
}
