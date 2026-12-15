import DirigibleCore

/// The gain-reduction meter of the Player (decision 0084 D8), in the form of `PlayerLoudness`: it
/// keeps the reductions of each scheduled chunk and publishes them when the output has played the
/// chunk. So the value belongs to the heard frame, and a chunk that the output did not play never
/// shows.
struct CompressionMeter {
    /// The chunks of the running play that the output did not play yet, in order. The key is the
    /// end of the chunk in output frames from the play start.
    private var chunks: [(end: Int, reductions: [TrackID: Float])] = []
    /// The reductions of the last chunk that the output played: `MixReader.reductions` of its
    /// render. Empty while no play runs.
    private(set) var reductions: [TrackID: Float] = [:]

    /// The Player scheduled a chunk with `reductions`, which ends at `end` output frames.
    mutating func scheduled(_ reductions: [TrackID: Float], end: Int) {
        chunks.append((end, reductions))
    }

    /// The output played `played` frames of the play: publishes the last chunk that ends at or before it.
    mutating func heard(_ played: Int) {
        var fed = 0
        while fed < chunks.count, chunks[fed].end <= played { fed += 1 }
        guard fed > 0 else { return }
        reductions = chunks[fed - 1].reductions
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
        reductions = [:]
    }
}
