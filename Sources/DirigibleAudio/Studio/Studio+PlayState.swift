import DirigibleCore
import Foundation

/// The playback state of a studio (decision 0016). `Studio` stores one value of it.
struct PlayState {
    /// A stop and a play start clear `compression`, `deess`, `gate`, and `gateLevels`, so a play shows
    /// no value of the play before it.
    var playback: Playback = .stopped {
        didSet {
            guard (playback == .stopped) != (oldValue == .stopped) else { return }
            (compression, deess, gate, gateLevels) = ([:], [:], [:], [:])
        }
    }
    /// At open: the session end, so Record in a reopened session appends. Not saved.
    var playhead: Frames {
        didSet { playheadTime = .now }
    }
    /// The instant of the last write of `playhead`: a poll, a seek, or a stop. The timeline draws
    /// the playhead line from it between two polls (decision 0017).
    var playheadTime = ContinuousClock.now
    /// Where Shift-Space goes: set by a play from stopped and by a seek.
    var startPoint: Frames
    var playbackStop: PlaybackStop?
    /// The last feed number. Only a play, a stop, a seek, and a shuttle change take a new one.
    var feed = 0
    /// The end of a play that `Studio.play(from:to:)` started, with the feed number that it
    /// belongs to. Only that call and a seek before the end set it.
    var end: (feed: Int, frame: Frames)?
    /// The feed number of a play from the session end that does not run yet. `playhead` is still at
    /// its old place, so a stop or a take start does not read the Player position of that feed: the
    /// Player sets it to 0 before the engine starts.
    var unheard: Int?
    /// The last session revision sent to the Player. An edit takes a revision, not a feed number.
    var revision = 0
    /// The change of a drag: each session that the Player gets has it, until `endPreview`.
    var preview: (track: TrackID, change: TrackSoundChange)?
    /// The armed tracks, T, and the end of the range of a pre-roll take, from its take play start to
    /// its end: each session that the Player gets is the take mix (decision 0070).
    var takeMix: (armed: [TrackID], from: Frames, until: Frames?)?
    /// The vari-speed of a 1x play (decision 0052): window state, 1x at open.
    var speed = Speed.one
    /// The compressor reductions of the last Player reading (decision 0084 D8).
    var compression: [TrackID: Float] = [:]
    /// The de-ess cuts of the last Player reading (decision 0086).
    var deess: [TrackID: Float] = [:]
    /// The noise gate cuts of the last Player reading (decision 0088).
    var gate: [TrackID: Float] = [:]
    /// The noise gate levels of the last Player reading.
    var gateLevels: [TrackID: Float] = [:]
    /// Made at the first play from `environment.playerOutput`.
    var player: Player?
    /// Reads the Player every 33 ms while `playback` is `.playing`.
    var poll: Task<Void, Never>?

    /// The end of the running play: valid only while the feed number is the one that set it, so
    /// each new feed number that sets no end drops it.
    var bound: Frames? { end?.feed == feed ? end?.frame : nil }

    init(at playhead: Frames) {
        self.playhead = playhead
        startPoint = playhead
    }
}

extension Studio {
    public var playback: Playback { play.playback }
    /// Live while playing: the poll sets it every 33 ms.
    public var playhead: Frames { play.playhead }
    /// The instant of the last poll or set of `playhead`.
    public var playheadTime: ContinuousClock.Instant { play.playheadTime }
    /// The last stop of playback that the user did not ask for. A new play clears it.
    public var playbackStop: PlaybackStop? { play.playbackStop }
    /// The vari-speed of a 1x play (decision 0052).
    public var speed: Speed { play.speed }
    /// The gain reduction in dB of each compressed track in the sound that plays (decision 0084
    /// D8): the Player value in play, else the record monitor value. A track with no value has no
    /// compressor that plays.
    public var compression: [TrackID: Float] {
        guard play.playback == .stopped else { return play.compression }
        return listeners.values.reduce(into: [:]) { $0.merge($1.listener.reductions()) { max($0, $1) } }
    }
    /// The largest de-ess cut in dB of each de-essed track in the sound that plays (decision 0086):
    /// the Player value in play, else the record monitor value. A track with no value has no de-ess
    /// that plays.
    public var deessReductions: [TrackID: Float] {
        guard play.playback == .stopped else { return play.deess }
        return listeners.values.reduce(into: [:]) { $0.merge($1.listener.deessReductions()) { max($0, $1) } }
    }
    /// The largest noise gate cut in dB of each gated track in the sound that plays (decision 0088):
    /// the Player value in play, else the record monitor value. A track with no value has no noise
    /// gate that plays.
    public var gateReductions: [TrackID: Float] {
        guard play.playback == .stopped else { return play.gate }
        return listeners.values.reduce(into: [:]) { $0.merge($1.listener.gateReductions()) { max($0, $1) } }
    }
    /// The largest level in dB that the noise gate of each gated track compared with its threshold in
    /// the sound that plays (decision 0088): the Player value in play, else the record monitor value.
    /// A track with no value has no noise gate that plays, or digital silence.
    public var gateLevels: [TrackID: Float] {
        guard play.playback == .stopped else { return play.gateLevels }
        return listeners.values.reduce(into: [:]) { $0.merge($1.listener.gateLevels()) { max($0, $1) } }
    }
    /// The system has the speed unit; else the speed stays 1 (decision 0052). One lookup for each
    /// environment, with no instance, so the main actor loads no audio unit.
    public var canChangeSpeed: Bool {
        if let found = speedUnitFound { return found }
        let found = environment.speedUnit() != nil
        speedUnitFound = found
        return found
    }
    /// The frame that Previous Clip and Previous Marker look before. During play it is 0.5 s
    /// before the playhead: the playhead is past an edge or a marker when the user hears it, so
    /// a press just after it goes to the one before it (code gate 1).
    public var previousFrom: Frames {
        play.playback == .stopped ? play.playhead : play.playhead - Frames(session.sampleRate / 2)
    }
}
