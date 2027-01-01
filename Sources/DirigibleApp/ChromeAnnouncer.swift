import AppKit
import DirigibleAudio
import DirigibleCore

/// What VoiceOver hears from the chrome loop (decision 0023): each announcement is made once for
/// its change, so the state of the last one is kept here. `SessionChrome` calls it at each turn.
struct ChromeAnnouncer {
    /// The tracks of the last record-over warning that was announced. Only a different, not empty
    /// set of tracks announces again: a play across a clip end changes the clip, not the tracks.
    private var recordOver: [TrackID] = []
    /// The faults of each track that were announced and did not end. A track leaves the map with
    /// its live entry, and at a take start or end (new writers).
    private var faults: [TrackID: Set<LiveTrack.State>] = [:]
    /// The route of each track of `faults`: another source has its own faults.
    private var routes: [TrackID: Route] = [:]
    /// The faults that only a sound ends: a rearm or a come back with no sound announces nothing.
    private static let endedBySound: Set<LiveTrack.State> = [.noSound, .noAccess, .noSignal]
    /// The faults that a record ends. An attach does not: a device that attaches and gives no
    /// record is lost again each 11 s. A write error is in no set, because a full disk gives one
    /// each second for the rest of the take.
    private static let endedByInput: Set<LiveTrack.State> = [
        .deviceLost, .waitingForApp, .notStarted, .retryStopped,
    ]
    private var inTake = false
    /// The pre-roll of a take was announced: "Pre-roll" once at the press.
    private var preRoll = false
    /// The last take whose end was announced.
    private var take: Int?
    /// The result of the last take at the last turn. Its rows were announced.
    private var result: TakeResult?
    /// The reports of the takes over a range at the last turn. They come with the finalize, after the result.
    private var range: [RangeReport] = []

    /// Announces what `state` changes against the shown state of `model`. The caller then writes
    /// `state.shown` to the model.
    @MainActor mutating func announce(
        _ state: ChromeState, model: SessionWindow,
        post: @MainActor (String, NSAccessibilityPriorityLevel) -> Void
    ) {
        if model.canStop != inTake {
            inTake = model.canStop
            faults = [:]
            if inTake, let text = model.takeReplacesText { post(text, .medium) }
        }
        if state.preRolling != preRoll {
            preRoll = state.preRolling
            if state.preRolling { post(L10n.subtitlePreRoll.text, .medium) }
        }
        if let studio = model.studio, studio.lastTake != result || studio.rangeReports != range {
            announceResult(studio, post: post)
        }
        if let finished = state.finishedTake, finished != take {
            take = finished
            post(L10n.takeEnded.format(finished), .medium)
        }
        if let studio = model.studio {
            faults = faults.filter { studio.liveStates[$0.key] != nil }
        }
        guard model.shown != state.shown else { return }
        announceFaults(state.shown.faults, before: model.shown.faults, model: model, post: post)
        // A banner of a kind that did not show is announced once.
        for banner in state.shown.banners where !model.shown.banners.contains(where: { $0.key == banner.key }) {
            if let priority = banner.announcement { post(banner.spoken, priority) }
        }
        let tracks = state.shown.recordOver.reached.map(\.track)
        // Playback talks: its stop announces the warning.
        if !state.shown.isRunning, !tracks.isEmpty, tracks != recordOver {
            recordOver = tracks
            post(state.shown.recordOver.detail, .high)
        }
    }

    /// Announces the rows that the result of the last take did not have before. It does not wait for
    /// the finalize, which can take minutes or fail: the person would talk on after a full disk.
    /// The second copy, a late writer, and the report of a range add their rows later.
    @MainActor private mutating func announceResult(
        _ studio: Studio, post: @MainActor (String, NSAccessibilityPriorityLevel) -> Void
    ) {
        // The names of now on the two sides, so a renamed track announces nothing.
        let announced = result?.take == studio.lastTake?.take ? takeRows(result, range, in: studio.session) : []
        (result, range) = (studio.lastTake, studio.rangeReports)
        let new = takeRows(result, range, in: studio.session).filter { !announced.contains($0) }
        if !new.isEmpty { post(new.joined(separator: " "), .high) }
    }

    /// Announces each track that enters a fault that was not announced, or that ended since then:
    /// the faults of one turn in one announcement, because the next one can cut it off. The drain
    /// reports the levels first, so the peak and the input here are not older than the state.
    @MainActor private mutating func announceFaults(
        _ now: [TrackID: LiveTrack.State], before: [TrackID: LiveTrack.State], model: SessionWindow,
        post: @MainActor (String, NSAccessibilityPriorityLevel) -> Void
    ) {
        guard let studio = model.studio else { return }
        for track in before.keys where now[track] == nil && (studio.liveTracks[track]?.peak ?? 0) > 0 {
            faults[track]?.subtract(Self.endedBySound)
        }
        var new: [String] = []
        for track in studio.session.tracks {
            guard let state = now[track.id], state != before[track.id] else { continue }
            if routes[track.id] != track.route {
                faults[track.id] = nil
                routes[track.id] = track.route
            }
            // The signal check starts again at a come back, so its warning after a loss is a new one.
            if state == .deviceLost { faults[track.id]?.remove(.noSignal) }
            if studio.liveTracks[track.id]?.hasInput == true { faults[track.id]?.subtract(Self.endedByInput) }
            let source = if case .app(let bundleID) = track.route { model.appName(bundleID) } else { "" }
            guard faults[track.id, default: []].insert(state).inserted,
                let text = trackFaultText(state, track: track.name, source: source)
            else { continue }
            if !new.contains(text) { new.append(text) }
        }
        if !new.isEmpty { post(new.joined(separator: " "), .high) }
    }
}

/// Posts a VoiceOver announcement of the app.
@MainActor func postAnnouncement(_ text: String, priority: NSAccessibilityPriorityLevel) {
    NSAccessibility.post(
        element: NSApp as Any, notification: .announcementRequested,
        userInfo: [.announcement: text, .priority: priority.rawValue])
}
