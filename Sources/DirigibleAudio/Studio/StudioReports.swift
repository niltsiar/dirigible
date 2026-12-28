import DirigibleCore

extension Studio {
    /// The report closure of the device writers. They call it on their queues, so it is built
    /// in a nonisolated context (AGENTS.md) and hops to the main actor.
    nonisolated static func reporter(to studio: Studio, generation: Int) -> @Sendable (Report) -> Void {
        { [weak studio] report in Task { @MainActor in studio?.apply(report, generation: generation) } }
    }

    /// A copy report goes to the copy of its own take, also after a later take began. Any other
    /// report of another take, also one with the same number, or of a take that ended, changes
    /// nothing. The live store takes `.levels` until the hand-off (`Studio+Live.swift`).
    func apply(_ report: Report, generation: Int) {
        switch report {
        case .secondCopy(let uid, let copy):
            applySecondCopy(copy, uid: uid, generation: generation)
        case .state(let take, let arm, let state, _):
            guard generation == self.generation, transport == .recording(take: take), armed.indices.contains(arm - 1)
            else { return }
            liveTracks[armed[arm - 1].id]?.state = state
            if state == .deviceLost {
                liveTracks[armed[arm - 1].id]?.peak = 0
                liveTracks[armed[arm - 1].id]?.shortTerm = nil
            }
        case .levels(let take, let arms, let latencyNanos, let droppedFrames):
            guard generation == self.generation else { return }
            // The live store takes the final drains of the finalize too, through its own arm map.
            if transport == .recording(take: take) || transport == .finalizing(take: take) {
                let now = hostNanosNow()
                for (arm, level) in arms {
                    if let track = live.arms[arm] {
                        addLive(track: track, level: level, latencyNanos: latencyNanos, now: now)
                    }
                }
            }
            guard transport == .recording(take: take) else { return }
            meter(arms.compactMap { armed.indices.contains($0 - 1) ? (armed[$0 - 1].id, $1) : nil }, droppedFrames)
        }
    }
}

extension Studio {
    /// The report closure of a monitor writer, built in a nonisolated context as `reporter`.
    nonisolated static func monitorReporter(to studio: Studio, number: Int, uid: String) -> @Sendable (Report) -> Void {
        { [weak studio] report in Task { @MainActor in studio?.applyMonitor(report, number: number, uid: uid) } }
    }

    /// A report of a monitor writer that is not the current one of `uid`, or that comes while
    /// take writers exist, changes nothing. A come back (`.recording`) is `.monitoring`.
    func applyMonitor(_ report: Report, number: Int, uid: String) {
        guard writers.isEmpty, let monitor = monitors[uid], monitor.number == number else { return }
        switch report {
        case .state(_, let arm, let state, _):
            guard monitor.tracks.indices.contains(arm - 1) else { return }
            let id = monitor.tracks[arm - 1].id
            liveTracks[id]?.state = state == .recording ? .monitoring : state
            if state == .deviceLost || state == .retryStopped {
                liveTracks[id]?.peak = 0
                liveTracks[id]?.shortTerm = nil
            }
        case .levels(_, let arms, _, let droppedFrames):
            let tracks = monitor.tracks
            meter(arms.compactMap { tracks.indices.contains($0 - 1) ? (tracks[$0 - 1].id, $1) : nil }, droppedFrames)
        case .secondCopy:
            return
        }
    }
}

extension Studio {
    /// Writes the levels of one report to `liveTracks` in one write, so its `didSet` runs once, and
    /// only when the report changes a track. The signal fact changes no state of a worse fault.
    fileprivate func meter(_ levels: [(TrackID, ArmLevel)], _ droppedFrames: Int) {
        var tracks = liveTracks
        for (id, level) in levels {
            tracks[id]?.peak = level.peak
            tracks[id]?.shortTerm = level.shortTerm
            tracks[id]?.hasInput = level.hasInput
            switch tracks[id]?.state {
            case .recording, .monitoring: if level.noSignal { tracks[id]?.state = .noSignal }
            case .noSignal: if !level.noSignal { tracks[id]?.state = writers.isEmpty ? .monitoring : .recording }
            default: break
            }
            tracks[id]?.droppedFrames = droppedFrames
        }
        if tracks != liveTracks { liveTracks = tracks }
    }
}
