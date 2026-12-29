import DirigibleCore

/// The signal check of one arm of a device track (decision 0015, **No signal**): after
/// 5.0 s of records with only zero samples, the track shows No signal until its first sample that
/// is not zero. After that sample, only a come back starts the check again, because a person can
/// mute to listen. An app track has `SilenceCheck`.
struct SignalCheck {
    /// The zeros before the warning, in nanoseconds of host time.
    static let limit: Int64 = 5_000_000_000
    /// A longer time between two records is a hole, as with a device that starts slowly.
    static let hole: Int64 = 1_000_000_000

    /// The host times of the first and the last record of a drain, from its last hole on.
    struct Span {
        let first: UInt64
        let last: UInt64

        init(_ before: Span?, adding host: UInt64) {
            let joined = before.flatMap { nanos(from: $0.last, to: host) > SignalCheck.hole ? nil : $0 }
            first = joined?.first ?? host
            last = host
        }
    }

    /// The first and the last record of the zeros.
    private var zeros: (first: UInt64, last: UInt64)?
    /// A sample that is not zero came since the start of the writer or the last come back.
    private var heard = false
    private var warns = false
    /// The two facts of the take. No come back clears them: a new take has a new writer.
    private var heardInTake = false
    private var warnedInTake = false

    /// The arm showed No signal, and it got no sound in the take.
    var isSilentTake: Bool { warnedInTake && !heardInTake }

    /// Takes one drain and returns "no signal now". `span` holds the written records of the drain,
    /// nil with none. `counts` is false in the tail of a stop: a sound counts there, zeros do not.
    mutating func take(_ span: Span?, heard sound: Bool, counts: Bool = true) -> Bool {
        if sound { (heard, heardInTake, warns) = (true, true, false) }
        guard counts, !heard, let span else { return warns }
        let joined = zeros.flatMap { nanos(from: $0.last, to: span.first) > Self.hole ? nil : $0 }
        let first = joined?.first ?? span.first
        zeros = (first, span.last)
        if nanos(from: first, to: span.last) >= Self.limit { (warns, warnedInTake) = (true, true) }
        return warns
    }

    /// The device came back: it can give only zeros now, also after a sound.
    mutating func comeBack() { (zeros, heard, warns) = (nil, false, false) }
}

extension DeviceWriter {
    /// Puts the signal fact of each arm in the levels of its drain. It goes with each report, so
    /// a write error that ends does not hide it.
    func checkSignal(_ span: SignalCheck.Span?, in levels: inout [Int: ArmLevel]) {
        guard app == nil else { return }
        for arm in tracks.arms {
            let sound = (levels[arm]?.peak ?? 0) > 0
            let silent = signals[arm, default: SignalCheck()].take(span, heard: sound, counts: phase == .running)
            levels[arm]?.noSignal = silent
        }
    }

    /// The arms that showed No signal and got no sound in the take, and with no gap, the arms of a
    /// device that gave no record. Read it after the finish: a sound in the tail counts.
    func noSignalArms() async -> [Int] {
        await withCheckedContinuation { done in
            queue.async { [self] in
                done.resume(
                    returning: tracks.arms.filter {
                        signals[$0]?.isSilentTake == true || (gaveNoRecord && tracks.gaps[$0] == nil)
                    })
            }
        }
    }
}
