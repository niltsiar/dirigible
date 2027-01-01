import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleMCP

/// What the shared record body of Command-R and the consent sheet gave (decision 0048).
enum RecordStart: Equatable {
    case started(take: Int)
    /// A guard refused the start on an open window, with this cause.
    case busy(AgentBusy)
    /// The window is not open, or it changed during the microphone prompt.
    case closed
    /// The check of an agent take refused the start with this answer (decision 0050).
    case refused(RecordAnswer)
    case failed(StudioError)

    /// A guard or the Studio refused the start because the window or the Studio is busy.
    var isBusy: Bool {
        switch self {
        case .busy, .failed(.busy), .refused(.busy): true
        default: false
        }
    }
}

/// The Dock attention of a record request (decision 0048). Tests give their own.
struct ConsentAttention {
    var isActive: @MainActor () -> Bool = { NSApp.isActive }
    var request: @MainActor () -> Int = { NSApp.requestUserAttention(.criticalRequest) }
    var cancel: @MainActor (Int) -> Void = { NSApp.cancelUserAttentionRequest($0) }
    /// One bounce of the Dock icon at the start of an agent take in the background (decision 0050).
    var inform: @MainActor () -> Void = { _ = NSApp.requestUserAttention(.informationalRequest) }
}

/// The agent of a request that ended with no answer, or with no take after a click. The banner shows
/// until the next edit.
struct ConsentExpiredShown: Equatable {
    let agent: String?
    let revision: Int
}

extension SessionWindow {
    /// True while an alert, the media question, a save panel, or a sheet waits for the user. A draft counts
    /// before its sheet attaches, for example behind a progress sheet. A sheet with `PassingSheetMark` does
    /// not count: the state behind it says if it waits.
    private var dialogWaits: Bool {
        if alert != nil || draftShowing || (exportStep != nil && exportStep != .checking) { return true }
        guard let sheet = window?.attachedSheet else { return false }
        return PassingSheetMark.Kind(sheet) == nil
    }

    /// Why an agent edit cannot run now, or nil (decision 0049). `.dialog`: only the user can finish
    /// or close it. `.export`: an export checks its media, and its range is already fixed. An export
    /// that runs has its own copy of the session, so it refuses no edit.
    var dialogCause: AgentBusy? {
        if exportStep == .checking { return .export }
        return dialogWaits ? .dialog : nil
    }

    /// Why the sheet of an agent record or export cannot show now, or nil (decisions 0048 and
    /// 0049): `dialogCause`, or an export of the window.
    var sheetCause: AgentBusy? { studio?.exportProgress != nil ? .export : dialogCause }

    /// An agent asks to record (decision 0048). A refusal answers at once; a request that the
    /// window grant covers starts with no sheet (decision 0050); else the sheet shows, and the
    /// answer comes after Record and the start, Don't Record, the end of the answer time, or a
    /// close. The window does not come to the front: in the background, the Dock asks for
    /// attention.
    func askRecord(_ request: RecordRequest, agent: AgentName, connection: AgentConnection? = nil) async
        -> RecordAnswer
    {
        let start = request.playhead ?? studio?.playhead ?? .zero
        let answer = await answerRecord(request, from: start, agent: agent, connection: connection)
        // On `.archived` the server unarchives and asks again, so the request did not end.
        if answer != .refused(.archived) {
            logAgentEnd(request, from: start, agent: agent, connection: connection, answer)
        }
        return answer
    }

    private func answerRecord(
        _ request: RecordRequest, from start: Frames, agent: AgentName, connection: AgentConnection?
    ) async -> RecordAnswer {
        // The agent stopped waiting before the main actor got the call: no sheet, no Dock bounce.
        if Task.isCancelled { return .ended }
        // Also while the sheet of the last request goes away: SwiftUI could show the next request in it.
        if consent != nil || PassingSheetMark.Kind(window?.attachedSheet) == .consent { return .busy(.asking) }
        // A new connection of the bridge ends the grant (decision 0050): the old one is gone.
        if let grant = agentRecord.grant, grant.connection != connection { endGrant() }
        if let refusal = askRefusal { return refusal }
        guard case .open(let studio) = phase else { return .busy(.closing) }
        if agentRecord.tooMany(at: agentRecord.now()) { return .tooMany }
        let tracks: [Track]
        do throws(StudioError) { tracks = try consentTracks(request.armed, in: studio.session) } catch {
            return .refused(error)
        }
        if studio.isArchived { return .refused(.archived) }
        let rate = studio.session.sampleRate
        if let fault = EditRules.rangeFault(request.timed, from: start, sampleRate: rate) { return .badRange(fault) }
        let consent = ConsentRequest(
            agent: agent, tracks: tracks, start: start, timed: request.timed, sampleRate: rate,
            preRoll: playedPreRoll(request.preRoll, playhead: start, rate: rate),
            over: recordOverTracks(studio.session, request.armed, from: start, to: request.timed.range?.end),
            connection: connection)
        // The request holds the window busy for agents during the read of the disk room.
        self.consent = consent
        let left = await agentRecord.readRecordTime(studio, consent.tracks)
        if let refusal = consent.answer ?? askRefusal ?? (Task.isCancelled ? .ended : nil) {
            return endConsent(consent, refusal)
        }
        if let left, left < .seconds(consent.seconds) {
            return endConsent(consent, .noRoom(minutes: Int(left / .seconds(60))))
        }
        agentRecord.asks.append(agentRecord.now())
        if grantCovers(consent) { return await grantTake(consent) }
        consent.ask()
        consent.recordEnabled = agentRecord.clickDelay <= .zero
        if agentRecord.followsKey { observeKey(consent) }
        consentExpired = nil
        if !attention.isActive() { consent.attentionRequest = attention.request() }
        let wait = consentWait
        consent.expiry = Task { [weak self, weak consent] in
            await wait(RecordRequest.answerLimit)
            guard !Task.isCancelled, let self, let consent else { return }
            end(consent, .noAnswer)
        }
        // The agent stops waiting when its bridge closes or the server stops (decision 0048).
        return await withTaskCancellationHandler {
            await consent.wait()
        } onCancel: {
            Task { @MainActor [weak self, weak consent] in
                guard let self, let consent else { return }
                end(consent, .ended)
            }
        }
    }

    /// Record and Don't Record of the sheet. Each acts only while the request waits.
    func answerConsent(record: Bool) async {
        guard let consent, consent.phase == .waiting else { return }
        guard record else {
            endConsent(consent, .declined)
            return
        }
        // A second guard of the click delay, after the disabled button (C8).
        guard canPressRecord(consent) else { return }
        saveCorrection()
        consent.begin()
        // Also after the microphone prompt: a take that differs from the one on the sheet does not start. The
        // click is a Record of the user, so the window rules of an agent take do not run.
        let start = await startTake(
            armed: consent.tracks, playhead: consent.start, timed: consent.timed, preRoll: consent.preRoll
        ) {
            [weak self, weak consent] in
            guard let self, let consent, let session = self.studio?.session else { return .closed }
            return consent.matchesSheet(in: session) ? nil : .grantChanged
        }
        // A Close or a Quit during the prompt ended the request, and a new one can be there.
        guard consent.answer == nil else { return }
        showNoTake(start, of: consent)
        var grant: GrantNote?
        if case .started = start, consent.offersGrant, consent.grantChecked, let connection = consent.connection,
            let given = ConsentGrant(
                connection: connection, routes: consent.routes, end: agentRecord.now() + RecordRequest.grantLifetime,
                wallEnd: .now + RecordRequest.grantLifetime / .seconds(1))
        {
            agentRecord.grant = given
            grant = GrantNote(end: given.wallEnd, secondsLeft: given.secondsLeft, noSheet: false)
        }
        if case .started(let take) = start { agentTakeStarted(consent, take: take) }
        endConsent(consent, answer(start, consent, grant: grant))
    }

    /// The sign in the window that a click on Record gave no take. A start that threw has its alert, or its
    /// text in the export sheet (`recordRefusal`). The banner also shows behind an alert or a panel.
    private func showNoTake(_ start: RecordStart, of request: ConsentRequest) {
        let exporting = studio?.exportProgress != nil
        switch start {
        case .started: return
        case .failed(let error) where exporting || error != .busy: return
        case .busy(.task) where alert == nil && !exporting, .failed where alert == nil: alert = .error(.busy)
        case .busy, .closed, .refused, .failed: showExpired(request)
        }
    }

    /// Ends the window grant, and the offer of the request that starts now: its take gives no grant. Always
    /// Ask Again, a Close, a Quit, and the agent switch call it (decision 0050).
    func endGrant() {
        agentRecord.grant = nil
        consent?.grantChecked = false
        if !holdsTake { consent?.grant = nil }
    }

    /// Close and Quit, also when the user then cancels it: the window grant, a start that waits for the
    /// microphone prompt, and the request end. While the Studio has the take, the start and its request go
    /// on, also in the first Studio start, before the prompt: the user can cancel a Quit to keep the take.
    func closeConsent() {
        endGrant()
        if holdsTake { return }
        agentRecord.start = nil
        if let consent { endConsent(consent, app?.terminating == true ? .busy(.quit) : .closed) }
    }

    /// True while a request waits or starts: then Command-R is off. A request that the app checks
    /// does not hold it (decision 0050).
    var consentHoldsRecord: Bool { consent.map { $0.phase != .checking } ?? false }

    /// Command-R during the check of a request: the request ends, and the agent gets busy.
    func endCheckingConsent() {
        if let consent, consent.phase == .checking { endConsent(consent, .busy(.task)) }
    }

    /// The guards of 0048, before and after the disk read of a request.
    private var askRefusal: RecordAnswer? { agentRecord.start == nil ? windowRefusal : .busy(.task) }

    /// Why the window takes no agent take now, or nil: at the ask, and at the start of a grant take.
    var windowRefusal: RecordAnswer? {
        guard case .open(let studio) = phase else { return .busy(.closing) }
        if window?.isMiniaturized == true { return .minimized }
        if let cause = sheetCause { return .busy(cause) }
        if timelineView?.gesture.isActive == true { return .busy(.drag) }
        guard studio.isIdle, studio.pendingTake == nil, importJob == nil else { return .busy(.task) }
        return nil
    }

    /// True when a press of Record counts: the sheet window was key for the click delay with no
    /// break (C8).
    func canPressRecord(_ consent: ConsentRequest) -> Bool {
        let delay = agentRecord.clickDelay
        guard delay > .zero else { return true }
        guard let since = consent.keySince else { return false }
        return agentRecord.now() - since >= delay
    }

    /// Follows the key state of the sheet window. SwiftUI shows the sheet after `consent` is
    /// set, so the observers take each window and compare it with the sheet at the delivery.
    private func observeKey(_ consent: ConsentRequest) {
        let names = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification]
        consent.keyObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self, weak consent] note in
                let object = (note.object as AnyObject?).map(ObjectIdentifier.init)
                let became = note.name == NSWindow.didBecomeKeyNotification
                MainActor.assumeIsolated {
                    guard let self, let consent, let object,
                        object == self.window?.attachedSheet.map(ObjectIdentifier.init)
                    else { return }
                    self.sheetKey(consent, became: became)
                }
            }
        }
    }

    /// The sheet shows: when it is key already, the key time starts now.
    func consentSheetShown() {
        guard agentRecord.followsKey, let consent, consent.keySince == nil, window?.attachedSheet?.isKeyWindow == true
        else { return }
        sheetKey(consent, became: true)
    }

    /// The sheet window became key or resigned: Record is disabled, and enabled again after the
    /// click delay of key time.
    func sheetKey(_ consent: ConsentRequest, became: Bool) {
        guard consent.phase == .waiting else { return }
        consent.keyWait?.cancel()
        consent.keySince = became ? agentRecord.now() : nil
        consent.recordEnabled = canPressRecord(consent)
        guard became, !consent.recordEnabled, let since = consent.keySince else { return }
        let (wait, end) = (agentRecord.delayWait, since + agentRecord.clickDelay)
        consent.keyWait = Task { [weak self, weak consent] in
            await wait(end)
            guard !Task.isCancelled, let self, let consent, consent.keySince == since else { return }
            consent.recordEnabled = canPressRecord(consent)
        }
    }

    func answer(_ start: RecordStart, _ consent: ConsentRequest, grant: GrantNote?) -> RecordAnswer {
        switch start {
        case .started(let take):
            .started(
                take: take, tracks: consent.names, seconds: consent.seconds, preRoll: consent.preRoll, grant: grant)
        case .busy(let busy): .busy(busy)
        case .closed: .closed
        case .refused(let answer): answer
        case .failed(let error): .refused(error)
        }
    }

    /// The info banner that the request of an agent ended with no take.
    private func showExpired(_ request: ConsentRequest) {
        consentExpired = ConsentExpiredShown(agent: request.agent.name, revision: studio?.sessionRevision ?? 0)
    }

    /// Ends a waiting request with no answer of the user, and shows the info banner.
    private func end(_ request: ConsentRequest, _ answer: RecordAnswer) {
        guard consent === request, request.phase == .waiting else { return }
        showExpired(request)
        endConsent(request, answer)
    }

    /// Ends `request` with `answer`, and gives its first answer: a Close, a Quit, or Command-R can end it
    /// during a wait of its call. It alone ends a request.
    @discardableResult func endConsent(_ request: ConsentRequest, _ answer: RecordAnswer) -> RecordAnswer {
        if let first = request.answer { return first }
        consent = nil
        if let id = request.attentionRequest { attention.cancel(id) }
        request.finish(answer)
        return answer
    }
}
