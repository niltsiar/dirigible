import CMainStack
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The hang watchdog of decision 0059 on a test-owned queue and thread, with short limits.
@MainActor struct HangWatchdogTests {
    let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    /// C10: the burst writes the images, then 10 raw stacks of the blocked thread, then the names.
    /// watchdog-hangs C11: the hang start line has `late_ms` and `tick_gap_ms`, and the hang end
    /// line has `blocked_ms`, `slept_ms`, and `tick_gap_ms`, each as a number.
    @Test func aLongBlockWritesTheStackOfTheBlockingFunction() async throws {
        let log = startLog(in: folder.url)
        let queue = DispatchQueue(label: "HangWatchdogTests.blocked")
        let gate = Gate()
        let thread = await blockedThread(queue, gate)
        let watchdog = HangWatchdog.start(log: log, ping: queue, thread: thread, limits: .fast, namer: dladdrName)
        defer {
            gate.open()
            watchdog.stop()
        }

        await until("10 hang stack lines") {
            hangLines(log, in: folder.url).count { $0.event == "stack" } == 10
        }
        gate.open()
        await until("a hang end line and a hang names line") {
            let events = hangLines(log, in: folder.url).map(\.event)
            return events.contains("end") && events.contains("names")
        }

        let lines = hangLines(log, in: folder.url)
        let events = lines.map(\.event).filter { $0 != "names" }
        #expect(events == burstEvents + ["end"], "lines: \(events)")
        #expect(lines.allSatisfy { $0.thread == "Dirigible.Watchdog" }, "threads: \(Set(lines.map(\.thread)))")
        let images = try #require(lines.first { $0.event == "images" })
        #expect(Int(images.fields["count"] ?? "") ?? 0 > 10, "images: \(images.fields["count"] ?? "none")")
        let stack = try #require(lines.first { $0.event == "stack" && $0.frames.count >= 3 }, "no stack of 3 frames")
        #expect(stack.fields["suspend_us"].flatMap(Double.init) != nil)
        let names = try #require(
            lines.first { $0.event == "names" && $0.list("stacks").contains(stack.fields["n"] ?? "") })
        #expect(names.list("names", by: "|").contains { $0.contains("blockInsideTheTestFunction") })
        #expect(!(names.fields["images"] ?? "").contains(NSHomeDirectory()), "images: \(names.fields["images"] ?? "")")
        let start = try #require(lines.first { $0.event == "start" })
        #expect(
            ["late_ms", "tick_gap_ms"].allSatisfy { start.fields[$0].flatMap(Double.init) != nil },
            "start: \(start.fields)")
        let end = try #require(lines.first { $0.event == "end" })
        #expect(
            ["blocked_ms", "tick_gap_ms"].allSatisfy { end.fields[$0].flatMap(Double.init) != nil },
            "end: \(end.fields)")
        #expect((end.fields["slept_ms"].flatMap(Double.init) ?? .infinity) < 50, "end: \(end.fields)")
    }
}

extension HangLimits {
    /// A burst of 10 stacks 10 ms apart at the hang start, 100 ms after the ping. No tick of a
    /// loaded test resets the ping.
    static let fast = HangLimits(
        interval: .milliseconds(20), reset: .seconds(600), late: .milliseconds(100), burstPause: .milliseconds(10))
}

/// The events of a burst of 10 stacks before its names, after the start line.
let burstEvents = ["start", "images"] + [String](repeating: "stack", count: 10)

/// One `hang` line of a journal.
struct HangLine {
    let thread: String
    let event: String
    let fields: [String: String]

    var frames: [String] { list("frames") }

    func list(_ key: String, by separator: Character = ",") -> [String] {
        (fields[key] ?? "").split(separator: separator).map(String.init)
    }
}

/// The `hang` lines of the journals in `folder`, after each queued line is written.
func hangLines(_ log: DiagnosticLog, in folder: URL) -> [HangLine] {
    log.drain()
    return journalFiles(in: folder).flatMap { (try? journalLines(of: $0)) ?? [] }.compactMap { line in
        let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard columns.count >= 6, columns[4] == "hang" else { return nil }
        return HangLine(thread: columns[2], event: columns[5], fields: fieldValues(columns))
    }
}

/// Runs a block on `queue` that holds its thread inside `blockInsideTheTestFunction` until the
/// gate opens, and returns that thread.
func blockedThread(_ queue: DispatchQueue, _ gate: Gate) async -> ms_thread {
    let thread = OSAllocatedUnfairLock<ms_thread?>(initialState: nil)
    queue.async {
        thread.withLock { $0 = ms_thread_current() }
        blockInsideTheTestFunction(gate)
    }
    await gate.entered()
    return thread.withLock { $0 } ?? ms_thread()
}

@inline(never) func blockInsideTheTestFunction(_ gate: Gate) {
    gate.waitOnce()
    withExtendedLifetime(gate) {}
}
