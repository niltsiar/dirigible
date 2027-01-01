import DirigibleAudio
import DirigibleCore
import DirigibleMCP
import Foundation
import Observation

extension TimedTake {
    /// `length` in seconds, to the microsecond, so a text of it has no digits of a rounding error.
    func seconds(from playhead: Frames, sampleRate: Int) -> Double {
        (length(from: playhead, sampleRate: sampleRate) / .microseconds(1)).rounded() / 1_000_000
    }
}

/// One record request of an agent (decision 0048). The window resolves the tracks and the start
/// at the ask, so the take records what the sheet shows. It is `checking` while the app reads the
/// disk room (decision 0050), `waiting` while the sheet shows, and `starting` after Record.
/// `begin()` moves to `starting` and stops the end of the answer time in one step. `finish` gives
/// the reply once, stops the timer, and ends the activity token.
@MainActor @Observable
final class ConsentRequest {
    enum Phase { case checking, waiting, starting }

    static let activityReason = "An agent asks the user to record."

    let agent: AgentName
    let tracks: [TrackID]
    let names: [String]
    let start: Frames
    let timed: TimedTake
    /// The record time of the take, with the time after the end of a range.
    let seconds: Double
    /// The pre-roll in seconds that plays (`playedPreRoll`), or nil for no pre-roll.
    let preRoll: Int?
    /// The request tracks with audio that the take replaces at the ask (C15): the sheet names them.
    let over: [Track]
    /// The bridge connection of the call, or nil (decision 0050).
    let connection: AgentConnection?
    /// True when the sheet shows the grant checkbox (C1), and the state of that checkbox.
    let offersGrant: Bool
    var grantChecked = false
    /// The window grant that this take starts under, or nil (`endGrant`).
    @ObservationIgnored var grant: ConsentGrant?
    /// The names of the request tracks with an app route (C9).
    let appTracks: [String]
    /// The route of each request track at the ask: the routes that the sheet shows.
    let routes: [TrackID: Route]
    private(set) var phase = Phase.checking
    /// True when a press of Record counts (C8). The window sets it.
    var recordEnabled = false
    /// The time that the sheet window became key, or nil while it is not key.
    @ObservationIgnored var keySince: ContinuousClock.Instant?
    /// The wait that enables Record after the click delay.
    @ObservationIgnored var keyWait: Task<Void, Never>?
    /// The observers of the key state of the sheet window.
    @ObservationIgnored var keyObservers: [any NSObjectProtocol] = []
    /// Keeps the timer of the answer time on time while App Nap could slow a hidden app. It lets
    /// the system sleep (probe P3).
    @ObservationIgnored private(set) var activity: LatencyActivity?
    @ObservationIgnored var expiry: Task<Void, Never>?
    @ObservationIgnored var attentionRequest: Int?
    @ObservationIgnored private var reply: CheckedContinuation<RecordAnswer, Never>?
    /// The first answer, or nil while the request lives. Each later reader gets it (`endConsent`).
    @ObservationIgnored private(set) var answer: RecordAnswer?

    init(
        agent: AgentName, tracks: [Track], start: Frames, timed: TimedTake, sampleRate: Int, preRoll: Int? = nil,
        over: [Track], connection: AgentConnection? = nil
    ) {
        (self.agent, self.start, self.timed, self.preRoll, self.over) = (agent, start, timed, preRoll, over)
        seconds = timed.seconds(from: start, sampleRate: sampleRate)
        (self.tracks, names) = (tracks.map(\.id), tracks.map(\.name))
        self.connection = connection
        offersGrant = ConsentGrant.offered(tracks: tracks, over: over, seconds: seconds, connection: connection)
        appTracks = tracks.filter { if case .app = $0.route { true } else { false } }.map(\.name)
        routes = Dictionary(uniqueKeysWithValues: tracks.compactMap { track in track.route.map { (track.id, $0) } })
        activity = LatencyActivity(reason: Self.activityReason)
    }

    /// True when the take replaces audio that the session then keeps as an earlier reading (decision 0090).
    var keepsOldAudio: Bool { timed.range != nil && !over.isEmpty }

    /// Waits for the one answer. The window calls it right after the ask, with no await between.
    func wait() async -> RecordAnswer { await withCheckedContinuation { reply = $0 } }

    /// True when the take is the one that the sheet showed: each request track has the route of the ask in
    /// `session`, and the take replaces audio on no track that had none to replace at the ask.
    func matchesSheet(in session: Session) -> Bool {
        tracks.allSatisfy { session.track($0)?.route == routes[$0] }
            && recordOverTracks(session, tracks, from: start, to: timed.range?.end)
                .allSatisfy { now in over.contains { $0.id == now.id } }
    }

    /// The checks passed: the sheet shows.
    func ask() { phase = .waiting }

    func begin() {
        phase = .starting
        expiry?.cancel()
    }

    func finish(_ answer: RecordAnswer) {
        self.answer = answer
        expiry?.cancel()
        keyWait?.cancel()
        for observer in keyObservers { NotificationCenter.default.removeObserver(observer) }
        keyObservers = []
        activity = nil
        reply?.resume(returning: answer)
        reply = nil
    }
}
