import DirigibleCore

/// The pre-roll start S of a take at `playhead`: `seconds` before it, and 0 at the earliest.
func preRollStart(playhead: Frames, seconds: Int, rate: Int) -> Frames {
    max(.zero, playhead - Frames(seconds * rate))
}

/// The whole seconds of the pre-roll `seconds` that play before a take at `playhead`: at most the
/// whole seconds of the playhead, so S is never cut at 0. Nil when none play.
public func playedPreRoll(_ seconds: Int?, playhead: Frames, rate: Int) -> Int? {
    guard let seconds else { return nil }
    let played = min(seconds, playhead.count / rate)
    return played > 0 ? played : nil
}

/// The take start host time H_T of a pre-roll take (decision 0070, **Anchor**): the host time
/// that frame S starts at (`realStart`), the output term, and the span from S to T.
func takeStartHostNanos(realStart: UInt64, term: OutputTerm, from start: Frames, to playhead: Frames, rate: Int)
    -> UInt64
{
    realStart + term.nanos(sessionRate: rate)
        + UInt64((Double((playhead - start).count) * 1e9 / Double(rate)).rounded())
}

/// The longest wait of a stop for the frames in flight (decision 0070, **Stop**), in nanoseconds
/// after the end of the take: the input latency + 250 ms, and 1 s at most, so a device that reports
/// a very large latency cannot hold the stop.
func inputTail(latencyNanos: UInt64) -> UInt64 { min(latencyNanos, 750_000_000) + 250_000_000 }

/// The host time of the stop of a timed take (decision 0048, amended by 0070): the writer end +
/// the `inputTail` of the largest input latency of `devices`, so the frames in flight reach the
/// writers.
func timedTakeStop(end: UInt64, devices: [InputDevice]) -> UInt64 {
    let latency = UInt64(devices.map(\.latencyNanos).max() ?? 0)
    let (stop, overflow) = end.addingReportingOverflow(inputTail(latencyNanos: latency))
    return overflow ? .max : stop
}

/// The take mix of a pre-roll take (decision 0070, **Take mix**): `session` with the clips of the
/// armed tracks cleared from T to `end`, the end of the range of the take, or to the session end
/// with no range. A T at or after that end clears nothing.
func takeMix(_ session: Session, armed: [TrackID], from playhead: Frames, until end: Frames? = nil) -> Session {
    let end = min(end ?? session.end, session.end)
    guard playhead < end else { return session }
    var mix = session
    // An unknown track throws before a change, so the mix is then the session.
    try? mix.clear(playhead..<end, on: armed)
    return mix
}
