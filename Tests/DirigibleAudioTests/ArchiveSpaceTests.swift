import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The disk rule and the freed bytes of the package jobs (decision 0072, run criteria C11 and C12).
/// The private bytes of a file are the bytes that its unlink frees: 0 for an APFS clone.
struct ArchiveSpaceTests {
    @Test func eachJobRunsAtItsNeedAndRefusesOneByteLess() throws {
        let fixture = try ArchiveFixture()
        var session = Session(sampleRate: ArchiveFixture.rate)
        try session.addFile(try fixture.addWAV("a.wav", seed: 1))
        try session.addFile(try fixture.addWAV("b.wav", frames: 60_000, seed: 2))
        _ = try fixture.save(session)
        let files = try fixture.contents(of: ["Clips/a.wav", "Clips/b.wav"])
        let sizes = try ["a.wav", "b.wav"].map { try fileSizes(of: fixture.url("Clips/\($0)"), name: $0) }
        let need = diskNeed(sizes.map { ($0.bytes, $0.freed) })
        #expect(diskNeed([(10, 4), (20, 20)]) == 26 + diskMargin, "the part not freed, then the largest freed")
        var seams = ArchiveSeams()

        seams.freeBytes = { _ in need - 1 }
        #expect(throws: ArchiveFault.space(need: need, free: need - 1)) {
            try archivePackage(
                &session, in: fixture.package, progress: { _ in }, isStopped: { false }, save: fixture.save,
                seams: seams)
        }
        #expect(try fixture.contents(of: Array(files.keys)) == files)
        #expect(try fixture.stored().archive == nil)
        seams.freeBytes = { _ in need }
        #expect(
            try archivePackage(
                &session, in: fixture.package, progress: { _ in }, isStopped: { false }, save: fixture.save,
                seams: seams
            ).converted == ["a.wav", "b.wav"])

        let flacs = try fixture.contents(of: ["Clips/a.flac", "Clips/b.flac"])
        let wavBytes = session.files.values.sorted { $0.path < $1.path }.map {
            wavFileBytes(frames: Int64($0.length.count), channels: $0.layout.channelCount)
        }
        let flacSizes = try ["a.flac", "b.flac"].map { try fileSizes(of: fixture.url("Clips/\($0)"), name: $0) }
        let back = diskNeed(zip(wavBytes, flacSizes).map { ($0, $1.freed) })
        seams.freeBytes = { _ in back - 1 }
        #expect(throws: ArchiveFault.space(need: back, free: back - 1)) {
            try unarchivePackage(
                &session, also: [], in: fixture.package, progress: { _ in }, isStopped: { false },
                save: fixture.save, seams: seams)
        }
        #expect(try fixture.contents(of: Array(flacs.keys)) == flacs)
        seams.freeBytes = { _ in back }
        #expect(
            try unarchivePackage(
                &session, also: [], in: fixture.package, progress: { _ in }, isStopped: { false },
                save: fixture.save, seams: seams
            ).converted == ["a.wav", "b.wav"])
    }
}
