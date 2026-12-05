import DirigibleCore
import Foundation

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

    /// A stopped arm shows over a recording one; between stopped arms, the lowest rank shows.
    var shown: SecondCopyState {
        let causes = states.values.flatMap(\.values).compactMap { state -> SecondCopyCause? in
            if case .stopped(let cause) = state { cause } else { nil }
        }
        return causes.min { $0.rank < $1.rank }.map(SecondCopyState.stopped) ?? .recording
    }

    func outcome(package: URL?, unfinished: Bool) -> SecondCopyOutcome {
        if let lowestRankCause { return .incomplete(package, lowestRankCause) }
        guard let package, !unfinished else { return .incomplete(package, .unfinished) }
        return .complete(package)
    }
}

/// The second copy of the take that records or of the last take.
struct SecondCopyTake {
    let package: SecondCopyPackage
    /// The copy writer of each device writer, by device UID.
    let writers: [String: SecondCopyWriter]
    /// The device name of each device UID, for the journal.
    let names: [String: String]
    var arms = SecondCopyArms()
    /// The copy writers that sent `finished`.
    var finished = 0
    /// Set when the copy wait ends.
    var outcome: SecondCopyOutcome?
}

extension Studio {
    /// The copy setup of the device writer of `uid`, for `begin`. Its reports reach `report`.
    nonisolated static func secondCopySetup(
        uid: String, package: SecondCopyPackage, take: Int, environment: CaptureEnvironment,
        report: @escaping @Sendable (Report) -> Void
    ) -> SecondCopySetup {
        SecondCopySetup(
            files: TakeFiles(take: take, folder: { () throws(SessionFileError) -> URL in try package.captureFolder() }),
            bufferSeconds: environment.secondCopySeconds, bufferBytes: environment.secondCopyBytes,
            gate: environment.secondCopyGate, report: { report(.secondCopy(uid: uid, $0)) },
            onEnd: { package.writerEnded() })
    }

    /// A copy report of the take generation. Each change of an arm to stopped writes one journal
    /// line, also after the outcome. After the outcome, a fault still sets the kept cause, and the
    /// `finished` of the last copy writer turns `incomplete(unfinished)` into `complete` when the
    /// take reported no cause.
    func applySecondCopy(_ report: SecondCopyReport, uid: String) {
        guard var copy = secondCopyTake else { return }
        let state: SecondCopyState
        let arm: Int
        switch report {
        case .finished:
            copy.finished += 1
            if case .incomplete(let package?, .unfinished) = copy.outcome, copy.finished == copy.writers.count,
                copy.arms.lowestRankCause == nil
            {
                copy.outcome = .complete(package)
                lastTake?.secondCopy = copy.outcome
            }
            secondCopyTake = copy
            return
        case .recording(let number): (state, arm) = (.recording, number)
        case .writeFailed(let number, let status): (state, arm) = (.stopped(SecondCopyCause(status: status)), number)
        case .tooSlow(let number): (state, arm) = (.stopped(.tooSlow), number)
        }
        if copy.arms.apply(uid: uid, arm: arm, state), case .stopped(let cause) = state {
            environment.log.note(
                .disk, "second-copy-stopped", level: .error,
                [
                    "device": .text(copy.names[uid] ?? uid), "arm": .number(Int64(arm)),
                    "cause": .text("\(cause)"), "status": .status(Self.status(of: report)),
                ])
        }
        secondCopyTake = copy
        guard copy.outcome == nil, case .recording = transport else { return }
        secondCopyState = copy.arms.shown
    }

    private static func status(of report: SecondCopyReport) -> Int32 {
        if case .writeFailed(_, let status) = report { status } else { 0 }
    }

    /// Tests only: each copy writer of the last take sent `finished`.
    var secondCopyEnded: Bool { secondCopyTake.map { $0.finished == $0.writers.count } ?? true }

    /// The copy wait of a stop, after its `serialized` turn: it waits for each copy writer until
    /// `deadline`, then sets the outcome of `lastTake` while `generation` is `take`.
    func waitForSecondCopy(generation take: Int, by deadline: ContinuousClock.Instant) async {
        guard generation == take, let writers = secondCopyTake?.writers.values else { return }
        var unfinished = false
        for writer in writers {
            if await !writer.finished(by: deadline) { unfinished = true }
        }
        guard generation == take, var copy = secondCopyTake else { return }
        let outcome = copy.arms.outcome(package: copy.package.url, unfinished: unfinished)
        copy.outcome = outcome
        secondCopyTake = copy
        lastTake?.secondCopy = outcome
    }
}
