import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCLI

/// `dirigible record` refusals (criterion 17). Each case fails before the microphone access
/// read (the lookup or an earlier check), so no test reads or requests the access, and none
/// opens a device. The success path runs in `RecordTests` through the same `Studio.record` call.
struct RecordCommandTests {
    let package: TemporaryPackage
    var capture: URL { package.url.appending(path: "Capture") }

    /// Track `t1` routed to a device that no Mac has.
    init() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.setRoute(Route.device(uid: "no-such-device", channels: .mono(1)), track: "t1")
        package = try TemporaryPackage(session)
    }

    /// Runs `arguments`, and checks that `session.xml` and `Capture/` did not change.
    func refused(_ arguments: String...) async throws -> CLIResult {
        let before = try package.xml()
        let result = try await package.run(arguments)
        #expect(try package.xml() == before)
        #expect(!FileManager.default.fileExists(atPath: capture.path))
        return result
    }

    /// C13: a second copy that is no existing folder is a usage error before the package opens.
    /// Control: an existing folder passes the parse and gets the error of the missing device.
    @Test func aSecondCopyThatIsNoFolderExits64() async throws {
        let file = package.folder.appending(path: "notes.txt")
        try Data().write(to: file)
        let missing = package.folder.appending(path: "missing").path
        #expect(try await dirigible("record", "--help").stdout.contains("--second-copy <folder>"))
        for value in [missing, file.path, ""] {
            let result = try await refused(
                "record", "PKG", "--seconds", "1", "--arm", "t1", "--second-copy", value)
            #expect(result.status == 64, "\(value)")
            #expect(
                result.stderr.hasPrefix("Error: The second copy must be an existing folder.\n"),
                "\(value): \(result.stderr)")
        }
        #expect(
            try await refused(
                "record", "PKG", "--seconds", "1", "--arm", "t1", "--second-copy", package.folder.path)
                == CLIResult(status: 1, stdout: "", stderr: "Error: the device of track \"t1\" is missing.\n"))
    }

    /// C15: the options of a take over a range that do not go together, and each wrong end, are usage errors.
    @Test(arguments: [
        (["--arm", "t1"], "Give seconds, the length of the take, or until"),
        (["--arm", "t1", "--until", "96000", "--seconds", "1"], "A take with until stops at the end of its range"),
        (["--arm", "t1", "--until", "48000"], "The end of the range (until) must be after the playhead"),
        (["--arm", "t1", "--until", "47999"], "The end of the range (until) must be after the playhead"),
        // 24 h of range: the take also records 2 s after its end.
        (["--arm", "t1", "--until", "4147248000"], "The range is too long: a take is 24 h or less."),
    ])
    func aWrongRangeExits64(options: [String], reason: String) async throws {
        let before = try package.xml()
        let result = try await package.run(["record", "PKG", "--playhead", "48000"] + options)

        #expect(result.status == 64 && result.stdout.isEmpty, "\(result)")
        #expect(result.stderr.hasPrefix("Error: \(reason)"), "\(result.stderr)")
        #expect(try package.xml() == before)
    }

    /// The nearest valid ends pass every check of the options, so the take stops at its missing device: one frame
    /// after the playhead, and a range that makes a take of 24 h.
    @Test(arguments: ["48001", "4147152000"]) func aRangeAtItsLimitsStartsATake(end: String) async throws {
        let before = try package.xml()
        let result = try await package.run(["record", "PKG", "--playhead", "48000", "--arm", "t1", "--until", end])

        #expect(
            result == CLIResult(status: 1, stdout: "", stderr: "Error: the device of track \"t1\" is missing.\n"))
        #expect(try package.xml() == before)
    }

    /// With a default start, one missing option would replace the audio from the start of the track.
    @Test func aRangeWithNoStartExits64() async throws {
        let result = try await refused("record", "PKG", "--arm", "t1", "--until", "48000000")

        #expect(result.status == 64 && result.stdout.isEmpty, "\(result)")
        #expect(result.stderr.hasPrefix("Error: A range needs its two ends: give playhead,"), "\(result.stderr)")
    }

    /// C15: the speaker hears 3 s before a range, also when the command does not ask for it.
    @Test func onlyATakeOverARangeHasAPreRollByDefault() throws {
        func lead(_ options: String...) throws -> Int {
            try Record.parse([package.path, "--arm", "t1"] + options).leadSeconds
        }
        #expect(try lead("--playhead", "0", "--until", "96000") == 3)
        #expect(try lead("--playhead", "0", "--until", "96000", "--pre-roll", "0") == 0)
        #expect(try lead("--seconds", "1") == 0)
    }

    @Test func aLockedPackageExitsTwo() async throws {
        let result: CLIResult
        do {
            let lock = try PackageLock(package.url)
            defer { withExtendedLifetime(lock) {} }
            result = try await refused("record", "PKG", "--seconds", "1", "--arm", "t1")
        }

        #expect(result == CLIResult(status: 2, stdout: "", stderr: "Error: \(package.path) is open in Dirigible.\n"))
    }

    @Test func aPendingTakeExitsTwo() async throws {
        try package.edit { session in
            try session.setRecording(
                Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: 1_000, armedTracks: ["t1"]))
        }

        #expect(
            try await refused("record", "PKG", "--seconds", "1", "--arm", "t1")
                == CLIResult(
                    status: 2, stdout: "",
                    stderr: "Error: \(package.path) has a take that is not finalized; open it in Dirigible first.\n"))
    }

    /// F124: a take whose finalize failed still names its second copy. The take lines and a line
    /// that names the exit code go to stderr before the wait for the copy, which has no time limit,
    /// so a kill during the wait loses only the copy lines, which come after it.
    @Test @MainActor func theTakeLinesComeBeforeTheCopyWait() async {
        let folder = URL(filePath: "/Volumes/Backup/Show-take-1.dirigible")
        let take = TakeResult(take: 1, end: .requested, gaps: ["t1": .writeFailed], secondCopy: nil)
        let gap = "Warning: track \"t1\" had a write error during the take."
        let error = "Error: The take is still pending."
        let waiting =
            "Waiting for the second copy to end, with no time limit. The exit code after the wait is 2. "
            + "Control-C ends the wait and changes nothing in the session take."
        var written: [String] = []
        var atWait: [String]?

        await endTake(
            failedTakeLines("The take is still pending.", take: take, armed: ["t1"]), code: 2, copyEnded: false,
            wait: {
                atWait = written
                return .incomplete(folder, .full)
            }, write: { written.append($0) })

        #expect(atWait == [gap, error, waiting], "a take line came after the copy wait")
        #expect(
            written == [
                gap, error, waiting, "Second copy: \(folder.path)",
                "Warning: the second copy is not complete: its disk is full.",
            ])
    }
}
