import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// A paste across volumes (decision 0042, C6 and C7b). Slow: each test makes and attaches an HFS+
/// disk image, so the paste copies the bytes: no clone.
struct PasteAcrossVolumeTests {
    /// 64 MB of mono 24-bit audio at 48 kHz.
    static let frames = 22_369_621

    /// A source package with one 64 MB file and one clip of it on track t1, in `folder`.
    static func source(in folder: URL) throws -> (url: URL, clipboard: Clipboard) {
        let package = try MixPackage()
        try package.addFile("take1-mic", channels: [sine(seconds: Double(frames) / 48_000, rate: 48_000)])
        try package.addTrack("t1", clip: "A", file: "take1-mic", start: 0, offset: 0, length: Frames(frames))
        let url = folder.appending(path: "Source.dirigible")
        try FileManager.default.copyItem(at: package.url, to: url)
        FileManager.default.createFile(atPath: url.appending(path: ".lock").path, contents: nil)
        let excerpt = try package.session.excerpt(of: 0..<Frames(frames), on: ["t1"])
        return (url, Clipboard(excerpt, package: url, origin: PackageID(lockFileOf: url)))
    }

    /// An empty target package with mono track u1 in `folder`.
    static func target(in folder: URL) throws -> (url: URL, session: Session) {
        let url = folder.appending(path: "Target.dirigible")
        try FileManager.default.createDirectory(
            at: url.appending(path: clipsFolderName), withIntermediateDirectories: true)
        var session = Session(sampleRate: 48_000)
        try session.addTrack("u1", name: "u1", layout: .mono)
        return (url, session)
    }

    /// C7b: a target on a 20 MB image fills during the copy: the callback quits at `COPYFILE_ERR`,
    /// the paste throws ENOSPC within the time limit, and no `.tmp` stays. Control: a callback that
    /// continues at `COPYFILE_ERR` loops with no end (probe P1).
    @Test(.timeLimit(.minutes(1)), .enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aFullDiskStopsTheCopy() async throws {
        let folder = try TemporaryFolder()
        let volume = folder.url.appending(path: "volume")
        try await offMainActor { try FullDiskTests.mount(volume) }
        defer { FullDiskTests.run(["detach", volume.path, "-force"]) }
        let (source, clipboard) = try Self.source(in: folder.url)
        let (target, session) = try Self.target(in: volume)

        #expect(throws: PasteError.write(file: "take1-mic.wav", errno: ENOSPC)) {
            try pasteClipboard(
                clipboard, from: source, into: session, in: target, identity: nil, mode: .over(at: 0),
                on: .tracks(["u1"]),
                freeBytes: { .max })
        }
        #expect(try clipNames(target).isEmpty, "no WAV and no .tmp")
    }
}
