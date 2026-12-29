import DirigibleCore

/// The read interface of the Player: one reading of the running play.
extension Player {
    /// `played` is the number of the last play that the Player started; `frame` is the position.
    /// `stop` is a stop that the user did not ask for; `faults` are the read faults of the feed.
    struct Reading: Sendable {
        var number: Int
        var played: Int
        var frame: Frames
        /// `frame` comes from the node time. False before the first render, and after the system
        /// stopped the engine: then `frame` is the start of the feed.
        var heard: Bool
        var ended: Bool
        /// The engine runs: a play started and no stop came.
        var running: Bool
        var stop: PlaybackStop?
        var faults: [FileID: MediaFault]
        /// The loudness of the heard frame (decision 0033).
        var loudness: LoudnessValues
        /// The output term of the last play start, or why it has none (decision 0070, **Anchor**).
        var term: Result<OutputTerm, OutputTermFault>
        /// The start host time of a take play in nanoseconds; nil for a plain play (0070).
        var realStart: UInt64?
        /// The reductions of the heard chunk (decision 0084 D8): `MixReader.reductions`.
        var compression: [TrackID: Float]
        /// The de-ess cuts of the heard chunk (decision 0086): `MixReader.deessReductions`.
        var deess: [TrackID: Float]
        /// The noise gate cuts of the heard chunk (decision 0088): `MixReader.gateReductions`.
        var gate: [TrackID: Float]
        /// The noise gate levels of the heard chunk: `MixReader.gateLevels`.
        var gateLevels: [TrackID: Float]
    }
}
