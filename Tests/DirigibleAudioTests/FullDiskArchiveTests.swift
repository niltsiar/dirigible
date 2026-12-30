import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Archive jobs and clip writers on a disk image that is full or goes away (decision 0072). Slow:
/// each test makes and attaches a disk image, as `FullDiskTests`.
struct FullDiskArchiveTests {
    /// The disk fills after the space check of the job. The unarchive stops with ENOSPC and keeps the
    /// attribute and the FLAC, and after space is free, the same job gives the first samples.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aFullDiskStopsTheUnarchiveAndKeepsTheArchive() throws {
        let fixture = try ArchiveFixture()
        var session = Session(sampleRate: ArchiveFixture.rate)
        // 30 s of noise: a WAV and a FLAC of about 4.3 MB each.
        try session.addFile(try fixture.addWAV("a.wav", frames: 1_440_000, seed: 1))
        let data = try wavData(fixture.url("Clips/a.wav"))
        _ = try archivePackage(&session, in: fixture.package, save: fixture.save)
        try Self.onVolume { volume in
            let package = volume.appending(path: "Show.dirigible")
            try FileManager.default.copyItem(at: fixture.package, to: package)
            let (clips, filler) = (package.appending(path: "Clips"), volume.appending(path: "filler"))
            try FullDiskTests.fill(volume, leaving: 400_000, with: filler)
            var seams = ArchiveSeams()
            seams.freeBytes = { _ in .max }
            func unarchive() throws -> ArchiveReport {
                try unarchivePackage(
                    &session, also: [], in: package, progress: { _ in }, isStopped: { false },
                    save: { value throws(SessionFileError) in
                        try value.write(to: package)
                        return package
                    }, seams: seams)
            }

            #expect(throws: ArchiveFault.clip(.write(file: "a.wav", errno: ENOSPC))) { try unarchive() }

            #expect(try Session(contentsOf: package).archive == .flac && session.archive == .flac)
            #expect(try FileManager.default.contentsOfDirectory(atPath: clips.path) == ["a.flac"])
            try FileManager.default.removeItem(at: filler)
            #expect(try unarchive().converted == ["a.wav"])
            #expect((try? wavData(clips.appending(path: "a.wav"))) == data, "the samples of the first WAV")
            #expect(try Session(contentsOf: package).archive == nil)
        }
    }

    /// The create, the write, and the close of each writer on a full disk: a clip of 1 s with no free
    /// space, and with 8 KB. Each call gives ENOSPC and leaves its source.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func noStepOfAWriterOnAFullDiskIsAMismatch() throws {
        let fixture = try ArchiveFixture()
        let (a, b) = (
            try fixture.addWAV("a.wav", frames: 48_000, seed: 1), try fixture.addWAV("b.wav", frames: 48_000, seed: 2)
        )
        #expect(try archiveClip(b, in: fixture.package, rate: ArchiveFixture.rate))
        try Self.onVolume { volume in
            let package = volume.appending(path: "Show.dirigible")
            try FileManager.default.copyItem(at: fixture.package, to: package)
            let clips = package.appending(path: "Clips")
            func bytes() throws -> [Data] {
                try ["a.wav", "b.flac"].map { try Data(contentsOf: clips.appending(path: $0)) }
            }
            let before = try bytes()
            for free in [0, 8_192] {
                try Self.fillAll(volume, leaving: free)

                #expect(throws: ClipArchiveFault.write(file: "a.wav", errno: ENOSPC), "archive, \(free) bytes free") {
                    try archiveClip(a, in: package, rate: ArchiveFixture.rate)
                }
                #expect(throws: ClipArchiveFault.write(file: "b.wav", errno: ENOSPC), "unarchive, \(free) bytes free") {
                    try unarchiveClip(b, in: package, rate: ArchiveFixture.rate)
                }

                #expect(
                    try FileManager.default.contentsOfDirectory(atPath: clips.path).sorted() == ["a.wav", "b.flac"])
                #expect((try? bytes()) == before, "each source stays, \(free) bytes free")
            }
        }
    }

    /// The volume goes away after the first block. In a job the read of its source fails first, so
    /// this test drives the writers alone.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aLostVolumeGivesTheErrnoOfEachWriter() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: blockFrames))
        buffer.frameLength = blockFrames
        try Self.onVolume { volume in
            let writer = try ClipWriter(url: volume.appending(path: "a.wav"), file: "a.wav", format: format)
            try writer.write(buffer)
            try FullDiskTests.hdiutil("detach", volume.path, "-force")
            #expect(throws: FinalizeError.writeFailed(file: "a.wav", status: EIO)) {
                try writer.write(buffer)
                try writer.close()
            }
        }
        try Self.onVolume { volume in
            let writer = try FLACWriter(url: volume.appending(path: "a.flac"), name: "a.wav", rate: 48_000, channels: 1)
            var bytes = [UInt8](repeating: 0x55, count: Int(blockFrames) * 3)
            func write() throws {
                try bytes.withUnsafeMutableBytes { raw in
                    var list = AudioBufferList(
                        mNumberBuffers: 1,
                        mBuffers: AudioBuffer(
                            mNumberChannels: 1, mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
                    try writer.write(&list, frames: blockFrames)
                }
            }
            try write()
            try FullDiskTests.hdiutil("detach", volume.path, "-force")
            #expect(throws: ClipArchiveFault.write(file: "a.wav", errno: EIO)) {
                try write()
                try writer.close()
            }
        }
    }

    /// Runs `body` with a new volume of 20 MB, and detaches it after `body`.
    private static func onVolume(_ body: (URL) throws -> Void) throws {
        let folder = try TemporaryFolder()
        let volume = folder.url.appending(path: "volume")
        // The folder holds the image, and its deinit removes it.
        defer { withExtendedLifetime(folder) { _ = FullDiskTests.run(["detach", volume.path, "-force"]) } }
        try FullDiskTests.mount(volume)
        try body(volume)
    }

    /// Writes `filler` until the volume is full, then cuts `bytes` from it.
    private static func fillAll(_ volume: URL, leaving bytes: Int) throws {
        let descriptor = open(volume.appending(path: "filler").path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        try #require(descriptor >= 0)
        defer { close(descriptor) }
        for chunk in [1 << 20, 4_096, 512] {
            let zeros = [UInt8](repeating: 0, count: chunk)
            while write(descriptor, zeros, chunk) == chunk {}
        }
        try #require(errno == ENOSPC, "the volume is full")
        try #require(
            ftruncate(descriptor, lseek(descriptor, 0, SEEK_END) - off_t(bytes)) == 0 && fsync(descriptor) == 0)
    }
}
