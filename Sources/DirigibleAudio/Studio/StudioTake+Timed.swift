import DirigibleCore

/// What a take with a length records over, and when it stops.
public enum TimedTake: Hashable, Sendable {
    /// From the playhead to the end of the take.
    case open(Duration)
    /// From the playhead to `until`. The take stops alone.
    case fixed(until: Frames)

    /// The time that a take over a range records after the end of the range: the crossfade there needs its first
    /// frames, and the rest shows that a word goes on.
    public static let tail = Duration.seconds(2)

    public var range: Recording.Range? {
        switch self {
        case .open: nil
        case .fixed(let end): Recording.Range(end: end, length: .fixed)
        }
    }

    /// The record time of the take from `playhead` on.
    public func length(from playhead: Frames, sampleRate: Int) -> Duration {
        switch self {
        case .open(let length): length
        case .fixed(let end): Duration.seconds(Double((end - playhead).count) / Double(sampleRate)) + Self.tail
        }
    }
}

/// The takes with a length: `dirigible record`, and the take of an agent.
extension Studio {
    /// Records the take `timed`, then stops it, the call of `dirigible record`. With
    /// `preRoll`, the take plays the pre-roll first, as `startRecording`. A disk-low stop, a stop
    /// from another caller, or a cancel of this call can end it early; then it returns soon after
    /// that end. It returns after the raw sweep job (decision 0071) of the take.
    /// Throws what `startRecording` throws, or the finalize error; then `lastTake` still has the
    /// result and the take stays pending.
    public func record(armed: [TrackID], playhead: Frames, for timed: TimedTake, preRoll: Int? = nil)
        async throws(StudioError) -> TakeResult
    {
        // The generation, not the take number, tells this take from a new one that another
        // caller starts. The timer of the timed start stops the take (`timedTakeStop`).
        let (take, mine) = try await beginTimed(armed: armed, playhead: playhead, timed: timed, preRoll: preRoll)
        while generation == mine, transport == .recording(take: take) {
            // A cancel ends the take now, as an early end.
            do { try await Task.sleep(for: .milliseconds(50)) } catch { break }
        }
        if generation == mine, transport == .recording(take: take) { try await stopRecording() }
        // Another stop ended the take; wait for its finalize. A start of another caller sets
        // `isStarting` before its first suspension and changes `generation` only at `begin`, so
        // also wait until that start begins its take or fails. The sleep is in a task of its own,
        // so a cancel of this call does not make the wait spin.
        while generation == mine, transport == .finalizing(take: take) || isStarting {
            await Task { try? await Task.sleep(for: .milliseconds(10)) }.value
        }
        await rawSweep
        await secondCopyWait?.value
        // Another caller can start a new take before this call wakes; that start clears the
        // result, and a finalize error is then of the new take. A start that fails keeps both.
        guard generation == mine, let lastTake else { throw .busy }
        if let takeError { throw takeError }
        return lastTake
    }

    /// `startRecording` for the take `timed`, the take of an agent (decision 0048). Each writer ends
    /// with the sound of the take start H_T + the length (`DeviceWriter.end`), and `takeTimer` stops
    /// the take after the frames in flight (`timedTakeStop`). A stop before cancels the timer. Returns the take.
    public func startRecording(armed: [TrackID], playhead: Frames?, for timed: TimedTake, preRoll: Int? = nil)
        async throws(StudioError) -> Int
    {
        try await beginTimed(armed: armed, playhead: playhead, timed: timed, preRoll: preRoll).take
    }

    /// The timed start of `startRecording(armed:playhead:for:preRoll:)` and `record`, with the
    /// generation.
    private func beginTimed(armed: [TrackID], playhead: Frames?, timed: TimedTake, preRoll: Int?)
        async throws(StudioError) -> (take: Int, generation: Int)
    {
        let (take, mine, stop) = try await beginRecording(
            armed: armed, playhead: playhead, timed: timed, preRoll: preRoll)
        // A stop can end the take before the start returns: then no timer.
        guard transport == .recording(take: take), let stop else { return (take, mine) }
        let (wait, clock) = (environment.takeStop, environment.hostNanos)
        takeTimer = Task { [weak self] in
            await wait(stop, clock)
            guard !Task.isCancelled else { return }
            try? await self?.stopRecording()
        }
        return (take, mine)
    }

    /// The nanoseconds of `duration`, saturated, so a very long duration cannot trap.
    static func saturatedNanos(_ duration: Duration) -> UInt64 {
        let nanos = max(0, duration / .nanoseconds(1))
        return nanos < 0x1p64 ? UInt64(nanos) : .max
    }
}
