import DirigibleCore
import Foundation

extension Studio {
    /// The listened tracks whose device plays no monitor sound (decision 0044): the device is
    /// absent, the output failed, or the Listener stopped retrying. Computed from the request, so
    /// a track that leaves the request is never quiet.
    public var quietListens: Set<TrackID> { listens(reporting: .quiet) }

    /// The listened tracks whose device plays zeros because the output feeds its own input.
    public var loopbackListens: Set<TrackID> { listens(reporting: .loopback) }

    private func listens(reporting report: ListenReport) -> Set<TrackID> {
        Set(
            listenRequest.filter { id in
                guard case .device(let uid, _) = session.track(id)?.route else { return false }
                return deviceReports[uid] == report
            })
    }

    /// Plays the input of each device track of `tracks` in the default output (decision 0044),
    /// before, during, and after a take. An app route has no listen. No take step and no
    /// finalize changes it, and it runs in the listen order, so it never waits for them. The last
    /// call wins. A device that leaves the request plays zeros before the first await and is
    /// released before the return. Throws `.microphoneAccess` when the access is not granted;
    /// then it holds no device. During a settle it does nothing. The meter of a listened track
    /// follows at the next `monitor(armed:)` call.
    public func listen(to tracks: [TrackID]) async throws(StudioError) {
        guard !settling else { return }
        listenRequest = tracks
        var released = releaseListeners()
        if !listenPlan(in: session).isEmpty, let access = await microphoneAccess(of: environment),
            listenRequest == tracks
        {
            listenRequest = []
            released += releaseListeners()
            await listenTurns.run { await applyListen(releasing: released) }
            throw .microphoneAccess(access)
        }
        await listenTurns.run { await applyListen(releasing: released) }
    }

    /// Settle: no Listener after the return.
    func endListen() async {
        listenRequest = []
        let released = releaseListeners()
        await listenTurns.run { await applyListen(releasing: released) }
    }

    /// `session` with the gain, the match amount, the EQ, the de-ess, the noise gate, the compressor,
    /// and the pan of a fader, slider, EQ control, or dial drag: what the Player and the monitor play
    /// (decisions 0044, 0074, 0083, 0084, 0085, 0086, and 0088).
    func previewedSession() -> Session {
        var previewed = session
        // An edit during a drag sends the session again: the Player keeps the dragged gain.
        if let preview = play.preview { try? previewed.setGain(preview.gain, track: preview.track) }
        if let preview = play.matchPreview { try? previewed.setMatchAmount(preview.amount, tracks: [preview.track]) }
        if let preview = play.eqPreview { try? previewed.setEQ([preview.track: preview.eq]) }
        if let preview = play.deessPreview { try? previewed.setDeEss([preview.track: preview.deess]) }
        if let preview = play.noiseGatePreview { try? previewed.setNoiseGate([preview.track: preview.gate]) }
        if let preview = play.compressorPreview { try? previewed.setCompressor([preview.track: preview.compressor]) }
        if let preview = play.panPreview { try? previewed.setPan(preview.pan, track: preview.track) }
        return previewed
    }

    /// The device tracks of the request, by device UID, each at its track gain when `session`
    /// hears it (`Session.heardTracks(in:)`), else at 0. A gain over the fader top plays at the
    /// fader top (`Gain.levelLimit`), and each side plays that gain times its pan factor (decision
    /// 0085 D6). A track with a match that is not bypassed plays the band gains of its match at
    /// its amount. A track with an EQ that is not flat and not bypassed plays its EQ. A track with
    /// a compressor, a de-ess, or a noise gate that is not off and not bypassed plays it.
    private func listenPlan(in session: Session) -> [String: [ListenTrack]] {
        let heard = Set(session.heardTracks(in: Set(listenRequest)).map(\.id))
        var plan: [String: [ListenTrack]] = [:]
        for id in listenRequest {
            guard let track = session.track(id), case .device(let uid, let channels) = track.route else { continue }
            let gain = heard.contains(id) ? Float(pow(10, min(track.gain.dB, Gain.levelLimit) / 20)) : 0
            let match = track.match?.playedGains
            let eq = track.eq.plays ? track.eq : nil
            let compressor = track.compressor.playedAmount
            plan[uid, default: []].append(
                ListenTrack(
                    id: id, channels: channels, gain: gain, pan: track.panFactors, match: match, eq: eq,
                    compressor: compressor, deess: track.deess.played, noiseGate: track.noiseGate.played))
        }
        return plan
    }

    /// Gives each current Listener its mix at `previewed`, with no await. The one place where an
    /// edit, a drag step, and a new Listener read the heard rule and the gain.
    func refreshMonitor(_ previewed: Session) {
        for (uid, tracks) in listenPlan(in: previewed) { listeners[uid]?.listener.setMix(tracks) }
    }

    /// A8: mutes and removes the Listener of each device that the request no longer has, with no
    /// await. The caller turns them off in a listen turn.
    private func releaseListeners() -> [Listener] {
        let plan = listenPlan(in: session)
        var released: [Listener] = []
        for (uid, entry) in listeners where plan[uid] == nil {
            entry.listener.mute()
            listeners[uid] = nil
            deviceReports[uid] = nil
            released.append(entry.listener)
        }
        return released
    }

    /// Gives each listened device its mix, or a new Listener, then turns `released` off.
    private func applyListen(releasing released: [Listener]) async {
        let previewed = previewedSession()
        refreshMonitor(previewed)
        for (uid, tracks) in listenPlan(in: previewed) where listeners[uid] == nil {
            listenNumber += 1
            let listener = Listener(
                uid: uid, tracks: tracks, hal: environment.hal, output: environment.listenOutput,
                buffers: environment.ioBuffers, report: Self.listenReporter(to: self, number: listenNumber, uid: uid))
            listeners[uid] = (listener, listenNumber)
            listener.start()
        }
        for listener in released { await listener.off() }
    }

    /// The take rule of the IO buffer requests (decision 0044, probe P5): no size write while a
    /// take start runs or a take writer can run, also an unfinished writer of decision 0030. The
    /// `didSet` of each term calls one of these three with the old value of its term.
    func holdBuffers(transport old: Transport) {
        holdBuffers(was: Self.holdsBuffers(isStarting, old, unfinishedWriters))
    }

    func holdBuffers(unfinished old: [UnfinishedWriter]) {
        holdBuffers(was: Self.holdsBuffers(isStarting, transport, old))
    }

    /// Resumes the start waits when `isStarting` becomes false, and applies the take rule.
    func startingChanged(was old: Bool) {
        if !isStarting { resumeStartWaits() }
        holdBuffers(was: Self.holdsBuffers(old, transport, unfinishedWriters))
    }

    private func holdBuffers(was old: Bool) {
        switch (old, Self.holdsBuffers(isStarting, transport, unfinishedWriters)) {
        case (false, true): environment.ioBuffers.takeStarted()
        case (true, false): environment.ioBuffers.takeEnded()
        default: break
        }
    }

    private static func holdsBuffers(_ starting: Bool, _ transport: Transport, _ unfinished: [UnfinishedWriter])
        -> Bool
    {
        switch transport {
        case .recording, .finalizing: true
        default: starting || !unfinished.isEmpty
        }
    }

    /// The first step of a take start, after `isStarting` is true and before the pre-roll play and
    /// the writer start: a device that starts at the small size jumps its sample time once, up to
    /// `IOBufferRequests.settleLimit` after the write (decision 0044, probe P9).
    func settleBuffers() async { await environment.ioBuffers.settle() }

    nonisolated static func listenReporter(to studio: Studio, number: Int, uid: String)
        -> @Sendable (ListenReport) -> Void
    {
        { [weak studio] report in Task { @MainActor in studio?.applyListen(report, number: number, uid: uid) } }
    }

    /// A report of a Listener that is not the current one of `uid` changes nothing.
    func applyListen(_ report: ListenReport, number: Int, uid: String) {
        guard listeners[uid]?.number == number else { return }
        deviceReports[uid] = report == .playing ? nil : report
    }
}
