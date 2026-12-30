import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C19: the turn of the job removes a CAF only when `session` is the session on the disk and the
/// files are the ones that the job read. Each case counts the flushes of the removal: each
/// removal flushes before its unlink.
extension RawSweepTests {
    /// Opens `package` with the job held at `at`, and counts the flushes of the removal.
    static func held(
        _ package: TakePackage, at: RawSweepStep, log: DiagnosticLog = .disabled
    ) async throws -> (Studio, Hold, StepCounter) {
        let studio = try await Studio.open(package.url, log: log)
        let (hold, flushes) = (Hold(at: at), StepCounter())
        hold.attach(studio)
        studio.environment.rawFlush = {
            _ = flushes.next()
            return fullFlush(path: $0)
        }
        await hold.entered()
        return (studio, hold, flushes)
    }

    /// One edit of `studio` that throws the error of `body` as `.session`.
    static func edit(_ studio: Studio, _ body: (inout Session) throws(SessionError) -> Void) throws(StudioError) {
        let refused: (StudioError) -> StudioError = { $0 }
        try studio.edit(agent: nil, refused: refused) { session throws(StudioError) in
            do throws(SessionError) { try body(&session) } catch { throw .session(error) }
        }
    }

    static func deleteClips(_ studio: Studio) throws(StudioError) {
        let clips = studio.session.tracks.flatMap(\.clips).map(\.id)
        try edit(studio) { session throws(SessionError) in try session.removeClips(clips) }
    }

    /// C19 (1): a clip delete during the read. Its save ends before the turn, so the gate in the
    /// turn sees the segment unplaced.
    @Test func aClipDeleteDuringABlockedReadKeepsTheCAF() async throws {
        let (package, _) = try await Self.oldTake()
        let (studio, hold, flushes) = try await Self.held(package, at: .block(2))
        defer { hold.open() }

        try Self.deleteClips(studio)
        await studio.serialized {}
        hold.open()
        await studio.rawSweep

        #expect(Self.hasCAF(package) && flushes.calls == 0, "flushes: \(flushes.calls)")
        await studio.settle()
    }

    /// C19 (2): another file replaces the WAV after the read, with the same bytes. The gate passes
    /// in the turn, and the new inode keeps the CAF with one `raw` line.
    @Test func aWAVReplacedAfterTheReadKeepsTheCAF() async throws {
        let (package, _) = try await Self.oldTake()
        let logs = package.folder.url.appending(path: "logs")
        let log = startLog(in: logs)
        let (studio, hold, flushes) = try await Self.held(package, at: .turn, log: log)
        defer { hold.open() }

        let wav = package.url.appending(path: "Clips/\(Self.segment.stem).wav")
        let copy = package.url.appending(path: "Clips/copy.wav")
        try FileManager.default.copyItem(at: wav, to: copy)
        try #require(rename(copy.path, wav.path) == 0)
        hold.open()
        await studio.rawSweep

        #expect(Self.hasCAF(package) && flushes.calls == 0, "flushes: \(flushes.calls)")
        let raw = TakeLogTests.lines(log, in: logs).filter { $0.contains("\traw\t") }
        #expect(raw.count == 1 && raw.first?.contains("changed") == true, "raw lines: \(raw)")
        await studio.settle()
    }

    /// C19 (5): an Undo of a clip delete during the save of a prune. The job has its turn before
    /// the save of the Undo, while the disk has no clip.
    @Test func anUndoDuringAPruneSaveKeepsTheCAF() async throws {
        let (package, _) = try await Self.oldTake()
        let (studio, hold, flushes) = try await Self.held(package, at: .turn)
        defer { hold.open() }
        try Self.deleteClips(studio)
        await studio.serialized {}
        let scan = try await Self.strayFile(in: package, of: studio)
        let (save, saving) = (studio.environment.saveSession, AsyncGate())
        defer { saving.open() }
        studio.environment.saveSession = { session, lock throws(SessionFileError) in
            await saving.wait()
            return try await save(session, lock)
        }

        let prune = Task { try await studio.removeUnusedFiles(scan) }
        await saving.entered()
        hold.open()
        await until("the job does not wait for its turn") { studio.writesWaiting == 1 }
        try studio.undo()
        saving.open()
        let report = try await prune.value
        for moved in report.moved { try? FileManager.default.removeItem(at: moved.trashURL) }
        await studio.rawSweep
        await studio.serialized {}

        #expect(Self.hasCAF(package) && flushes.calls == 0, "flushes: \(flushes.calls)")
        #expect(try package.read().tracks.flatMap(\.clips).count == 1, "the Undo save has the clip")
        await studio.settle()
    }

    /// An Undo of a clip delete during the save of a prune, and the save of the Undo fails before
    /// the turn of the job. The prune saved no clip, so its revision is not the one of the Undo.
    @Test func aFailedSaveOfAnUndoDuringAPruneKeepsTheCAF() async throws {
        let (package, _) = try await Self.oldTake()
        let (studio, hold, flushes) = try await Self.held(package, at: .turn)
        defer { hold.open() }
        try Self.deleteClips(studio)
        await studio.serialized {}
        let scan = try await Self.strayFile(in: package, of: studio)
        let (save, saving, saves) = (studio.environment.saveSession, AsyncGate(), StepCounter { $0 > 1 })
        defer { saving.open() }
        studio.environment.saveSession = { session, lock throws(SessionFileError) in
            await saving.wait()
            if saves.next() { throw .writeFailed(step: "test", errno: EIO) }
            return try await save(session, lock)
        }

        let prune = Task { try await studio.removeUnusedFiles(scan) }
        await saving.entered()
        try studio.undo()
        hold.open()
        await until("the job does not wait for its turn") { studio.writesWaiting == 2 }
        saving.open()
        for moved in try await prune.value.moved { try? FileManager.default.removeItem(at: moved.trashURL) }
        await studio.rawSweep

        #expect(studio.saveError != nil, "the save of the Undo fails")
        #expect(try package.read().tracks.flatMap(\.clips).isEmpty, "the disk has no clip")
        #expect(Self.hasCAF(package) && flushes.calls == 0, "flushes: \(flushes.calls)")
        studio.environment.saveSession = save
        await studio.settle()
    }

    /// A prune with no edit during its save has the saved revision, so the job removes the CAF of
    /// the clip that stays.
    @Test func aPruneWithNoEditLetsTheSweepRemoveTheCAF() async throws {
        let (package, _) = try await Self.oldTake()
        let (studio, hold, _) = try await Self.held(package, at: .turn)
        defer { hold.open() }
        let scan = try await Self.strayFile(in: package, of: studio)

        let report = try await studio.removeUnusedFiles(scan)
        for moved in report.moved { try? FileManager.default.removeItem(at: moved.trashURL) }
        try #require(report.moved.count == 1 && Self.hasCAF(package), "the prune ends before the turn")
        hold.open()
        await studio.rawSweep

        #expect(!Self.hasCAF(package), "the sweep removes the CAF after the prune")
        await studio.settle()
    }

    /// Puts a WAV that no pool file names in `package`, and gives the scan that lists only it.
    static func strayFile(in package: TakePackage, of studio: Studio) async throws -> UnusedFiles {
        let stray = "stray-\(UUID().uuidString).wav"
        try Data(count: 8).write(to: package.url.appending(path: "Clips/\(stray)"))
        let scan = try await studio.unusedFiles()
        try #require(scan.items.map(\.path) == [stray], "the prune lists only the stray file")
        return scan
    }

    /// C19 (6): an Undo of a clip delete during the save of that delete, and the save of the Undo
    /// fails. The saved revision is the revision at the start of the delete save, not at its end.
    @Test func aFailedSaveOfAnUndoDuringASaveKeepsTheCAF() async throws {
        let (package, _) = try await Self.oldTake()
        let (studio, hold, flushes) = try await Self.held(package, at: .turn)
        defer { hold.open() }
        let (save, saving, saves) = (studio.environment.saveSession, AsyncGate(), StepCounter { $0 > 1 })
        defer { saving.open() }
        studio.environment.saveSession = { session, lock throws(SessionFileError) in
            await saving.wait()
            if saves.next() { throw .writeFailed(step: "test", errno: EIO) }
            return try await save(session, lock)
        }

        try Self.deleteClips(studio)
        await saving.entered()
        try studio.undo()
        hold.open()
        await until("the job does not wait for its turn") { studio.writesWaiting == 2 }
        saving.open()
        await studio.rawSweep

        #expect(studio.saveError != nil, "the save of the Undo fails")
        #expect(Self.hasCAF(package) && flushes.calls == 0, "flushes: \(flushes.calls)")
        studio.environment.saveSession = save
        await studio.settle()
    }

    /// C19 (7): another finalize record replaces the record of the sidecar after the read, with
    /// the same inode and size. The removal keeps the CAF with one `raw` line.
    @Test func aSidecarRecordReplacedAfterTheReadKeepsTheCAF() async throws {
        let (package, record) = try await Self.oldTake()
        let sidecar = package.capture.appending(path: Self.segment.sidecarName)
        try #require(Sidecar.append(record, toSidecarAt: sidecar) == nil)
        let logs = package.folder.url.appending(path: "logs")
        let log = startLog(in: logs)
        let (studio, hold, _) = try await Self.held(package, at: .turn, log: log)
        defer { hold.open() }

        let identity = try #require(FileIdentity(path: sidecar.path))
        var other = record
        other.conversionGain = try #require(Gain(dB: record.conversionGain.dB - 1))
        try #require(truncate(sidecar.path, off_t(identity.size) - off_t(Sidecar.encode(record).count)) == 0)
        try #require(Sidecar.append(other, toSidecarAt: sidecar) == nil)
        try #require(FileIdentity(path: sidecar.path) == identity, "the same inode and size")
        hold.open()
        await studio.rawSweep

        #expect(Self.hasCAF(package), "the CAF stays for a sidecar with another record")
        let raw = TakeLogTests.lines(log, in: logs).filter { $0.contains("\traw\t") }
        #expect(raw.count == 1 && raw.first?.contains("recordMismatch") == true, "raw lines: \(raw)")
        await studio.settle()
    }
}
