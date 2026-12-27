import DirigibleCore
import Foundation
import Testing

struct SessionCommandTests {
    @Test func createMakesAnEmptySession() async throws {
        let package = try TemporaryPackage()
        #expect(
            try await dirigible("create", package.path, "--sample-rate", "48000")
                == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(try package.read() == Session(sampleRate: 48_000))
        #expect(
            try await dirigible("info", package.path)
                == CLIResult(status: 0, stdout: "Show.dirigible: 48000 Hz\n", stderr: ""))
    }

    @Test func createRefusesExistingPackage() async throws {
        let package = try TemporaryPackage(Session(sampleRate: 44_100))
        let before = try package.xml()
        #expect(
            try await dirigible("create", package.path, "--sample-rate", "48000")
                == CLIResult(status: 2, stdout: "", stderr: "Error: \(package.path) exists.\n"))
        #expect(try package.xml() == before)
    }

    /// A save whose write of session.xml fails (EFBIG under a file size limit of 0) exits 2, names
    /// the write step, and keeps session.xml with no temporary file. The limit covers the child
    /// only: its stdout and stderr go through pipes, because the limit also covers a regular file.
    @Test func aFailedSessionWriteKeepsTheSessionFile() async throws {
        let package = try TemporaryPackage(Session(sampleRate: 48_000))
        let before = try package.xml()
        let script =
            #"set -o pipefail; ( (trap "" XFSZ; ulimit -f 0; exec "$1" marker set "$2" --name X --at 0) "#
            + #"2>&1 1>&4 | cat >&2 ) 4>&1 | cat"#

        #expect(
            try await dirigible(shell: script, "sh", dirigibleBinary.path, package.path)
                == CLIResult(
                    status: 2, stdout: "",
                    stderr: "Error: cannot write \(package.path)/session.xml (write): File too large.\n"))
        #expect(try package.xml() == before)
        let names = try FileManager.default.contentsOfDirectory(atPath: package.path)
        #expect(names.filter { $0.hasPrefix(".session.xml.") && $0.hasSuffix(".tmp") } == [])
    }
}
