import DirigibleAudio
import DirigibleCore
import DirigibleMCP
import Foundation

/// A window grant (decision 0050): the user clicked Record with "Don't ask again until I close
/// this window" on. Later requests of the same connection on the same tracks with the same
/// routes start with no sheet, until the end or until the take length is used.
struct ConsentGrant {
    let connection: AgentConnection
    /// The route of each grant track that the sheet showed.
    let routes: [TrackID: DeviceRoute]
    /// The end on `ContinuousClock`, which counts the sleep of the Mac.
    let end: ContinuousClock.Instant
    /// The end on the wall clock, for the reply text.
    let wallEnd: Date
    /// The take length that the grant has left, in seconds. Only a grant take uses it.
    var secondsLeft = RecordRequest.grantTakeSeconds

    /// Nil when a route is an app route: a grant never covers an app.
    init?(connection: AgentConnection, routes: [TrackID: Route], end: ContinuousClock.Instant, wallEnd: Date) {
        var devices: [TrackID: DeviceRoute] = [:]
        for (id, route) in routes {
            guard let device = DeviceRoute(route) else { return nil }
            devices[id] = device
        }
        (self.connection, self.routes, self.end, self.wallEnd) = (connection, devices, end, wallEnd)
    }

    /// True when the request can get a grant (C1): it has a connection, each track has a device
    /// route, no track has a clip after the start, and the length is 2 h or less.
    static func offered(tracks: [Track], over: [Track], seconds: Double, connection: AgentConnection?) -> Bool {
        guard connection != nil, over.isEmpty, seconds <= RecordRequest.grantTakeSeconds else { return false }
        return tracks.allSatisfy { if case .device = $0.route { true } else { false } }
    }

    /// True when the grant starts this request with no sheet (C3): the same connection, the same
    /// tracks in any order with the same routes now, no record-over, a length within the length
    /// left, and before the end.
    func covers(
        _ tracks: [TrackID], seconds: Double, connection: AgentConnection?, in session: Session, over: [Track],
        now: ContinuousClock.Instant
    ) -> Bool {
        guard connection == self.connection, now < end, seconds <= secondsLeft, over.isEmpty else { return false }
        guard Set(tracks) == Set(routes.keys), tracks.count == routes.count else { return false }
        return tracks.allSatisfy { id in session.track(id)?.route == routes[id]?.route }
    }
}

/// The device route of a grant track. The type has no app route.
struct DeviceRoute: Equatable {
    let uid: String
    let channels: Route.Channels

    /// Nil for an app route.
    init?(_ route: Route) {
        guard case .device(let uid, let channels) = route else { return nil }
        (self.uid, self.channels) = (uid, channels)
    }

    var route: Route { .device(uid: uid, channels: channels) }
}

/// A take that an agent started, while it records (decision 0050): the take row, the Dock
/// badge, and the notification read it.
struct AgentTake: Equatable {
    let take: Int
    let agent: String?
    let tracks: [String]
    let seconds: Double
    let since: ContinuousClock.Instant
    /// The ID of the notification of the take, from the start to the end.
    let noticeID = UUID().uuidString
}

/// The agent record state of a window that outlives one request (decision 0050).
struct AgentRecordState {
    /// The take start of the window that goes on, of the user or an agent. A Close and a Quit clear it when
    /// the Studio has no take.
    var start: UUID?
    var grant: ConsentGrant?
    /// The agent take that records now, or nil (C12).
    var take: AgentTake?
    /// The times of the requests that showed a sheet or started a grant take (C11).
    var asks: [ContinuousClock.Instant] = []
    /// The clock of the grant end, the rate limit, and the key time. Tests give their own.
    var now: () -> ContinuousClock.Instant = { .now }
    /// The key time of the sheet before Record is enabled (C8). Tests of other rules give zero.
    var clickDelay = Duration.seconds(1)
    /// False in tests that give the key state of the sheet themselves: the key events of a test
    /// process are not under the control of the test.
    var followsKey = true
    /// Waits until an instant of `now`: the end of the click delay. Tests give their own.
    var delayWait: @MainActor (ContinuousClock.Instant) async -> Void = { try? await Task.sleep(until: $0) }
    /// The record time left of the request tracks (C10). Tests give their own.
    var readRecordTime: @MainActor (Studio, [TrackID]) async -> Duration? = { studio, tracks in
        await studio.remainingRecordTime(armed: tracks)
    }

    /// True when `RecordRequest.askLimit` requests came in the last `askWindow`. It drops the older
    /// times.
    mutating func tooMany(at now: ContinuousClock.Instant) -> Bool {
        asks.removeAll { now - $0 >= RecordRequest.askWindow }
        return asks.count >= RecordRequest.askLimit
    }
}

/// The tracks of a request, checked as the take start checks them: each one exists, has a
/// route, and is named once.
func consentTracks(_ ids: [TrackID], in session: Session) throws(StudioError) -> [Track] {
    var tracks: [Track] = []
    for id in ids {
        guard let track = session.track(id) else { throw .session(.unknownTrack(id)) }
        guard track.route != nil else { throw .noRoute(id) }
        guard !tracks.contains(where: { $0.id == id }) else { throw .channelInUse(id, id) }
        tracks.append(track)
    }
    return tracks
}

/// The tracks of `tracks` with audio from `start` to `end`, or to the end of the timeline for a nil `end`: a take
/// of that range records over them.
func recordOverTracks(_ session: Session, _ tracks: [TrackID], from start: Frames, to end: Frames?) -> [Track] {
    tracks.compactMap { session.track($0) }.filter { track in
        track.clips.contains { clip in clip.end > start && (end.map { clip.start < $0 } ?? true) }
    }
}

extension SessionWindow {
    /// True when the window grant, or the grant that the take starts under, covers the request now (decision
    /// 0050).
    func grantCovers(_ consent: ConsentRequest) -> Bool {
        guard let grant = consent.grant ?? agentRecord.grant, let session = studio?.session else { return false }
        return grant.covers(
            consent.tracks, seconds: consent.seconds, connection: consent.connection, in: session,
            over: recordOverTracks(session, consent.tracks, from: consent.start, to: consent.timed.range?.end),
            now: agentRecord.now())
    }

    /// A grant take: no sheet and no answer time. The request holds the window busy for agents
    /// during the start, and the window rules and the grant check run again after the microphone prompt.
    /// No click of the user stands behind this take, so it does not stay when its call ends before the
    /// reply (a cancel, a bridge that is gone, or the agent switch). A grant that ends after the check
    /// stops no take: the user can cancel a Quit to keep it.
    func grantTake(_ consent: ConsentRequest) async -> RecordAnswer {
        consentExpired = nil
        consent.grant = agentRecord.grant
        consent.begin()
        let start = await startTake(
            armed: consent.tracks, playhead: consent.start, timed: consent.timed, preRoll: consent.preRoll
        ) {
            [weak self, weak consent] in
            guard let self, let consent else { return .closed }
            if grantCallEnded { return .ended }
            return windowRefusal ?? (grantCovers(consent) ? nil : .grantChanged)
        }
        if case .started(let take) = start, grantCallEnded {
            endConsent(consent, .endedTake(take: take))
            // A task of its own: a cancelled task does not wait for the tail of the input.
            if studio?.transport == .recording(take: take) { await Task { await stop() }.value }
            return .endedTake(take: take)
        }
        var grant: GrantNote?
        if case .started(let take) = start {
            agentRecord.grant?.secondsLeft -= consent.seconds
            let left = agentRecord.grant
            grant = GrantNote(end: left?.wallEnd, secondsLeft: left?.secondsLeft ?? 0, noSheet: true)
            agentTakeStarted(consent, take: take)
        }
        if start.isBusy { beep() }
        return endConsent(consent, answer(start, consent, grant: grant))
    }

    /// True in the call of a grant take that ended, or whose window closes.
    private var grantCallEnded: Bool {
        if case .open = phase { return Task.isCancelled }
        return true
    }
}
