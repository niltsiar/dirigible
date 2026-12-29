import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A session on a disk image that goes away with a forced detach, as a pulled disk. Slow: each test
/// makes and attaches its own image, at a mount point in its own folder. The disk work runs off the
/// main actor.
@MainActor
struct PulledDiskTests {
    let folder: TemporaryFolder
    var volume: URL { folder.url.appending(path: "volume") }
    var package: URL { volume.appending(path: "Show.dirigible") }
    var sessionXML: URL { package.appending(path: "session.xml") }

    init() throws { folder = try TemporaryFolder() }

    /// Makes a sparse image of 3 GB, over the 1 GB margin of the disk rule, and writes a show on it. No
    /// clip uses its file `tone`.
    func mountShow() async throws {
        let volume = volume
        try await offMainActor {
            try FullDiskTests.hdiutil(
                "create", "-size", "3g", "-type", "SPARSE", "-fs", "HFS+", "-volname", "Dirigible", volume.path)
        }
        try await attach()
        let show = try MixPackage()
        try show.addFile("tone", channels: [[Float](repeating: 0.25, count: 48_000)])
        try show.session.addTrack("t1", name: "Host", layout: .mono)
        try show.session.setRoute(.device(uid: "mic", channels: .mono(1)), track: "t1")
        try show.session.write(to: show.url)
        try FileManager.default.copyItem(at: show.url, to: package)
    }

    func attach() async throws {
        let volume = volume
        try await offMainActor {
            try FullDiskTests.hdiutil(
                "attach", volume.path + ".sparseimage", "-nobrowse", "-mountpoint", volume.path)
        }
    }

    func pull() async throws {
        let volume = volume
        try await offMainActor { try FullDiskTests.hdiutil("detach", volume.path, "-force") }
    }

    /// The studio of the show, with the live free space.
    func studio(_ hal: TestHAL) async throws -> Studio {
        let studio = try await Studio.open(package)
        studio.environment = .test(hal)
        studio.environment.freeBytes = CaptureEnvironment.live.freeBytes
        return studio
    }

    func bytes(_ file: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
    }

    /// Opens the show, pulls the disk, and makes an edit that does not save. With `cut`, the save before
    /// the pull puts its bytes in `session.xml` and then fails: the package folder does not open for the
    /// last flush.
    func pulledStudio(cut: Bool = false) async throws -> Studio {
        try await mountShow()
        let studio = try await studio(TestHAL([usbMic]))
        // The jobs of the open read the package path, so a late one locks the returned disk before
        // the test changes it.
        await studio.peakLoad.pass?.value
        await studio.rawSweep
        if cut {
            try #require(chmod(package.path, 0o300) == 0)
            try rename("t1", to: "Cut", in: studio)
            await until("the cut save did not fail") { studio.saveError != nil }
            try #require(chmod(package.path, 0o755) == 0)
            try #require(try Session(contentsOf: package).track("t1")?.name == "Cut", "the save changed no file")
        }
        try await pull()
        try rename("t1", to: "First", in: studio)
        await until("the edit on a pulled disk saved") { studio.saveError != nil }
        return studio
    }

    func rename(_ track: TrackID, to name: String, in studio: Studio) throws {
        try studio.edit(ripple: false) { session throws(SessionError) in try session.renameTrack(track, to: name) }
    }

    /// After the return of the disk, the next edit saves with the edit before it, and a take records,
    /// with no new open. A clipboard from before the return is still of this show, on a disk with another
    /// device number. With `cut`, `session.xml` has the bytes of a save that failed after its rename.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"), arguments: [false, true])
    func aReturnedDiskTakesTheNextEditAndTake(cut: Bool) async throws {
        let other = folder.url.appending(path: "other")
        defer { for disk in [volume, other] { FullDiskTests.run(["detach", disk.path, "-force"]) } }
        let studio = try await pulledStudio(cut: cut)
        var copied = studio.session
        try copied.place(Clip(id: "A", file: "tone", start: 0, offset: 0, length: 48_000), on: "t1")
        let clipboard = studio.clipboard(of: try copied.excerpt(of: ["A"]))
        // This disk takes the device number of the show.
        try await offMainActor { try FullDiskTests.mount(other) }
        try await attach()

        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.addTrack("t2", name: "Second", layout: .mono)
        }
        await until("the edit after the return did not save") { studio.saveError == nil }

        let saved = try Session(contentsOf: package)
        #expect(saved.tracks.map(\.name) == ["First", "Second"])
        try #require(!PackageID.same(clipboard.origin, studio.identity), "the show has the device number of before")
        let unused = try await studio.unusedFiles(clipboard: clipboard)
        #expect(!unused.items.contains { $0.path == "tone.wav" }, "a cleanup takes the file of the clipboard")
        let pasted = try studio.pasteInPlace(clipboard, mode: .over(at: 96_000), on: .tracks(["t1"]))
        #expect(pasted?.clips.count == 1, "the paste finds another package")
        let fixture = try await PasteStudioFixture.make()
        let guest = try await fixture.open(fixture.q)
        _ = try await guest.pasteAcross(clipboard, from: studio, mode: .over(at: 96_000), on: .tracks(["u1"])) { _ in }
        #expect(fixture.names(fixture.q).contains("tone.wav"))
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        #expect(studio.transport == .recording(take: 1))
        try await studio.stopRecording()
        await studio.settle()
    }

    enum Change: CaseIterable { case oneByteMore, anotherHolder }

    /// A returned disk whose package changed, or that another holder has, takes no edit: the save
    /// fails, and `session.xml` keeps its bytes.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"), arguments: Change.allCases)
    func aReturnedDiskThatChangedIsRefused(change: Change) async throws {
        defer { FullDiskTests.run(["detach", volume.path, "-force"]) }
        let studio = try await pulledStudio()
        try await attach()
        var other: PackageLock?
        switch change {
        case .oneByteMore: try (Data(contentsOf: sessionXML) + Data("\n".utf8)).write(to: sessionXML)
        case .anotherHolder: other = try PackageLock(package)
        }
        let before = try Data(contentsOf: sessionXML)

        try rename("t1", to: "Second", in: studio)
        await studio.settle()

        #expect(studio.saveError == .file(.packageMoved))
        #expect(try Data(contentsOf: sessionXML) == before)
        withExtendedLifetime(other) {}
    }

    /// The disk goes away during a take with no second copy: `savesNothing` is set until the return.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aPulledDiskWithNoCopySaysThatNothingIsSaved() async throws {
        defer { FullDiskTests.run(["detach", volume.path, "-force"]) }
        try await mountShow()
        let hal = TestHAL([usbMic])
        let studio = try await studio(hal)
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock(hostNanos: Double(try #require(studio.session.recording).takeStartHostTimeNanos))
        input.play(clock.run(seconds: 600), pace: .lagging(nanos: 0))
        await until("the track does not record") { studio.liveTracks["t1"]?.state == .recording }
        #expect(!studio.savesNothing)

        try await pull()
        await until("nothing says that no file gets the audio") { studio.savesNothing || studio.transport == .idle }
        #expect(studio.transport == .recording(take: 1))
        try await attach()
        await until("the track did not record again") { studio.liveTracks["t1"]?.state == .recording }
        await until("the state stays after the return") { !studio.savesNothing }

        try await studio.stopRecording()
        await input.wait()
    }

    /// The disk goes away during a take: the take goes on, and its second copy, on another disk,
    /// gets 3 s more. After the return, the track records in a new segment. The disk rule counts no
    /// frame of the time between, because no WAV gets it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aPulledDiskKeepsTheTakeAndItsCopy() async throws {
        defer { FullDiskTests.run(["detach", volume.path, "-force"]) }
        try await mountShow()
        let copies = folder.url.appending(path: "Copies")
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        let hal = TestHAL([usbMic])
        let studio = try await studio(hal)
        studio.secondCopyFolder = copies
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let copy = copies.appending(path: "Show take 1.dirigible/Capture/take1-1-1.caf")
        let input = SyntheticInput(hal, "mic")
        // The records keep the pace of the host clock until the stop detaches the device.
        var clock = DeviceClock(hostNanos: Double(try #require(studio.session.recording).takeStartHostTimeNanos))
        input.play(clock.run(seconds: 600), pace: .lagging(nanos: 0))
        let second = 48_000 * 4
        await until("the copy did not start") { bytes(copy) > second }

        try await pull()
        await until("no write error") { studio.liveTracks["t1"]?.state == .writeFailed || studio.transport == .idle }
        let atFault = bytes(copy)
        await until("the copy did not grow") { bytes(copy) > atFault + second || studio.transport == .idle }
        let writer = try #require(studio.writer("mic"))
        let counted = writer.wavBytes
        await until("the copy did not grow") { bytes(copy) > atFault + 3 * second || studio.transport == .idle }

        #expect(studio.transport == .recording(take: 1))
        #expect(studio.recordTimeLeft == nil)
        #expect(!studio.savesNothing)
        #expect(studio.liveTracks["t1"]?.state == .writeFailed)
        #expect(writer.wavBytes == counted)
        try await attach()
        await until("the track did not record again") { studio.liveTracks["t1"]?.state == .recording }
        await until("the disk rule counts no new frame") { writer.wavBytes > counted + Int64(48_000 * 3) }
        let capture = try FileManager.default.contentsOfDirectory(atPath: package.appending(path: "Capture").path)
        #expect(capture.filter { $0.hasSuffix(".caf") }.count == 2, "\(capture)")

        try await studio.stopRecording()
        await input.wait()
        await studio.secondCopyWait?.value
        #expect(studio.lastTake?.end == .requested)
    }
}
