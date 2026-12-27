import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The in-place readers of a pool file open the name that `poolFileName` gives (decision 0072, run
/// criterion C22): on an archived file each reads the FLAC, with the samples of the WAV.
struct ArchiveResolverTests {
    /// C22: Show Clips in Finder on an archived window gives the URL of the FLAC.
    @MainActor @Test func showClipsInFinderGivesTheFLACOfAnArchivedFile() async throws {
        let package = try MixPackage()
        try package.addFile("f1", channels: [ramp(frames: 4_800)])
        try package.addFile("f2", channels: [ramp(frames: 4_800)])
        try package.session.write(to: package.url)
        #expect(try archiveClip(#require(package.session.files["f1"]), in: package.url, rate: 48_000))
        let studio = try await Studio.open(package.url)

        let urls = await studio.clipURLs(["f1", "f2", "gone"])

        #expect(urls.map(\.lastPathComponent) == ["f1.flac", "f2.wav"])
    }

    /// What a job of another process does after the resolve and before the open.
    enum Seam: CaseIterable {
        /// The file is archived, and no job runs.
        case none
        /// Both files are there, and the job unlinks the WAV after its rename.
        case unlinkWAV
        /// The file is archived, and the job converts it back.
        case unarchive
    }

    @Test(arguments: Seam.allCases)
    func aReaderOpensTheOtherNameWhenAJobConvertsTheFile(_ seam: Seam) throws {
        let fixture = try ArchiveFixture()
        let file = try fixture.addWAV("a.wav", seed: 1)
        // A conversion that stops after its rename leaves both files.
        let archived = try archiveClip(
            file, in: fixture.package, rate: ArchiveFixture.rate,
            after: { done, _ in seam != .unlinkWAV || done != .renamed })
        #expect(archived == (seam != .unlinkWAV))

        let opened = try openPoolAudio(file, in: fixture.package) {
            switch seam {
            case .none: break
            case .unlinkWAV: unlink(fixture.url("Clips/a.wav").path)
            case .unarchive: _ = try? unarchiveClip(file, in: fixture.package, rate: ArchiveFixture.rate)
            }
        }
        defer { close(opened.descriptor) }

        #expect(opened.url.lastPathComponent == (seam == .unarchive ? "a.wav" : "a.flac"))
        #expect(opened.file.length == 30_000)
    }
}
