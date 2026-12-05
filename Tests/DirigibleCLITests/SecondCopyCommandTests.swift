import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C7: `dirigible take finalize` of a copy package. The package has the lock that a copy package
/// holds during its take, from its make until its last copy writer ends.
struct SecondCopyCommandTests {
    let folder: TemporaryPackage

    init() throws {
        folder = try TemporaryPackage()
    }

    /// The copy package of take 1 with one copy writer.
    func copyPackage() throws -> SecondCopyPackage {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.setRecording(
            Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: 1_000, armedTracks: ["t1"]))
        let copy = SecondCopyPackage(
            folder: folder.folder, sessionName: "Show", take: 1, session: session, writers: 1, fault: nil)
        _ = try copy.captureFolder()
        return copy
    }

    @Test func aLockedCopyPackageRefusesTakeFinalize() async throws {
        let copy = try copyPackage()
        let path = try #require(copy.url).path
        let before = try Data(contentsOf: URL(filePath: path).appending(path: "session.xml"))

        let locked = try await dirigible("take", "finalize", path)

        #expect(locked == CLIResult(status: 2, stdout: "", stderr: "Error: \(path) is open in Dirigible.\n"))
        #expect(try Data(contentsOf: URL(filePath: path).appending(path: "session.xml")) == before)

        copy.writerEnded()
        let unlocked = try await dirigible("take", "finalize", path)

        #expect(unlocked.stderr.contains("track \"t1\" has no clip from take 1."), "\(unlocked)")
        #expect(unlocked.status == 5, "\(unlocked)")
    }
}
