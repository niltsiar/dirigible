import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Slow: the test makes and attaches two disk images, at mount points in its own folder.
extension SessionPasteWindowTests {
    @discardableResult
    nonisolated private static func hdiutil(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/hdiutil")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    @concurrent nonisolated private func disk(_ arguments: String...) async throws {
        try #require(Self.hdiutil(arguments) == 0, "hdiutil \(arguments.joined(separator: " ")) failed")
    }

    /// The disk of the open source goes away after a Copy and comes back with another device number. The
    /// paste into another window still finds the source.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aSourceOnAReturnedDiskPastes() async throws {
        let (made, b) = (try await package("a", noise: true), try await package("b"))
        let disks = ["disk", "other"].map { folder.url.appending(path: $0).path }
        defer { for path in disks { Self.hdiutil(["detach", path, "-force"]) } }
        for path in disks {
            try await disk("create", "-size", "40m", "-fs", "HFS+", "-volname", "Dirigible", path + ".dmg")
        }
        try await disk("attach", disks[0] + ".dmg", "-nobrowse", "-mountpoint", disks[0])
        let a = URL(filePath: disks[0]).appending(path: "Show.dirigible")
        try FileManager.default.copyItem(at: made, to: a)
        let (first, source, _) = try await open(a)
        first.timeline.marks = Marks(inPoint: 0, outPoint: 48_000, tracks: ["t1"])
        first.run(.copy)
        // The jobs of the open read the package path, so a late one can lock the package again early.
        await source.peakLoad.pass?.value
        await source.rawSweep

        try await disk("detach", disks[0], "-force")
        // The second disk takes the device number of the first one.
        for path in disks.reversed() {
            try await disk("attach", path + ".dmg", "-nobrowse", "-mountpoint", path)
        }
        try source.edit(ripple: false) { session throws(SessionError) in try session.renameTrack("t1", to: "Back") }
        await until("the edit after the return did not save") {
            (try? Session(contentsOf: a))?.track("t1")?.name == "Back"
        }
        let isSame = PackageID.same(app.clipboard?.origin, source.identity)
        try #require(!isSame, "the show has the device number of before")

        let (second, _, _) = try await open(b)
        second.timeline.selection = .range(Marks(tracks: ["t2"]))
        await pasteAndWait(second)

        #expect(second.alert == nil, "the paste finds no source")
        #expect(names(b) == ["f1 2.wav", "f1.wav"])
        await first.close()
        await second.close()
    }
}
