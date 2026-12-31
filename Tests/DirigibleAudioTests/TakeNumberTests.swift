import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// A take number is never reused in a package (criterion 16).
struct TakeNumberTests {
    let folder: TemporaryFolder
    var package: URL { folder.url.appending(path: "Show.dirigible") }

    init() throws {
        folder = try TemporaryFolder()
        for name in ["Capture", "Clips"] {
            try FileManager.default.createDirectory(
                at: package.appending(path: name), withIntermediateDirectories: true)
        }
    }

    func touch(_ path: String) {
        FileManager.default.createFile(atPath: package.appending(path: path).path, contents: nil)
    }

    @Test func idsInTheSessionCount() throws {
        var session = Session(sampleRate: 48_000)
        try session.addCapture(
            Capture(
                id: "take3-1-1", deviceUID: "usb-1", deviceName: "Mic", hostTimeNanos: 0, sampleTime: 0,
                nominalSampleRate: 48_000, measuredSampleRate: 48_000, latency: 0))
        #expect(try SegmentName.nextTake(in: package, session: session) == 4)

        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 100))
        try session.addTrack("t1", name: "A", layout: .mono)
        try session.place(Clip(id: "take9-1-1@48000", file: "f", start: 0, offset: 0, length: 100), on: "t1")
        #expect(try SegmentName.nextTake(in: package, session: session) == 10)

        try session.setRecording(Recording(take: 7, playheadFrame: 0, takeStartHostTimeNanos: 0, armedTracks: []))
        #expect(try SegmentName.nextTake(in: package, session: session) == 10)
        try session.setRecording(Recording(take: 12, playheadFrame: 0, takeStartHostTimeNanos: 0, armedTracks: []))
        #expect(try SegmentName.nextTake(in: package, session: session) == 13)
    }

    /// The name of a take or of an import becomes a clip ID, and a swap can bring back the clip of a reading
    /// (decision 0090).
    @Test func aNewNameAvoidsTheClipIDsOfTheReadings() throws {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 100))
        let clip = Clip(id: "take9-1-1", file: "f", start: 0, offset: 0, length: 100)
        session.passages = [
            try Passage(
                id: "take-2-1", layout: .mono, playing: 1, readings: [Reading(number: 1, length: 100, clips: [clip])],
                files: session.files)
        ]

        #expect(try SegmentName.nextTake(in: package, session: session) == 10, "a new take")
        let source = URL(filePath: "/x/take9-1-1.wav")
        let stem = importStem(of: source, in: session, package: package, taken: [])
        #expect(stem == "take9-1-1 2", "a new import")
    }

    /// A `Capture/` that does not list hides the takes that it holds. Control: the same folder with
    /// read access gives take 2.
    @Test func aCaptureFolderThatDoesNotListGivesNoTakeNumber() throws {
        touch("Capture/take1-1-1.caf")
        let capture = package.appending(path: "Capture").path
        try #require(chmod(capture, 0o300) == 0)
        defer { chmod(capture, 0o755) }

        #expect(throws: SessionFileError.unreadableItem("Capture", errno: EACCES)) {
            try SegmentName.nextTake(in: package, session: Session(sampleRate: 48_000))
        }

        try #require(chmod(capture, 0o755) == 0)
        #expect(try SegmentName.nextTake(in: package, session: Session(sampleRate: 48_000)) == 2)
    }

    /// Decision 0024 P10: a file of a newer build keeps its take number. A name counts when
    /// `take`, 1 to 9 digits with no leading zero, and then a byte that is not a digit start it.
    @Test(arguments: [
        ("Capture/take7-1-1.future", 8), ("Clips/take12x", 13), ("Capture/takes3", 1), ("Capture/take05.anchor", 1),
    ])
    func anUnknownTakeFileKeepsItsNumber(name: String, next: Int) throws {
        touch(name)
        #expect(try SegmentName.nextTake(in: package, session: Session(sampleRate: 48_000)) == next)
    }
}
