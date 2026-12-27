import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCLI
@testable import DirigibleMCP

/// The helper of CLI.swift waits for a child process with no thread of the concurrency pool, and
/// runs at most the bound of its slots. Each hold test has its own slots, so the other suites
/// cannot delay its children.
struct CLIHelperTests {
    /// A child that never writes its `ready` file ends at the failure of that wait. It gets no
    /// second bound: the only issue is the one of the file, and not `ends (hang bound 3.0 seconds)`.
    @Test func aChildThatWritesNoReadyFileEndsAtTheReadyBound() async throws {
        let folder = try newFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appending(path: "stdout")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let process = childProcess(URL(filePath: "/bin/sh"), ["-c", "exec sleep 3600"], in: folder)
        var end: ChildEnd?
        await WaitSettings.$bound.withValue(.seconds(3)) {
            await withKnownIssue {
                end = try? await launch(
                    process, output: output, errors: nil, ready: folder.appending(path: "ready"),
                    readyBound: .seconds(1))
            } matching: { issue in
                issue.description.contains(" writes ready (hang bound 1.0 seconds)")
            }
        }

        let ended = try #require(end)
        #expect(ended.timedOut && ended.signaled && ended.status == SIGTERM, "\(ended)")
    }

    /// A child that exits before the helper waits still wakes the helper: a lost wake-up would
    /// hang the run.
    @Test func aChildThatExitsAtOnceWakesTheHelper() async throws {
        var wrong = 0
        for _ in 0..<200 {
            if try await dirigible(shell: "exit 3").status != 3 { wrong += 1 }
        }
        #expect(wrong == 0)
    }
}

private func newFolder() throws -> URL {
    let folder = TestTemp.root.appending(path: "CLIHelperTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}
