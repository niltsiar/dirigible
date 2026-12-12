import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The reports of one second-copy writer, each with the label of the queue that sent it.
final class SecondCopyLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(report: SecondCopyReport, queue: String)] = []

    var closure: @Sendable (SecondCopyReport) -> Void {
        { [self] report in
            let queue = String(cString: __dispatch_queue_get_label(nil))
            lock.withLock { entries.append((report, queue)) }
        }
    }
    var reports: [SecondCopyReport] { lock.withLock { entries.map(\.report) } }
    /// The queue label of each report, in order.
    var queues: [String] { lock.withLock { entries.map(\.queue) } }
}

/// The second copy of a device writer (C1, C3, C9): the same files as the session, written on its
/// own queue from a bounded buffer.
@MainActor
struct SecondCopyWriterTests {
    enum Take: CaseIterable, Sendable { case plain, layout, lostAndBack, otherRate, app }

    let folder: TemporaryFolder
    let session: URL
    let copy: URL
    let log = ReportLog()
    let copyLog = SecondCopyLog()
    let duo = InputDevice(
        uid: "duo", name: "Duo", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [2],
        latency: 0)!

    init() throws {
        folder = try TemporaryFolder()
        session = folder.url.appending(path: "Session")
        copy = folder.url.appending(path: "Copy")
        for url in [session, copy] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    /// The copy setup of take 1 in `copy`, with the copy gate `gate`.
    func setup(bufferSeconds: Double = 30, bufferBytes: Int = 134_217_728, gate: Gate? = nil) -> SecondCopySetup {
        let url = copy
        var hold: (@Sendable () -> Void)?
        if let gate { hold = { gate.waitOnce() } }
        return SecondCopySetup(
            files: TakeFiles(take: 1, folder: { url }), bufferSeconds: bufferSeconds, bufferBytes: bufferBytes,
            gate: hold, report: copyLog.closure, onEnd: {})
    }

    /// A started writer of arm 1 on channel 1 and arm 2 on channel 2 of `device`, with a second copy.
    func writer(
        _ device: InputDevice, _ hal: TestHAL, app: String? = nil, ringSeconds: Double = 10, copy: SecondCopySetup
    ) -> DeviceWriter {
        let url = session
        let writer = DeviceWriter(
            device: device, tracks: [(arm: 1, channels: .mono(1)), (arm: 2, channels: .mono(2))],
            files: TakeFiles(take: 1, folder: { url }), hal: hal.hal, report: log.closure,
            silenceLimit: noWatchdog, firstRecordLimit: noWatchdog, ringSeconds: ringSeconds, app: app,
            secondCopy: copy)
        writer.start()
        return writer
    }

    /// The records of `seconds` of `clock`, with one buffer for each entry of `channels`: each
    /// frame of a buffer holds the values of its channels.
    func records(_ clock: inout DeviceClock, _ seconds: Double, _ channels: [[Float]] = [[0.25, 0.75]])
        -> [InputRecord]
    {
        let records = clock.run(seconds: seconds)
        let frames = records.first?.frameCount ?? 0
        let buffers = channels.map { values in (0..<frames).flatMap { _ in values } }
        return records.map { record in
            var record = record
            record.buffers = buffers
            return record
        }
    }

    /// Finishes `writer`, and waits until its copy queue ran the finish.
    func finish(_ writer: DeviceWriter) async {
        await writer.finish()
        await until("the copy did not finish") { writer.copy?.finished == true }
    }

    /// The session folder holds the CAF and the sidecar of each of `stems`, and the copy folder
    /// holds the same names with the same bytes.
    func expectSameFiles(_ stems: [String]) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: session.path).sorted()
        #expect(names == stems.flatMap { ["\($0).caf", "\($0).sidecar"] }.sorted())
        #expect(try FileManager.default.contentsOfDirectory(atPath: copy.path).sorted() == names)
        for name in names {
            let same =
                try Data(contentsOf: session.appending(path: name)) == Data(contentsOf: copy.appending(path: name))
            #expect(same, "\(name) differs")
        }
    }

    // MARK: C1: the copy has the same files

    /// Each take of `Take` gives a copy with the same file names and bytes as the session.
    /// Controls: a copy that gets no `endSegment` misses the third segment of the layout take; a
    /// copy `TrackSegments` that does not route the last channels holds the input channel of the
    /// app take.
    @Test(arguments: Take.allCases)
    func theCopyHasTheSameFiles(take: Take) async throws {
        switch take {
        case .plain:
            let hal = TestHAL([duo])
            let writer = writer(duo, hal, copy: setup())
            let input = SyntheticInput(hal, "duo")
            var clock = DeviceClock()
            input.play(records(&clock, 2))
            await input.wait()
            await finish(writer)
            try expectSameFiles(["take1-1-1", "take1-2-1"])
        case .layout:
            try await layoutTake()
        case .lostAndBack, .otherRate:
            try await lostTake(backAt: take == .otherRate ? 44_100 : 48_000)
        case .app:
            try await appTake()
        }
    }

    /// Two layout events: one to two mono buffers, then one with the same layout. Each event ends
    /// the segments.
    func layoutTake() async throws {
        let hal = TestHAL([duo])
        let writer = writer(duo, hal, copy: setup())
        let input = SyntheticInput(hal, "duo")
        var clock = DeviceClock()
        input.play(records(&clock, 0.5))
        await input.wait()
        await drained(hal, "duo")
        for _ in 0..<2 {
            writer.post(.layout([1, 1]), from: hal.current("duo"))
            // A queue barrier: the event acts before the next records.
            await writer.started()
            input.play(records(&clock, 0.5, [[0.25], [0.75]]))
            await input.wait()
            await drained(hal, "duo")
        }
        await finish(writer)
        try expectSameFiles(["take1-1-1", "take1-1-2", "take1-1-3", "take1-2-1", "take1-2-2", "take1-2-3"])
    }

    /// The device is lost and comes back at `rate`.
    func lostTake(backAt rate: Double) async throws {
        let hal = TestHAL([duo])
        let writer = writer(duo, hal, copy: setup())
        let input = SyntheticInput(hal, "duo")
        var clock = DeviceClock()
        input.play(records(&clock, 0.5))
        await input.wait()
        let id = try #require(hal.current("duo")?.id)

        hal.set("duo", id: nil)
        writer.post(.alive(false), from: hal.current("duo"))
        await until("duo is not lost") { log.states(arm: 1).last == .deviceLost }
        let back = try #require(
            InputDevice(
                uid: "duo", name: "Duo", nominalRate: rate, availableRates: [rate...rate], channelsPerBuffer: [2],
                latency: 0))
        hal.set("duo", id: id, device: back)
        await until("duo did not come back") { log.states(arm: 1).last == .recording }
        clock.sampleTime = 0
        clock.headerRate = rate
        clock.realRate = rate
        input.play(records(&clock, 0.5))
        await input.wait()
        await finish(writer)

        try expectSameFiles(["take1-1-1", "take1-1-2", "take1-2-1", "take1-2-2"])
        let sidecar = try #require(try Sidecar.decode(Data(contentsOf: copy.appending(path: "take1-1-2.sidecar"))))
        #expect(sidecar.header.availableRates == [rate...rate])
    }

    /// An app source whose aggregate has 1 input channel before the 2 channels of the tap: t1
    /// and t2 record the tap (probe P13).
    func appTake() async throws {
        let zoom = "us.zoom.xos"
        let uid = "app:us.zoom.xos"
        let hal = TestHAL([])
        hal.setApp(
            zoom,
            AppFound(
                key: AppKey(processes: [41], output: "BuiltInSpeakerDevice"), output: "BuiltInSpeakerDevice",
                device: InputDevice(
                    uid: uid, name: zoom, nominalRate: 48_000, availableRates: [48_000...48_000],
                    channelsPerBuffer: [1, 2], latency: 0)!,
                playing: true))
        let device = InputDevice(
            uid: uid, name: "zoom.us", nominalRate: 48_000, availableRates: [48_000...48_000],
            channelsPerBuffer: [2], latency: 0)!
        let writer = writer(device, hal, app: zoom, copy: setup())
        let input = SyntheticInput(hal, uid)
        var clock = DeviceClock()
        input.play(records(&clock, 0.5, [[0.5], [0.25, 0.75]]))
        await input.wait()
        await finish(writer)

        try expectSameFiles(["take1-1-1", "take1-2-1"])
        let t1 = try readAudio(copy.appending(path: "take1-1-1.caf")).samples
        #expect(!t1.isEmpty && t1.allSatisfy { $0 == 0.25 }, "the copy t1 holds the first tap channel")
    }

    // MARK: C3: a blocked copy loses no session frame

    /// The copy gate stays closed for 5 s of records: the session loses no frame, the copy keeps
    /// 2 s and reports `tooSlow`. After the gate opens, 1 s more goes to a new copy segment.
    /// Control: a copy that writes on the writer queue blocks the drain, and the producer finds
    /// no ring room.
    @Test func aBlockedCopyLosesNoSessionFrame() async throws {
        let gate = Gate()
        defer { gate.open() }
        let hal = TestHAL([duo])
        let writer = writer(duo, hal, ringSeconds: 1, copy: setup(bufferSeconds: 2, gate: gate))
        let input = SyntheticInput(hal, "duo")
        var clock = DeviceClock()

        input.play(records(&clock, 5))
        await input.wait()
        await drained(hal, "duo")
        let blocked = copyLog.reports
        gate.open()
        await until("the copy did not write its buffer") { writer.copy?.heldFrames == 0 }
        input.play(records(&clock, 1))
        await input.wait()
        let gaps = await writer.finish()
        await until("the copy did not finish") { writer.copy?.finished == true }

        #expect(writer.droppedFrames == 0)
        #expect(gaps == [:])
        #expect(blocked == [.tooSlow(arm: 1), .tooSlow(arm: 2)])
        #expect(
            copyLog.reports == [
                .tooSlow(arm: 1), .tooSlow(arm: 2), .recording(arm: 1), .recording(arm: 2), .finished,
            ])
        for arm in 1...2 {
            #expect(try frames(session, "take1-\(arm)-1") == 288_000)
            #expect(try frames(copy, "take1-\(arm)-1") == 96_000)
            #expect(try frames(copy, "take1-\(arm)-2") == 48_000)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: session.path).count == 4)
        #expect(try FileManager.default.contentsOfDirectory(atPath: copy.path).count == 8)
    }

    func frames(_ folder: URL, _ stem: String) throws -> Int {
        try readAudio(folder.appending(path: "\(stem).caf")).samples.count
    }

    /// The two bounds of the copy buffer.
    enum Bound: CaseIterable, Sendable { case seconds, bytes }

    /// With the copy gate closed, the records up to the bound are kept and the next one is
    /// dropped with one `tooSlow` report for each arm on the sending queue. A `use` call past the
    /// bound is kept and reports nothing. After the gate opens, the next record ends the copy
    /// segments, and the copy queue reports `recording`; the new segment has the latency of the
    /// `use` call. Seconds: 2 s of records of 480 frames, then one of 512. Bytes: 12,288 bytes
    /// are 3 records of 512 frames of `duo`, then a fourth.
    @Test(arguments: Bound.allCases)
    func theBufferDropsOnlyPastItsBound(bound: Bound) async throws {
        let gate = Gate()
        defer { gate.open() }
        let url = copy
        let setup =
            bound == .seconds
            ? setup(bufferSeconds: 2, bufferBytes: .max, gate: gate)
            : setup(bufferSeconds: 30, bufferBytes: 12_288, gate: gate)
        let writer = SecondCopyWriter(
            segments: TrackSegments(
                device: duo, tracks: [(arm: 1, channels: .mono(1)), (arm: 2, channels: .mono(2))],
                files: TakeFiles(take: 1, folder: { url }), report: setup.segmentReport),
            setup: setup)
        let kept = bound == .seconds ? Array(repeating: 480, count: 200) : [512, 512, 512]
        var start = 0

        for record in duoRecords(kept, from: &start) { writer.send(.write(record)) }
        let atBound = copyLog.reports
        for record in duoRecords([512], from: &start) { writer.send(.write(record)) }
        let delayed = try #require(
            InputDevice(
                uid: "duo", name: "Duo", nominalRate: 48_000, availableRates: [48_000...48_000],
                channelsPerBuffer: [2], latency: 64))
        writer.send(.use(delayed))
        let afterUse = copyLog.reports
        gate.open()
        await until("the copy did not write its buffer") { writer.heldFrames == 0 }
        for record in duoRecords([480], from: &start) { writer.send(.write(record)) }
        writer.finish()
        await until("the copy did not finish") { writer.finished }

        #expect(atBound == [])
        #expect(afterUse == [.tooSlow(arm: 1), .tooSlow(arm: 2)])
        #expect(
            copyLog.reports == [
                .tooSlow(arm: 1), .tooSlow(arm: 2), .recording(arm: 1), .recording(arm: 2), .finished,
            ])
        let queues = copyLog.queues
        #expect(queues.prefix(2).allSatisfy { !$0.hasPrefix("Dirigible.SecondCopyWriter") }, "\(queues)")
        #expect(queues.dropFirst(2).allSatisfy { $0.hasPrefix("Dirigible.SecondCopyWriter") }, "\(queues)")
        for arm in 1...2 {
            #expect(try frames(copy, "take1-\(arm)-1") == kept.reduce(0, +))
            #expect(try frames(copy, "take1-\(arm)-2") == 480)
            #expect(try latency(copy, "take1-\(arm)-1") == 0)
            #expect(try latency(copy, "take1-\(arm)-2") == 64)
        }
    }

    /// Each copy setup of a take joins the copy writers of the app, and its copy writer leaves at
    /// its end, once: a second `finish` does not leave again.
    @Test func eachCopyWriterCountsForQuitUntilItEnds() async throws {
        let writers = SecondCopyWriters()
        let package = SecondCopyPackage(
            folder: copy, sessionName: "Show", take: 1, session: Session(sampleRate: 48_000), writers: 2, fault: nil)
        let copies = ["duo", "box"].map { uid in
            let setup = Studio.secondCopySetup(
                uid: uid, package: package, take: 1, environment: .test(TestHAL([duo])), report: { _ in },
                writers: writers)
            return SecondCopyWriter(
                segments: TrackSegments(
                    device: duo, tracks: [(arm: 1, channels: .mono(1))], files: setup.files,
                    report: setup.segmentReport),
                setup: setup)
        }
        #expect(writers.count == 2)

        copies[0].finish()
        copies[0].finish()
        await until("the first copy writer did not end") { copies[0].finished }
        #expect(writers.count == 1)

        copies[1].finish()
        await until("the second copy writer did not end") { copies[1].finished }
        #expect(writers.count == 0)
    }

    /// A copy folder that throws a write error gives each arm a `writeFailed` report with its
    /// errno. Control: the old catch reported ENOENT for each folder error.
    @Test func aFolderErrorReportsItsErrno() async throws {
        let setup = SecondCopySetup(
            files: TakeFiles(
                take: 1,
                folder: { () throws(SessionFileError) -> URL in
                    throw .writeFailed(step: "session.xml", errno: ENOSPC)
                }),
            bufferSeconds: 30, bufferBytes: 134_217_728, gate: nil, report: copyLog.closure, onEnd: {})
        let writer = SecondCopyWriter(
            segments: TrackSegments(
                device: duo, tracks: [(arm: 1, channels: .mono(1)), (arm: 2, channels: .mono(2))],
                files: setup.files, report: setup.segmentReport),
            setup: setup)
        var start = 0

        for record in duoRecords([480], from: &start) { writer.send(.write(record)) }
        writer.finish()
        await until("the copy did not finish") { writer.finished }

        #expect(
            copyLog.reports == [
                .writeFailed(arm: 1, status: ENOSPC), .writeFailed(arm: 2, status: ENOSPC), .finished,
            ])
    }

    /// The latency in the sidecar header of segment `stem` in `folder`.
    func latency(_ folder: URL, _ stem: String) throws -> Int? {
        try Sidecar.decode(Data(contentsOf: folder.appending(path: "\(stem).sidecar")))?.header.latency
    }

    /// Records of `duo` with `frames` each, one after the other from frame `start` of the take:
    /// channel 1 holds 0.25 and channel 2 holds 0.75.
    func duoRecords(_ frames: [Int], from start: inout Int) -> [InputRecord] {
        frames.map { count in
            defer { start += count }
            return InputRecord(
                sampleTime: Double(start), hostTimeNanos: takeStart + UInt64(start) * 1_000_000_000 / 48_000,
                frameCount: count, nominalRate: 48_000,
                buffers: [(0..<count).flatMap { _ in [Float(0.25), 0.75] }])!
        }
    }
}
