import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Which pool files a package job converts, and how it counts them (decision 0072, run criteria
/// C10, C12, and C13).
extension PackageArchiveTests {
    /// A drift fix can write a WAV that is longer than its pool entry, and the media check accepts
    /// it. The archive converts it, and the unarchive gives back each of its frames. Fail value:
    /// the archive keeps it as damaged.
    @Test func anArchiveConvertsAWAVLongerThanItsEntry() throws {
        let fixture = try ArchiveFixture()
        var session = Session(sampleRate: ArchiveFixture.rate)
        try session.addFile(try fixture.addWAV("long.wav", frames: 30_001, length: 30_000, seed: 1))
        let data = try wavData(fixture.url("Clips/long.wav"))

        let report = try archivePackage(&session, in: fixture.package, save: fixture.save)

        try #require(report.converted == ["long.wav"], "\(report)")
        #expect(try fixture.names() == ["long.flac"])
        #expect(try unarchivePackage(&session, in: fixture.package, save: fixture.save).converted == ["long.wav"])
        #expect(try wavData(fixture.url("Clips/long.wav")) == data, "each frame of the WAV comes back")
    }

    /// The pool entry `foo.flac` of other audio next to the missing pool WAV `foo.wav`, as an older
    /// build or a hand edit saved them: no job converts, unlinks, or counts that FLAC for the WAV
    /// entry. Fail value: the unarchive converts the FLAC of the other entry to `foo.wav` and
    /// unlinks it.
    @Test func noJobConvertsTheFLACOfAnotherPoolEntry() throws {
        let fixture = try ArchiveFixture()
        let other = try fixture.addWAV("other.wav", seed: 2)
        #expect(try archiveClip(other, in: fixture.package, rate: ArchiveFixture.rate))
        try FileManager.default.moveItem(at: fixture.url("Clips/other.flac"), to: fixture.url("Clips/foo.flac"))
        var session = Session(sampleRate: ArchiveFixture.rate)
        try session.addFile(AudioFile(id: "a", path: "foo.wav", layout: .mono, length: 30_000))
        try session.addFile(AudioFile(id: "b", path: "other.flac", layout: .mono, length: 30_000))
        _ = try fixture.save(session)
        // An edit refuses a pool path at the FLAC name of a pool WAV, and the reader keeps one.
        let xml = try String(contentsOf: fixture.url("session.xml"), encoding: .utf8)
        try xml.replacingOccurrences(of: #"path="other.flac""#, with: #"path="foo.flac""#)
            .write(to: fixture.url("session.xml"), atomically: true, encoding: .utf8)
        session = try fixture.stored()
        try #require(Set(session.files.values.map(\.path)) == ["foo.wav", "foo.flac"])
        let flac = try fixture.contents(of: ["Clips/foo.flac"])

        let report = try unarchivePackage(&session, in: fixture.package, save: fixture.save)

        try #require(report.converted.isEmpty, "\(report)")
        #expect(report.kept == ["foo.wav": .missing, "foo.flac": .notWAV], "\(report)")
        #expect(try fixture.contents(of: ["Clips/foo.flac"]) == flac)
        let archive = try archivePackage(&session, in: fixture.package, save: fixture.save)
        #expect(archive.kept == ["foo.wav": .missing, "foo.flac": .notWAV] && archive.converted.isEmpty, "\(archive)")
        #expect(try fixture.names() == ["foo.flac"] && fixture.contents(of: ["Clips/foo.flac"]) == flac)
        #expect(try fixture.stored().archive == nil)

        try fixture.addWAV("foo.wav", seed: 3)
        let wav = try fixture.contents(of: ["Clips/foo.wav"])
        let present = try archivePackage(&session, in: fixture.package, save: fixture.save)
        let reason = present.kept["foo.wav"]
        #expect(present.converted.isEmpty && reason != nil && reason != .missing, "\(present)")
        #expect(try fixture.contents(of: ["Clips/foo.flac", "Clips/foo.wav"]) == flac.merging(wav) { $1 })
    }

    /// A prune and a command that reads samples unarchive with no `removeTemporaryFiles` before it.
    /// The step removes the empty WAV of a crash itself.
    @Test func theStepOfACommandRemovesTheEmptyWAV() throws {
        let fixture = try ArchiveFixture()
        var session = Session(sampleRate: ArchiveFixture.rate)
        try session.addFile(try fixture.addWAV("a.wav", seed: 1))
        let wav = fixture.url("Clips/a.wav")
        let data = try wavData(wav)
        _ = try fixture.save(session)
        _ = try archivePackage(&session, in: fixture.package, save: fixture.save)
        try Data().write(to: wav)
        var lines: [String] = []

        try PackageLock.withLock(fixture.package, locked: ArchiveFault.file) { lock throws(ArchiveFault) in
            let before = session
            try unarchiveForWrite(&session, before: before, in: fixture.package, under: lock) { lines.append($0) }
        }

        #expect(lines == ["unarchive: 100%"], "no FLAC is damaged")
        #expect(try fixture.names() == ["a.wav"])
        #expect((try? wavData(wav)) == data, "the samples of the first WAV")
        #expect(try fixture.stored().archive == nil)
    }

    /// Where a disk fault stops an archive of `a.wav` and `b.wav`, and if the attribute stays.
    enum StoppedArchive: CaseIterable {
        case noFileConverted, oneFileConverted, theWAVIsGone, bothFilesStay, markedBefore, theSaveFails

        var keepsTheAttribute: Bool { self != .noFileConverted }
    }

    /// An archive that a fault stops with no FLAC saves the session with no attribute, so the user can
    /// start the archive again. The job always throws the first fault.
    @Test(arguments: StoppedArchive.allCases)
    func aStoppedArchiveWithNoFLACHasNoAttribute(stop: StoppedArchive) throws {
        let fixture = try ArchiveFixture()
        var session = Session(sampleRate: ArchiveFixture.rate)
        for name in ["a.wav", "b.wav"] { try session.addFile(try fixture.addWAV(name, seed: 1)) }
        if stop == .markedBefore { session.archive = .flac }
        _ = try fixture.save(session)
        let failing = stop == .oneFileConverted ? "b.wav" : "a.wav"
        var seams = ArchiveSeams()
        seams.archive = { file, package, rate, isStopped throws(ClipArchiveFault) in
            guard file.path == failing else {
                return try archiveClip(file, in: package, rate: rate, isCancelled: isStopped)
            }
            if stop == .theWAVIsGone {
                _ = try archiveClip(file, in: package, rate: rate, isCancelled: isStopped)
            }
            if stop == .bothFilesStay {
                _ = try archiveClip(file, in: package, rate: rate, after: { step, _ in step != .renamed })
            }
            throw .write(file: file.path, errno: EIO)
        }
        var saves = 0

        #expect(throws: ArchiveFault.clip(.write(file: failing, errno: EIO))) {
            try archivePackage(
                &session, in: fixture.package, progress: { _ in }, isStopped: { false },
                save: { value throws(SessionFileError) in
                    saves += 1
                    if stop == .theSaveFails, saves == 2 { throw .writeFailed(step: "test", errno: EIO) }
                    return try fixture.save(value)
                }, seams: seams)
        }

        #expect((try fixture.stored().archive == .flac) == stop.keepsTheAttribute)
        #expect((session.archive == .flac) == stop.keepsTheAttribute, "the session in memory is the saved one")
        #expect(stop != .theSaveFails || saves == 2, "the job tries the save")
    }

    /// The Apple FLAC encoder refuses a rate over the FLAC limit of 655,350 Hz ('fmt?', probe
    /// `probes/fix-codec-rate` of run 2026-11-04-flac-archive). A codec status is no POSIX I/O
    /// fault: each WAV stays as damaged, and the job goes on to the next file. Fail value: the job
    /// stops at the first file with the codec status as an errno.
    @Test func anEncoderRefusalKeepsEachWAVAndTheJobGoesOn() throws {
        let fixture = try ArchiveFixture()
        let rate = 700_000
        var session = Session(sampleRate: rate)
        try session.addFile(try fixture.addWAV("a.wav", rate: rate, seed: 1))
        try session.addFile(try fixture.addWAV("b.wav", rate: rate, seed: 2))
        _ = try fixture.save(session)
        let wavs = try fixture.contents(of: ["Clips/a.wav", "Clips/b.wav"])
        var report = ArchiveReport()
        var fault: ArchiveFault?

        do throws(ArchiveFault) {
            report = try archivePackage(&session, in: fixture.package, save: fixture.save)
        } catch {
            fault = error
        }

        try #require(fault == nil, "\(String(describing: fault))")
        #expect(report.kept == ["a.wav": .damaged(frames: 30_000), "b.wav": .damaged(frames: 30_000)], "\(report)")
        #expect(try fixture.contents(of: ["Clips/a.wav", "Clips/b.wav"]) == wavs)
        #expect(try fixture.names() == ["a.wav", "b.wav"], "no FLAC and no temporary file")
    }
}
