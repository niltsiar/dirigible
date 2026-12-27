import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The parts, the retention, the unclean end, and the quit line of the journal (decision 0059).
extension DiagnosticLogTests {
    /// C7: a journal queue that does not run (a stalled disk) holds `quit()` for its 1 s bound only.
    @Test func aStalledQueueEndsQuitWithinTheBound() async throws {
        let queue = DispatchQueue(label: "test.journal.stalled")
        let log = startLog(in: folder.url, queue: queue)
        queue.suspend()
        // The release of a suspended queue traps, so each exit resumes it.
        defer { queue.resume() }
        let returned = OSAllocatedUnfairLock(initialState: false)
        Thread {
            log.quit()
            returned.withLock { $0 = true }
        }.start()

        try #require(await untilHolds("quit() did not return") { returned.withLock { $0 } })

        let lines = try journalLines(of: try #require(journalFiles(in: folder.url).first))
        #expect(!lines.contains { $0.hasSuffix("\tapp\tquit") }, "lines: \(lines)")
    }
}

/// A new descriptor of `file` with an exclusive lock, as a live launch holds on its journal.
private func lock(_ file: URL) throws -> Int32 {
    let descriptor = open(file.path, O_RDONLY | O_CLOEXEC | O_EXLOCK | O_NONBLOCK)
    try #require(descriptor >= 0, "the lock of \(file.lastPathComponent): errno \(errno)")
    return descriptor
}

/// Starts `/bin/sleep` with a copy of the descriptor that this process holds on `file`, and no
/// other descriptor: a copy of a descriptor of a parallel test changes that test.
private func spawnSleepWithACopy(of file: URL) throws -> pid_t {
    var target = stat()
    try #require(stat(file.path, &target) == 0)
    let descriptor = try #require(
        (0..<getdtablesize()).first { candidate in
            var info = stat()
            return fstat(candidate, &info) == 0 && info.st_dev == target.st_dev && info.st_ino == target.st_ino
        })
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_addinherit_np(&actions, descriptor)
    let argv = (["/bin/sleep", "60"] as [String]).map { strdup($0) } + [nil]
    defer { for pointer in argv { free(pointer) } }
    var child: pid_t = 0
    try #require(posix_spawn(&child, "/bin/sleep", &actions, &attributes, argv, environ) == 0)
    return child
}

/// The stem of fixture launch `index` of `kind`, one minute apart on 2026-10-15. With no `pid`,
/// a PID over the macOS limit of 99 999, so no process has it.
private func fixtureStem(_ kind: String, _ index: Int, pid: Int32? = nil) -> String {
    "2026-10-15-10\(String(format: "%02d", index))00-\(kind)-\(pid ?? Int32(100_000 + index))"
}

/// A journal of an earlier launch whose last line is `last`.
private func fixture(_ folder: URL, _ kind: String, _ index: Int, pid: Int32? = nil, last: String? = nil) throws {
    var text = "dirigible-journal 1\ntime\tuptime_ms\tthread\tlevel\tcategory\tevent\tfields...\n"
    text += "2026-10-15T10:00:00.000Z\t1\tmain\tnotice\tapp\tlaunch\tversion=0.4.8\n"
    if let last { text += last + "\n" }
    try Data(text.utf8).write(to: folder.appending(path: "\(fixtureStem(kind, index, pid: pid)).tsv"))
}

/// The `n` field of a journal line.
private func number(_ line: String?) -> Int? {
    line?.firstMatch(of: #/\tn=(\d+)(\t|$)/#).flatMap { Int($0.1) }
}
