/// A take that runs or waits for finalize (decisions 0003 and 0004). It holds the take anchor.
public struct Recording: Hashable, Sendable {
    /// The take numbers that a stem can hold: 1 to 9 digits (decision 0012).
    public static let takes = 1...999_999_999

    /// The timeline range that the take replaces, from `playheadFrame` to `end`.
    public struct Range: Hashable, Sendable {
        public enum Length: String, Sendable {
            /// The take clip ends at `end`.
            case fixed
            /// The finalize gives the range the length of the take, and moves the later audio of all tracks.
            case free
        }

        /// The end of the range before the take. `Session.setRecording` refuses an end that is not
        /// after `playheadFrame`.
        public let end: Frames
        public let length: Length

        public init(end: Frames, length: Length) {
            (self.end, self.length) = (end, length)
        }
    }

    /// In `takes`; `Session.setRecording` refuses other values.
    public var take: Int
    public var playheadFrame: Frames
    public var takeStartHostTimeNanos: UInt64
    public var armedTracks: [TrackID]
    /// A take that starts with a pre-roll. An older build refuses its `session.xml` and its anchor
    /// as newer (decision 0024), so it never places the take audio from the take start.
    public var isPreRoll: Bool
    /// Nil for a take that replaces everything from `playheadFrame` to its own end.
    public var range: Range?

    public init(
        take: Int, playheadFrame: Frames, takeStartHostTimeNanos: UInt64, armedTracks: [TrackID],
        isPreRoll: Bool = false, range: Range? = nil
    ) {
        self.take = take
        self.playheadFrame = playheadFrame
        self.takeStartHostTimeNanos = takeStartHostTimeNanos
        self.armedTracks = armedTracks
        self.isPreRoll = isPreRoll
        self.range = range
    }
}
