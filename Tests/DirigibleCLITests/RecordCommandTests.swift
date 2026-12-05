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

    @Test func usageErrorsExitSixtyFour() async throws {
        #expect(try await refused("record", "PKG", "--seconds", "0", "--arm", "t1").status == 64)
        #expect(try await refused("record", "PKG", "--seconds", "86400.001", "--arm", "t1").status == 64)
        #expect(try await refused("record", "PKG", "--seconds", "1e12", "--arm", "t1").status == 64)
        #expect(try await refused("record", "PKG", "--seconds", "1").status == 64)
        #expect(try await refused("record", "PKG", "--seconds", "1", "--arm", "t1", "--playhead", "-1").status == 64)
    }

    /// P14: a pre-roll outside 0 to 10 s is a usage error before the package opens. Control:
    /// 3 s passes the parse and gets the device error of `aMissingDeviceExitsOne`.
    @Test func preRollOutOfRangeExits64() async throws {
        for value in ["11", "-1"] {
            let result = try await refused("record", "PKG", "--seconds", "1", "--arm", "t1", "--pre-roll", value)
            #expect(result.status == 64, "\(value)")
            #expect(result.stderr.hasPrefix("Error: The pre-roll must be 0 to 10 s.\n"), "\(value): \(result.stderr)")
        }
        #expect(
            try await refused("record", "PKG", "--seconds", "1", "--arm", "t1", "--pre-roll", "3")
                == CLIResult(status: 1, stdout: "", stderr: "Error: the device of track \"t1\" is missing.\n"))
    }

    /// C13: a second copy that is no existing folder is a usage error before the package opens.
    /// Control: an existing folder passes the parse and gets the device error of
    /// `aMissingDeviceExitsOne`.
    @Test func aSecondCopyThatIsNoFolderExits64() async throws {
        let file = package.folder.appending(path: "notes.txt")
        try Data().write(to: file)
        let missing = package.folder.appending(path: "missing").path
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

    @Test func anUnknownTrackExitsOne() async throws {
        #expect(
            try await refused("record", "PKG", "--seconds", "1", "--arm", "x")
                == CLIResult(status: 1, stdout: "", stderr: "Error: no track \"x\".\n"))
    }

    @Test func aMissingDeviceExitsOne() async throws {
        #expect(
            try await refused("record", "PKG", "--seconds", "1", "--arm", "t1")
                == CLIResult(status: 1, stdout: "", stderr: "Error: the device of track \"t1\" is missing.\n"))
    }

    /// C18: an armed app track gets a warning line before the take. A device track gets none
    /// (`aMissingDeviceExitsOne` is the control).
    @Test func appTrackWarns() async throws {
        try package.edit { session in
            try session.addTrack("t2", name: "Guest", layout: .stereo)
            try session.setRoute(.app(bundleID: "us.zoom.xos"), track: "t2")
        }
        let result = try await refused("record", "PKG", "--seconds", "1", "--arm", "t1", "--arm", "t2")
        let warning = "Warning: Track Guest records us.zoom.xos. People in the call get no notice from Dirigible.\n"
        #expect(result.stderr.hasPrefix(warning), "\(result.stderr)")
        #expect(result.stderr.components(separatedBy: "Warning:").count == 2, "one line for the one app track")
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

    /// Control: the byte comparison of `refused` can fail.
    @Test func aRouteEditChangesTheBytes() async throws {
        let before = try package.xml()

        #expect(
            try await package.run("track", "route", "PKG", "t1", "--device", "other", "--channels", "1").status == 0)

        #expect(try package.xml() != before)
    }

    /// F124: a take whose finalize failed still names its second copy, in the cases that the second
    /// copy is for. Control: a take with no copy gets no copy line.
    @Test func aFailedTakeNamesItsSecondCopy() {
        let folder = URL(filePath: "/Volumes/Backup/Show-take-1.dirigible")
        let failed = { (copy: SecondCopyOutcome?) in
            failedTakeLines(
                "The take is still pending.",
                take: TakeResult(take: 1, end: .requested, gaps: ["t1": .writeFailed], secondCopy: copy),
                armed: ["t1"])
        }
        let gap = "Warning: track \"t1\" had a write error during the take."
        let error = "Error: The take is still pending."

        #expect(failed(.complete(folder)) == [gap, "Second copy: \(folder.path)", error])
        #expect(
            failed(.incomplete(folder, .full)) == [
                gap, "Second copy: \(folder.path)", "Warning: the second copy is not complete: its disk is full.",
                error,
            ])
        #expect(failed(nil) == [gap, error])
    }

    @Test func recordHasHelp() async throws {
        let help = try await dirigible("record", "--help").stdout
        #expect(help.contains("USAGE: dirigible record <package>"))
        #expect(help.contains("--second-copy <folder>"), "\(help)")
    }
}
