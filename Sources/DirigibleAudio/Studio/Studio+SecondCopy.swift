import DirigibleCore
import Foundation
import os

/// The live state of the second copy of a take (decision 0082).
public enum SecondCopyState: Hashable, Sendable {
    case recording
    case stopped(SecondCopyCause)
}

/// Why the second copy of a take stopped or is not complete.
public enum SecondCopyCause: Hashable, Sendable {
    /// The copy folder or its volume is not there.
    case notAvailable
    case full
    /// Another write error, with its raw status.
    case writeFailed(Int32)
    /// The copy disk did not keep up, so the copy dropped records.
    case tooSlow
    /// A copy writer did not end by the stop deadline.
    case unfinished

    /// The cause of a write-error status: ENOENT, ENXIO, ENODEV, and the access denials EPERM and
    /// EACCES give `notAvailable`; ENOSPC, EDQUOT give `full`.
    init(status: Int32) {
        switch status {
        case ENOENT, ENXIO, ENODEV, EPERM, EACCES: self = .notAvailable
        case ENOSPC, EDQUOT: self = .full
        default: self = .writeFailed(status)
        }
    }

    /// The order of the shown state between stopped arms: lower first.
    fileprivate var rank: Int {
        switch self {
        case .notAvailable: 0
        case .full: 1
        case .writeFailed: 2
        case .tooSlow: 3
        case .unfinished: 4
        }
    }
}

/// The second copy of a take after its copy wait.
public enum SecondCopyOutcome: Hashable, Sendable {
    case complete(URL)
    /// The package (nil when none was made) and the cause of the lowest rank that the take reported.
    case incomplete(URL?, SecondCopyCause)
}

/// The copy state of each device and arm of a take, and the cause of the lowest rank that the
/// take reported.
struct SecondCopyArms: Sendable {
    private var states: [String: [Int: SecondCopyState]] = [:]
    /// Sticky: a later `recording` does not clear it, and a cause of a lower rank replaces it.
    private(set) var lowestRankCause: SecondCopyCause?

    /// Returns true when the arm changed to a stopped state.
    @discardableResult
    mutating func apply(uid: String, arm: Int, _ state: SecondCopyState) -> Bool {
        let before = states[uid]?[arm]
        states[uid, default: [:]][arm] = state
        guard case .stopped(let cause) = state else { return false }
        if lowestRankCause.map({ cause.rank < $0.rank }) ?? true { lowestRankCause = cause }
        return before != state
    }

    private var causes: [SecondCopyCause] {
        states.values.flatMap(\.values).compactMap { state in
            if case .stopped(let cause) = state { cause } else { nil }
        }
    }

    /// The number of the arms that are stopped now.
    var stopped: Int { causes.count }

    /// A stopped arm shows over a recording one; between stopped arms, the lowest rank shows.
    var shown: SecondCopyState {
        causes.min { $0.rank < $1.rank }.map(SecondCopyState.stopped) ?? .recording
    }

    /// The kept cause, else `unfinished` while fewer than `writers` copy writers sent `finished`,
    /// else `complete`. Nil for a take with no package and no cause: it recorded nothing.
    func outcome(package: URL?, finished: Int, writers: Int) -> SecondCopyOutcome? {
        if let lowestRankCause { return .incomplete(package, lowestRankCause) }
        if finished < writers { return .incomplete(package, .unfinished) }
        return package.map(SecondCopyOutcome.complete)
    }
}

/// The second copy of one take, in `Studio.secondCopyTakes`.
struct SecondCopyTake {
    let package: SecondCopyPackage
    /// The copy writer of each device writer, by device UID.
    let writers: [String: SecondCopyWriter]
    /// The device name of each device UID, for the journal.
    let names: [String: String]
    var arms = SecondCopyArms()
    /// The copy writers that sent `finished`.
    var finished = 0
    /// Set when the copy wait ends: from then on, each report sets the outcome of `lastTake`.
    var waited = false

    var outcome: SecondCopyOutcome? {
        arms.outcome(package: package.url, finished: finished, writers: writers.count)
    }

    /// True while a copy writer has not sent `finished`.
    var writing: Bool { finished < writers.count }

    /// True when the copy wait ended and each copy writer sent `finished`.
    var ended: Bool { waited && !writing }
}

/// The copy writers of the app that have not ended, in each window and take (decision 0082).
/// Quit asks while the count is above 0.
public final class SecondCopyWriters: Sendable {
    private let writers = OSAllocatedUnfairLock(initialState: 0)

    public init() {}

    public var count: Int { writers.withLock { $0 } }

    func join() { writers.withLock { $0 += 1 } }

    func leave() { writers.withLock { $0 -= 1 } }
}

extension Studio {
    /// The copy setup of the device writer of `uid`, for `begin`. Its reports reach `report`. The
    /// setup joins `writers`, and its copy writer leaves it at its release (`SecondCopyWriter.release`).
    nonisolated static func secondCopySetup(
        uid: String, package: SecondCopyPackage, take: Int, environment: CaptureEnvironment,
        report: @escaping @Sendable (Report) -> Void, writers: SecondCopyWriters?
    ) -> SecondCopySetup {
        writers?.join()
        return SecondCopySetup(
            files: TakeFiles(take: take, folder: { () throws(SessionFileError) -> URL in try package.captureFolder() }),
            bufferSeconds: environment.secondCopySeconds, bufferBytes: environment.secondCopyBytes,
            gate: environment.secondCopyGate, report: { report(.secondCopy(uid: uid, $0)) },
            onEnd: { package.writerEnded() }, onRelease: { writers?.leave() })
    }

    /// A copy report of the take of generation `copyGeneration`, also after a later take began. Each
    /// change of an arm to stopped writes one journal line, also after the copy wait. The live
    /// state and the outcome of `lastTake` change only for the current generation: the live state
    /// while it records, the outcome after its copy wait.
    func applySecondCopy(_ report: SecondCopyReport, uid: String, generation copyGeneration: Int) {
        guard var copy = secondCopyTakes[copyGeneration] else { return }
        let change: (arm: Int, state: SecondCopyState)? =
            switch report {
            case .finished: nil
            case .recording(let arm): (arm, .recording)
            case .writeFailed(let arm, let status): (arm, .stopped(SecondCopyCause(status: status)))
            case .tooSlow(let arm): (arm, .stopped(.tooSlow))
            }
        if case .finished = report { copy.finished += 1 }
        if let change { setArm(of: &copy, uid: uid, arm: change.arm, change.state, status: Self.status(of: report)) }
        store(copy, generation: copyGeneration)
        guard copyGeneration == generation else { return }
        if copy.waited {
            lastTake?.secondCopy = copy.outcome
        } else if case .recording = transport {
            secondCopyState = copy.arms.shown
        }
    }

    /// The stop gives each arm of `late`, a writer that missed the stop deadline, the state
    /// `unfinished` in the copy of the take of generation `copyGeneration`.
    func stopCopy(of late: UnfinishedWriter, generation copyGeneration: Int) {
        guard var copy = secondCopyTakes[copyGeneration] else { return }
        for arm in late.tracks.keys.sorted() {
            setArm(of: &copy, uid: late.uid, arm: arm, .stopped(.unfinished), status: 0)
        }
        store(copy, generation: copyGeneration)
    }

    /// Sets the state of one arm. A change to stopped writes one journal line.
    private func setArm(of copy: inout SecondCopyTake, uid: String, arm: Int, _ state: SecondCopyState, status: Int32) {
        guard copy.arms.apply(uid: uid, arm: arm, state), case .stopped(let cause) = state else { return }
        environment.log.note(
            .disk, "second-copy-stopped", level: .error,
            [
                "device": .text(copy.names[uid] ?? uid), "arm": .number(Int64(arm)), "cause": .text("\(cause)"),
                "status": .status(status),
            ])
    }

    /// The copy of an earlier take goes when it ended; the copy of the current take stays until
    /// the next `begin`, so a late report still sets the outcome of `lastTake`.
    private func store(_ copy: SecondCopyTake, generation copyGeneration: Int) {
        secondCopyTakes[copyGeneration] = copyGeneration != generation && copy.ended ? nil : copy
    }

    private static func status(of report: SecondCopyReport) -> Int32 {
        if case .writeFailed(_, let status) = report { status } else { 0 }
    }

    /// True when each copy writer of each take sent `finished`, or no take has a copy.
    public var secondCopyEnded: Bool { !secondCopyTakes.values.contains(where: \.writing) }

    /// The wait of `dirigible record`: it waits for the copy wait of the last stop, then until
    /// `secondCopyEnded`, and returns the outcome of `lastTake`. That outcome is final: the last
    /// `finished` report sets it. It has no bound; a cancel ends it early.
    public func waitForSecondCopies() async -> SecondCopyOutcome? {
        await secondCopyWait?.value
        while !secondCopyEnded {
            do { try await Task.sleep(for: .milliseconds(10)) } catch { break }
        }
        return lastTake?.secondCopy
    }

    /// The copy wait of take `number`, after the `serialized` turn of its stop: it waits until each
    /// copy writer sent `finished` or until `deadline`, writes the outcome to the journal, then sets
    /// the outcome of `lastTake` while `generation` is `copyGeneration`. It reads the copy of its own
    /// generation, also when a later take began before this wait ran. It polls, so it holds no
    /// thread.
    func waitForSecondCopy(take number: Int, generation copyGeneration: Int, by deadline: ContinuousClock.Instant)
        async
    {
        while let copy = secondCopyTakes[copyGeneration], copy.writing {
            let now = environment.secondCopyNow()
            guard now < deadline else { break }
            do { try await Task.sleep(for: min(.milliseconds(10), deadline - now)) } catch { break }
        }
        guard var copy = secondCopyTakes[copyGeneration] else { return }
        let (outcome, cause): (String, SecondCopyCause?) =
            switch copy.outcome {
            case nil: ("none", nil)
            case .complete: ("complete", nil)
            case .incomplete(_, let cause): ("incomplete", cause)
            }
        environment.log.note(
            .disk, "second-copy-outcome", level: cause == nil ? .notice : .error,
            [
                "take": .number(Int64(number)), "outcome": .text(outcome),
                "cause": .text(cause.map { "\($0)" } ?? "none"),
            ])
        copy.waited = true
        store(copy, generation: copyGeneration)
        if copyGeneration == generation { lastTake?.secondCopy = copy.outcome }
    }
}
