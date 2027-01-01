import DirigibleCore

/// The pre-roll take of decision 0070: the take play of the Player between the checks and the
/// save of a take start, and its end.
extension Studio {
    /// The session that the Player plays: the session with each drag preview, and during a pre-roll
    /// take, its take mix, so an edit in the take keeps the armed tracks silent from T (**One Player
    /// session**).
    var playerSession: Session { playerSession(of: previewedSession()) }

    /// `session` as the Player plays it: the take mix of `session` during a pre-roll take.
    func playerSession(of session: Session) -> Session {
        guard let mix = play.takeMix else { return session }
        return takeMix(session, armed: mix.armed, from: mix.from, until: mix.until)
    }

    /// T while a pre-roll take plays before T: the take records, and the host clock is before H_T.
    /// The window shows the red line and the status "Pre-roll" while it is not nil.
    public var preRollFrame: Frames? {
        guard case .recording = transport, let recording = session.recording, recording.isPreRoll,
            environment.hostNanos() < recording.takeStartHostTimeNanos
        else { return nil }
        return recording.playheadFrame
    }

    /// The take start H_T of the take that records, on the continuous clock: for a pre-roll take,
    /// after its pre-roll. Nil with no take.
    public var takeStartInstant: ContinuousClock.Instant? {
        guard case .recording = transport, let start = session.recording?.takeStartHostTimeNanos else { return nil }
        let (host, now) = (environment.hostNanos(), ContinuousClock.now)
        return start > host ? now + .nanoseconds(start - host) : now - .nanoseconds(host - start)
    }

    /// The step of a pre-roll take start after its checks and before its save (**Start order**):
    /// the take mix, the take play from S = `seconds` (0 to 10) before `playhead`, then H_T. A take over a
    /// range has the full `seconds` before T, with silence before frame 0. With no output term, it stops
    /// the Player, keeps the playhead at T, and throws `.outputTermUnavailable`; a take play that stopped
    /// at its start throws `.preRollStopped` with that stop the same way.
    func startPreRoll(at playhead: Frames, until end: Frames?, seconds: Int, armed: [TrackID])
        async throws(StudioError) -> UInt64
    {
        let (rate, seconds) = (session.sampleRate, min(max(seconds, 0), 10))
        let start = preRollStart(playhead: playhead, seconds: seconds, rate: rate)
        let player = play.player ?? makePlayer()
        play.player = player
        // Awaited with a new revision, so no late plain session replaces the take mix.
        play.takeMix = (armed, playhead, end)
        play.revision += 1
        await player.update(playerSession, revision: play.revision)
        play.feed += 1
        let least = end == nil ? Player.lead : max(Player.lead, UInt64(seconds) * 1_000_000_000)
        let take = Player.TakeStart(span: playhead - start, lead: least)
        let span = environment.log.begin(.take, "pre-roll-begin", ["from": .number(Int64(start.count))])
        let shuttle = Shuttle(direction: .forward, rate: .one)
        await player.apply(.play(from: start, shuttle: shuttle, take: take), number: play.feed)
        let reading = await player.reading()
        guard case .success(let term) = reading.term, let realStart = reading.realStart else {
            let fields: [(key: String, value: DiagnosticValue)] =
                if case .failure(let fault) = reading.term { fault.journalFields } else { [] }
            environment.log.note(.take, "pre-roll-fault", level: .error, fields: fields)
            await endPreRoll(at: playhead)
            throw .outputTermUnavailable
        }
        if let stop = reading.stop {
            await endPreRoll(at: playhead)
            throw .preRollStopped(stop)
        }
        let anchor = takeStartHostNanos(realStart: realStart, term: term, from: start, to: playhead, rate: rate)
        let lead = anchor - min(anchor, environment.hostNanos())
        span.end(
            "pre-roll", fields: preRollFields(lead: lead, realStart: realStart, term: term, takeStart: anchor))
        return anchor
    }

    /// The anchor step of `prepareTake` for a pre-roll take: `startPreRoll`.
    func preRollStep(seconds: Int, at playhead: Frames, until end: Frames?, armed: [TrackID]) -> TakeAnchorStep {
        {
            do throws(StudioError) {
                return .success(
                    try await self.startPreRoll(at: playhead, until: end, seconds: seconds, armed: armed))
            } catch {
                return .failure(error)
            }
        }
    }

    /// After a refused pre-roll take start: a save fault after the pre-roll step stops its take play.
    func endFaultedPreRoll(at playhead: Frames) async {
        guard await play.player?.reading().realStart != nil else { return }
        await endPreRoll(at: playhead)
    }

    /// Stops the take play of a pre-roll take and puts the playhead at T (**Stop**). No poll reads
    /// the take play, so a stop that the user did not ask for gets its journal line here.
    func endPreRoll(at playhead: Frames) async {
        await environment.beforePlayerStop()
        _ = await endFeed(stop: true)
        play.takeMix = nil
        if let stop = await play.player?.reading().stop {
            environment.log.note(.take, "pre-roll-stop", ["stop": .text("\(stop)")])
        }
        play.playhead = playhead
    }
}

/// The fields of the journal line of a pre-roll take start (decision 0070, P24): the lead from
/// the return of the play command, the real start host time, the output term in its parts, and
/// H_T. The parts of a device term are in device frames, with the device rate and UID.
func preRollFields(lead: UInt64, realStart: UInt64, term: OutputTerm, takeStart: UInt64)
    -> [(key: String, value: DiagnosticValue)]
{
    let parts: [(key: String, value: DiagnosticValue)] =
        switch term {
        case .device(let device):
            [
                ("latency", .number(Int64(device.latency))), ("stream", .number(Int64(device.streamLatency))),
                ("safety", .number(Int64(device.safetyOffset))), ("buffer", .number(Int64(device.bufferFrames))),
                ("rate", .number(Int64(device.rate.rounded()))), ("output", .uid(device.uid)),
            ]
        case .manual(let frames): [("frames", .number(Int64(frames)))]
        }
    return [("lead", .milliseconds(Double(lead) / 1e6)), ("start", .number(Int64(realStart)))] + parts
        + [("ht", .number(Int64(takeStart)))]
}

extension StartedTake {
    /// The base of the late start limit of the writers (decision 0070, **Late start**): H_T of a
    /// pre-roll take; each writer adds 3 IO buffers of its device. Nil for a Command-R take.
    var lateStartBase: UInt64? {
        session.recording.flatMap { $0.isPreRoll ? $0.takeStartHostTimeNanos : nil }
    }
}
