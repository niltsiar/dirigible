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
        /// The end of the range that the take replaces, and `fixed` or `free`. Left out with no range.
        let rangeEnd: Int?
        let rangeLength: String?

        init(_ recording: Recording) {
            take = recording.take
            playheadFrame = recording.playheadFrame.count
            takeStartHostTimeNanos = recording.takeStartHostTimeNanos
            armedTracks = recording.armedTracks.map(\.rawValue)
            preRoll = recording.isPreRoll ? true : nil
            rangeEnd = recording.range?.end.count
            rangeLength = recording.range?.length.rawValue
        }
    }
}
