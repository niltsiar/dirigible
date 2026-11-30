import Foundation
import Testing

/// The hang bound of each wait in a test: the task-local `WaitSettings.bound`, else
/// `DIRIGIBLE_WAIT_LIMIT` seconds (scripts/test-filter.sh and scripts/test-shards.sh set it), else
/// 600 s. A wait fails only at this bound: under load a wait can take minutes and still pass.
var waitBound: Duration { WaitSettings.bound ?? environmentWaitBound }

/// The task-local settings of the waits, for the tests of the wait helpers.
enum WaitSettings {
    @TaskLocal static var bound: Duration?
    /// The age of an open wait at its first WAIT line. One more line follows every 300 s.
    @TaskLocal static var reportAge = Duration.seconds(60)
    /// Takes the WAIT lines: stderr has no buffer, so the log of a killed test process holds them.
    @TaskLocal static var sink: @Sendable (String) -> Void = {
        FileHandle.standardError.write(Data("\($0)\n".utf8))
    }
}

/// The bound of a `DIRIGIBLE_WAIT_LIMIT` value: 600 s for no value, else whole seconds over 0.
func hangBound(_ value: String?) -> Duration {
    guard let value else { return .seconds(600) }
    guard let seconds = Int(value), seconds > 0 else {
        Issue.record("DIRIGIBLE_WAIT_LIMIT must be whole seconds over 0: \(value)")
        return .seconds(600)
    }
    return .seconds(seconds)
}

private let environmentWaitBound = hangBound(ProcessInfo.processInfo.environment["DIRIGIBLE_WAIT_LIMIT"])

/// One wait of a test. While it is open, `report()` writes `<test> WAIT <helper> <seconds> s
/// <message>` at the report age and every 300 s after it, so the log of a test process that a limit
/// ends names the open wait. The test name and the bound come from the task that makes the wait,
/// or from `parent` for a wait on a thread of the test, which has no task-local values.
struct BoundedWait {
    let helper: String
    let message: String
    let bound: Duration
    private let start = ContinuousClock.now
    private let test: String?
    private var nextLine = WaitSettings.reportAge

    init(_ helper: String, _ message: String, parent: BoundedWait? = nil) {
        self.helper = helper
        self.message = message
        bound = parent?.bound ?? waitBound
        test = parent.map(\.test) ?? Test.current?.name
    }

    var isPastBound: Bool { ContinuousClock.now - start >= bound }

    mutating func report() {
        let age = ContinuousClock.now - start
        guard age >= nextLine else { return }
        nextLine = age + .seconds(300)
        WaitSettings.sink((test.map { "\($0) " } ?? "") + "WAIT \(helper) \(tenths(age)) s \(message)")
    }

    /// Records the failure text of a wait at its bound: `<message> (hang bound <bound>)`.
    func fail() { Issue.record("\(message) (hang bound \(bound))") }

    func end() { reportWait(helper, since: start, message) }
}

/// Polls `condition` every 10 ms. At the hang bound it records the failure of `BoundedWait` and
/// returns. It polls once more, 10 ms after the first poll past the bound. A stall can queue a
/// main-queue job behind the poll, for example the retry of a refused draw. That job runs before
/// the last poll.
@MainActor func until(_ message: String, _ condition: () -> Bool) async {
    var wait = BoundedWait("until", message)
    defer { wait.end() }
    var expired = false
    while !condition() {
        guard !expired else { return wait.fail() }
        expired = wait.isPastBound
        wait.report()
        try? await Task.sleep(for: .milliseconds(10))
    }
}

/// `until` for a condition that awaits, on the actor of the caller. It returns true when the
/// condition holds, false after the failure at the hang bound.
@discardableResult
nonisolated(nonsending) func untilHolds(
    _ message: String, helper: String = "untilHolds", _ condition: () async -> Bool
) async -> Bool {
    var wait = BoundedWait(helper, message)
    defer { wait.end() }
    var expired = false
    while !(await condition()) {
        guard !expired else {
            wait.fail()
            return false
        }
        expired = wait.isPastBound
        wait.report()
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

/// With `DIRIGIBLE_FLAKE_MONITOR` set, writes `WAIT <helper> <seconds> s <text>` to stderr at the
/// end of a wait over 2 s. `scripts/flake-monitor/loop.sh` takes the worst wait of each helper.
func reportWait(_ helper: String, since start: ContinuousClock.Instant, _ text: String) {
    guard flakeMonitorIsOn else { return }
    let age = ContinuousClock.now - start
    if age > .seconds(2) { FileHandle.standardError.write(Data("WAIT \(helper) \(tenths(age)) s \(text)\n".utf8)) }
}

private let flakeMonitorIsOn = ProcessInfo.processInfo.environment["DIRIGIBLE_FLAKE_MONITOR"] != nil

private func tenths(_ age: Duration) -> String { String(format: "%.1f", age / .seconds(1)) }
