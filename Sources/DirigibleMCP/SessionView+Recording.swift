import DirigibleCore

extension SessionView {
    /// The take that runs or waits for finalize.
    struct RecordingView: Encodable {
        let take: Int
        let playheadFrame: Int
        let takeStartHostTimeNanos: UInt64
        let armedTracks: [String]
        /// True for a pre-roll take; left out for a plain take.
        let preRoll: Bool?

        init(_ recording: Recording) {
            take = recording.take
            playheadFrame = recording.playheadFrame.count
            takeStartHostTimeNanos = recording.takeStartHostTimeNanos
            armedTracks = recording.armedTracks.map(\.rawValue)
            preRoll = recording.isPreRoll ? true : nil
        }
    }
}
