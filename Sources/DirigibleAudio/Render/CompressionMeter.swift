import DirigibleCore

/// The gain-reduction meter of the Player (decision 0084 D8), in the form of `PlayerLoudness`: it
/// keeps the compressor reductions, the de-ess cuts (decision 0086), and the noise gate cuts and
/// levels (decision 0088) of each scheduled chunk and publishes them when the output has played it.
/// So the value belongs to the heard frame, and a chunk that the output did not play never shows.
struct CompressionMeter {
    /// The values of one chunk.
    private struct Values {
        var reductions: [TrackID: Float] = [:]
        var deess: [TrackID: Float] = [:]
        var gate: [TrackID: Float] = [:]
        var gateLevels: [TrackID: Float] = [:]
    }

    /// The chunks of the running play that the output did not play yet, in order. The key is the
    /// end of the chunk in output frames from the play start.
    private var chunks: [(end: Int, values: Values)] = []
    /// The values of the last render, for the next chunk, and the storage of played chunks for the
    /// next renders.
    private var next = Values()
    private var spare: [Values] = []
    /// The values of the last chunk that the output played: `MixReader.reductions`,
    /// `MixReader.deessReductions`, `MixReader.gateReductions`, and `MixReader.gateLevels` of its
    /// render. Empty while no play runs.
    private var heard = Values()
    var reductions: [TrackID: Float] { heard.reductions }
    var deess: [TrackID: Float] { heard.deess }
    var gate: [TrackID: Float] { heard.gate }
    var gateLevels: [TrackID: Float] { heard.gateLevels }

    /// The Player rendered a chunk. Copies the values, so the reader keeps the only reference to its
    /// storage, and its next render reuses it (0084 D3).
    mutating func rendered(
        _ reductions: [TrackID: Float], deess: [TrackID: Float], gate: [TrackID: Float], gateLevels: [TrackID: Float]
    ) {
        next.reductions.removeAll(keepingCapacity: true)
        next.deess.removeAll(keepingCapacity: true)
        next.gate.removeAll(keepingCapacity: true)
        next.gateLevels.removeAll(keepingCapacity: true)
        for (track, value) in reductions { next.reductions[track] = value }
        for (track, value) in deess { next.deess[track] = value }
        for (track, value) in gate { next.gate[track] = value }
        for (track, value) in gateLevels { next.gateLevels[track] = value }
    }

    /// The Player scheduled the rendered chunk, which ends at `end` output frames.
    mutating func scheduled(end: Int) {
        chunks.append((end, next))
        next = spare.popLast() ?? Values()
    }

    /// The output played `played` frames of the play: publishes the last chunk that ends at or before it.
    mutating func heard(_ played: Int) {
        var fed = 0
        while fed < chunks.count, chunks[fed].end <= played { fed += 1 }
        guard fed > 0 else { return }
        heard = chunks[fed - 1].values
        for index in 0..<fed - 1 { spare.append(chunks[index].values) }
        chunks.removeFirst(fed)
    }

    /// An underrun restarts the node at output frame 0, after it played the `scheduled` frames of
    /// the old feed, as `PlayerLoudness.restart(scheduled:)`.
    mutating func restart(scheduled: Int) {
        heard(scheduled)
        chunks.removeAll()
    }

    /// The play ends: no chunk plays.
    mutating func stop() {
        chunks.removeAll()
        heard = Values()
    }
}
