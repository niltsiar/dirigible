import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The take anchor of decision 0021 (criteria 1 to 4, 26, 29): the finalize that ends a take
/// keeps the `Recording` of the take in `Capture/take<n>.anchor`, before the save that removes
/// `<recording>`.
struct TakeAnchorTests {
    let recording = Recording(
        take: 1, playheadFrame: 96_000, takeStartHostTimeNanos: takeStart, armedTracks: ["t1", "t2"])

    func anchor(_ package: TakePackage, take: Int = 1) -> URL { package.capture.appending(path: "take\(take).anchor") }

    func temporaryFiles(_ package: TakePackage) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: package.capture.path).filter { $0.hasSuffix(".tmp") }
    }

    // MARK: The bytes

    @Test(arguments: [0, 96_000])
    func anAnchorRoundTrips(playhead: Int) throws {
        let recording = Recording(
            take: 3, playheadFrame: Frames(playhead), takeStartHostTimeNanos: takeStart, armedTracks: ["t1", "t2"])

        #expect(try TakeAnchor.decode(TakeAnchor.encode(recording), take: 3) == recording)
    }

    /// Every recording that `Session.setRecording` accepts, the reader accepts.
    @Test func aSeededRandomAnchorRoundTrips() throws {
        var random = SeededGenerator(seed: 21)
        let lengths: [Recording.Range.Length?] = [nil, .fixed, .free]
        let scalars = Array("abcXYZ019-_ .éñ😀\u{7F}\u{FFFD}".unicodeScalars)
        for _ in 0..<200 {
            var session = Session(sampleRate: 48_000)
            var tracks: [TrackID] = []
            for index in 0..<Int.random(in: 1...4, using: &random) {
                let text = (0..<Int.random(in: 0...12, using: &random)).map { _ in
                    String(scalars.randomElement(using: &random)!)
                }
                let id = TrackID("\(index)" + text.joined())
                try session.addTrack(id, name: "Track", layout: .mono)
                tracks.append(id)
            }
            let playhead = Int.random(in: 0..<Frames.limit.count, using: &random)
            let end = Frames(Int.random(in: (playhead + 1)...Frames.limit.count, using: &random))
            let length = lengths.randomElement(using: &random)!
            try session.setRecording(
                Recording(
                    take: Int.random(in: Recording.takes, using: &random), playheadFrame: Frames(playhead),
                    takeStartHostTimeNanos: UInt64.random(in: 0...UInt64.max, using: &random), armedTracks: tracks,
                    isPreRoll: Bool.random(using: &random),
                    range: length.map { Recording.Range(end: end, length: $0) }))
            let recording = try #require(session.recording)

            #expect(try TakeAnchor.decode(TakeAnchor.encode(recording), take: recording.take) == recording)
        }
    }

    /// C4: a take over a range writes version 3 and reads back whole.
    @Test(arguments: [Recording.Range.Length.fixed, .free], [false, true])
    func anAnchorKeepsItsRangeAndItsPreRoll(length: Recording.Range.Length, isPreRoll: Bool) throws {
        var take = recording
        take.isPreRoll = isPreRoll
        take.range = Recording.Range(end: 192_000, length: length)

        let bytes = TakeAnchor.encode(take)

        #expect(bytes.prefix(8) == Data("DRGANCH3".utf8))
        #expect(try TakeAnchor.decode(bytes, take: 1) == take)
    }

    /// C4: the bytes that builds with no range wrote, after the magic, for `recording`.
    @Test(arguments: [false, true]) func aTakeWithNoRangeWritesTheOldBytes(isPreRoll: Bool) {
        var take = recording
        take.isPreRoll = isPreRoll
        let record = """
            24000000010100000000770100000000000010a5d4e80000000200000002000000743102000000743243a8fba7
            """

        let bytes = TakeAnchor.encode(take)

        #expect(bytes.prefix(8) == Data((isPreRoll ? "DRGANCH2" : "DRGANCH1").utf8))
        #expect(bytes.dropFirst(8).map { String(format: "%02x", $0) }.joined() == record)
    }

    /// The bytes of a range after the track IDs of `recording`, without the last `cut` bytes, and if the
    /// anchor with them reads.
    struct RangeBytes: Sendable, CustomTestStringConvertible {
        let testDescription: String
        var preRoll: UInt8 = 0
        var end = 192_000
        var length: UInt8 = 1
        var cut = 0
        var reads = false

        var anchor: Data {
            let plain = Array(
                TakeAnchor.encode(
                    Recording(
                        take: 1, playheadFrame: 96_000, takeStartHostTimeNanos: takeStart, armedTracks: ["t1", "t2"])))
            // After the magic, the payload length, and the kind; before the hash.
            var payload = ByteWriter(bytes: Array(plain[13..<(plain.count - 4)]))
            payload.put(preRoll)
            payload.put(Int64(end))
            payload.put(length)
            return Data("DRGANCH3".utf8) + Sidecar.record(1, Array(payload.bytes.dropLast(cut)))
        }

        static let list = [
            RangeBytes(testDescription: "the first end", end: 96_001, reads: true),
            RangeBytes(testDescription: "the last end", end: 1 << 40, reads: true),
            RangeBytes(testDescription: "a cut record", cut: 1),
            RangeBytes(testDescription: "no range", cut: 10),
            RangeBytes(testDescription: "a pre-roll byte of 2", preRoll: 2),
            RangeBytes(testDescription: "a length byte of 2", length: 2),
            RangeBytes(testDescription: "an end at the start", end: 96_000),
            RangeBytes(testDescription: "an end over the limit", end: (1 << 40) + 1),
        ]
    }

    @Test(arguments: RangeBytes.list) func aDamagedAnchorOfVersion3IsRefused(bytes: RangeBytes) throws {
        let read = try TakeAnchor.decode(bytes.anchor, take: 1)

        #expect(read?.range == (bytes.reads ? Recording.Range(end: Frames(bytes.end), length: .free) : nil))
        #expect((read != nil) == bytes.reads)
    }

    enum Damage: String, CaseIterable, CustomTestStringConvertible {
        case badMagic, shortByOne, flippedHashByte, trailingByte, takeZero, takeNotTheName, negativePlayhead
        case controlCharacterInTrackID
        var testDescription: String { rawValue }
    }

    /// The bytes and the take number of the file name for each damaged form.
    func damaged(_ damage: Damage) -> (bytes: Data, take: Int) {
        let good = TakeAnchor.encode(recording)
        var changed = recording
        switch damage {
        case .badMagic: return (Data("X".utf8) + good.dropFirst(), 1)
        case .shortByOne: return (good.dropLast(), 1)
        case .flippedHashByte:
            var bytes = good
            bytes[bytes.count - 1] ^= 0xFF
            return (bytes, 1)
        case .trailingByte: return (good + [0], 1)
        case .takeZero:
            changed.take = 0
            return (TakeAnchor.encode(changed), 0)
        case .takeNotTheName: return (good, 2)
        case .negativePlayhead:
            changed.playheadFrame = Frames(-1)
            return (TakeAnchor.encode(changed), 1)
        case .controlCharacterInTrackID:
            changed.armedTracks = ["t1", "t\u{1}"]
            return (TakeAnchor.encode(changed), 1)
        }
    }

    @Test(arguments: Damage.allCases)
    func theReaderRefusesADamagedAnchor(damage: Damage) throws {
        let (bytes, take) = damaged(damage)

        #expect(try TakeAnchor.decode(bytes, take: take) == nil)
    }

    /// Decision 0024 P3 and P9: digit 4 is a newer anchor; digit 0 and a byte that is not a
    /// digit are damaged.
    @Test func aNewerAnchorIsNewer() throws {
        let package = try TakePackage.twoTracks()
        for (digit, expected) in [("4", .failure(NewerFormat(version: 4))), ("0", nil), ("X", nil)]
            as [(String, Result<Recording, NewerFormat>?)]
        {
            try TakeAnchor.encode(recording).write(to: anchor(package))
            try setMagicDigit(anchor(package), digit)

            #expect(try TakeAnchor.read(take: 1, in: package.url) == expected, "digit \(digit)")
        }
    }

    /// Decision 0024 P4: the finalize of a take whose anchor a newer build wrote places the
    /// segments from `<recording>`, ends the take, and keeps the anchor bytes.
    @Test func aFinalizeKeepsANewerAnchor() async throws {
        let package = try TakePackage.twoTracks()
        try TakeAnchor.encode(recording).write(to: anchor(package))
        try setMagicDigit(anchor(package), "4")
        let bytes = try Data(contentsOf: anchor(package))

        let outcome = await completeTake(of: try package.read(), lock: try PackageLock(package.url))

        #expect(outcome.error == nil)
        #expect(try package.read().recording == nil)
        #expect(try package.read().tracks.map { $0.clips.map(\.id.rawValue) } == [["take1-1-1"], ["take1-2-1"]])
        #expect(try Data(contentsOf: anchor(package)) == bytes)
        #expect(try temporaryFiles(package) == [])
    }

    /// Decision 0024 P4: an anchor that does not read is not written over. The take stays
    /// pending, and no WAV is written before the fault.
    @Test func aFinalizeWithAnUnreadableAnchorStaysPending() async throws {
        let package = try TakePackage.twoTracks()
        try TakeAnchor.encode(recording).write(to: anchor(package))
        try setMagicDigit(anchor(package), "4")
        let bytes = try Data(contentsOf: anchor(package))
        chmod(anchor(package).path, 0o000)

        let outcome = await completeTake(of: try package.read(), lock: try PackageLock(package.url))

        chmod(anchor(package).path, 0o644)
        #expect(outcome.error == .finalize(.readFailed(file: "Capture/take1.anchor", errno: EACCES)))
        #expect(try package.read().recording == recording)
        #expect(try Data(contentsOf: anchor(package)) == bytes)
        #expect(!FileManager.default.fileExists(atPath: package.url.appending(path: "Clips/take1-1-1.wav").path))
    }

    // MARK: The file

    /// Criterion 1, the stop path: `startTake` with the test HAL, then `stopRecording`.
    @Test @MainActor func aFinishedTakeLeavesItsAnchor() async throws {
        let folder = try TemporaryFolder()
        let url = folder.url.appending(path: "Show.dirigible")
        let mic = InputDevice(
            uid: "mic", name: "USB Mic", nominalRate: 48_000, availableRates: [48_000...48_000],
            channelsPerBuffer: [1], latency: 48)!
        let box = InputDevice(
            uid: "box", name: "Box", nominalRate: 48_000, availableRates: [48_000...48_000],
            channelsPerBuffer: [1], latency: 0)!
        try await offMainActor {
            var session = Session(sampleRate: 48_000)
            try session.addTrack("t1", name: "Host", layout: .mono)
            try session.addTrack("t2", name: "Guest", layout: .mono)
            try session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: "t1")
            try session.setRoute(Route.device(uid: "box", channels: .mono(1)), track: "t2")
            try session.write(to: url)
        }
        let studio = try await Studio.open(url)
        let hal = TestHAL([mic, box])
        studio.environment = .test(hal)
        _ = try await studio.startTake(
            armed: ["t1", "t2"], devices: [mic, box], playhead: 96_000, hostTimeNanos: takeStart)
        for uid in ["mic", "box"] {
            let input = SyntheticInput(hal, uid)
            input.play(records([sine(seconds: 1, rate: 48_000)], layout: [1], rate: 48_000))
            await input.wait()
        }

        try await studio.stopRecording()

        #expect(studio.pendingTake == nil)
        #expect(try TakeAnchor.read(take: 1, in: url) == .success(recording))
    }

    @Test func aFinalizeThatThrowsLeavesNoAnchor() async throws {
        let package = try TakePackage.twoTracks()
        let clips = package.url.appending(path: "Clips")
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        chmod(clips.path, 0o500)
        defer { chmod(clips.path, 0o755) }

        let outcome = await completeTake(of: try package.read(), lock: try PackageLock(package.url))

        guard case .finalize(.writeFailed) = outcome.error else {
            Issue.record("Expected a write error, got \(String(describing: outcome.error))")
            return
        }
        #expect(!FileManager.default.fileExists(atPath: anchor(package).path))
        #expect(try package.read().recording == recording)
    }

    /// Criterion 2: the anchor is the only record of the arm-to-track map after the save, so a
    /// fault of its write keeps the take pending, as a `Clips/` fault does. A read-only `Capture/`
    /// refuses the temporary anchor file; the read before it finds no anchor (ENOENT).
    @Test func anAnchorWriteFaultKeepsTheTakePending() async throws {
        let package = try TakePackage.twoTracks()
        chmod(package.capture.path, 0o555)
        defer { chmod(package.capture.path, 0o755) }

        let studio = try await Studio.open(package.url)

        #expect(await studio.takeError == .finalize(.writeFailed(file: "Capture/take1.anchor", status: EACCES)))
        #expect(await studio.pendingTake?.take == 1)
        #expect(try package.read().recording == recording)
        #expect(try temporaryFiles(package) == [])

        chmod(package.capture.path, 0o755)
        try await studio.retryFinalize()

        #expect(await studio.pendingTake == nil)
        #expect(await studio.session.tracks.map(\.clips.count) == [1, 1])
        #expect(try TakeAnchor.read(take: 1, in: package.url) == .success(recording))
    }

    /// Criterion 4: a crash after the anchor rename and before the save. The recovery writes the
    /// same anchor again and gives the session of one run. Criterion 1, the open path: the one run
    /// writes the anchor at `Studio.open`.
    @Test func aRecoveryAfterTheAnchorWriteGivesTheSameResult() async throws {
        let crashed = try TakePackage.twoTracks()
        let control = try TakePackage.twoTracks()
        try TakeAnchor.write(recording, in: crashed.url)
        #expect(try crashed.read().recording == recording)

        let recovered = try await Studio.open(crashed.url)
        let oneRun = try await Studio.open(control.url)

        #expect(await recovered.pendingTake == nil)
        #expect(await recovered.session == oneRun.session)
        #expect(try Data(contentsOf: anchor(crashed)) == Data(contentsOf: anchor(control)))
        #expect(try Data(contentsOf: anchor(crashed)) == TakeAnchor.encode(recording))
    }

    /// Criterion 26: a temporary anchor file that a crash left does not block the next finalize.
    @Test func aLeftoverTemporaryAnchorDoesNotBlockTheFinalize() async throws {
        let package = try TakePackage.twoTracks()
        try Data("junk from a crash".utf8).write(to: package.capture.appending(path: ".take1.anchor.tmp"))

        let outcome = await completeTake(of: try package.read(), lock: try PackageLock(package.url))

        #expect(outcome.error == nil)
        #expect(try package.read().recording == nil)
        #expect(try TakeAnchor.read(take: 1, in: package.url) == .success(recording))
        #expect(try temporaryFiles(package) == [])
    }

    /// Criterion 29: only ENOENT and refused bytes mean "no anchor"; another errno throws.
    @Test func anUnreadableAnchorThrows() throws {
        let package = try TakePackage.twoTracks()
        try TakeAnchor.write(recording, in: package.url)
        try Data("not an anchor".utf8).write(to: anchor(package, take: 3))
        chmod(anchor(package).path, 0o000)
        defer { chmod(anchor(package).path, 0o644) }

        #expect(throws: FinalizeError.readFailed(file: "Capture/take1.anchor", errno: EACCES)) {
            try TakeAnchor.read(take: 1, in: package.url)
        }
        #expect(try TakeAnchor.read(take: 2, in: package.url) == nil)
        #expect(try TakeAnchor.read(take: 3, in: package.url) == nil)
    }

    /// C21: an anchor that is a FIFO is a read fault of its take, and its open does not wait for a
    /// writer. The open of a session refuses such an anchor first, so the test reads the anchors.
    @Test func aFIFOAnchorFailsAtOnce() async throws {
        let package = try TakePackage.twoTracks()
        try makeFIFO(at: anchor(package))
        let url = package.url

        let value = await valueWithNoWriter(of: anchor(package)) { TakeAnchors.result(url) }
        let read = try #require(value)

        guard case .success(let anchors) = read, case .failure(.readFailed(let file, _)) = anchors[1] else {
            Issue.record("no read fault for take 1: \(read)")
            return
        }
        #expect(file == "Capture/take1.anchor")
        #expect(anchors.count == 1)
    }
}
