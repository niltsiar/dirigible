import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline

extension TimelineScrollView {
    /// Moves the playhead line, or the record head line during a take (`taking`), and draws the
    /// live take. During play and during a take, the follow can turn the page. A play start, a
    /// take start, a shuttle change, or a move of the playhead while stopped with no take (a
    /// seek) ends a hold and shows the head when it is off the page. A head move in a take is not
    /// a seek. The end of a take (the hand-off or a finalize error) moves only the line and keeps
    /// the view. The first tick only takes the state. While the mouse button is down no page turns:
    /// the first tick after it shows the head. A seek of the pointer to a frame in view keeps the page.
    func tick(playhead: Double, playback: Playback, taking: Bool = false) {
        let previous = last
        last = (playhead, playback, taking)
        if taking, let rate = source?.session.sampleRate {
            // The lanes grow a minute at a time, before the follow, so each turn has room.
            let minute = 60 * rate
            holdEnd(Frames((Int(playhead + visibleFrames) / minute + 1) * minute))
        } else if previous?.taking == true {
            // The session can end before the right edge: keep it, so the clip view keeps the origin.
            holdEnd(Frames(Int(origin + visibleFrames)))
            turnWaits = false
        }
        lanes.movePlayhead(to: playhead, taking: taking)
        moveHead()
        overview?.movePlayhead(to: playhead)
        let started = previous.map { taking ? !$0.taking : playback != .stopped && playback != $0.playback } ?? false
        model?.indexTick(head: Frames(Int(playhead)), playback: playback, taking: taking, started: started)
        liveTick(head: taking ? Frames(Int(playhead)) : nil)
        guard let model, let previous, taking || !previous.taking else { return }
        let seeked = !taking && playback == .stopped && playhead != previous.playhead
        guard taking || playback != .stopped || seeked || turnWaits else { return }
        let landed = seeked ? pointerSeeks.lastIndex(of: Frames(Int(playhead))) : nil
        if seeked { pointerSeeks.removeFirst(landed.map { $0 + 1 } ?? pointerSeeks.count) }
        let pressed = landed != nil
        var state = model.timeline
        if started || seeked { state.followHeld = false }
        let direction: Shuttle.Direction
        if case .playing(let shuttle) = playback { direction = shuttle.direction } else { direction = .forward }
        let turn = state.follow(
            playhead: Frames(Int(playhead)), origin: origin, frames: visibleFrames, direction: direction)
        // Only a change: a write of the model makes SwiftUI update the views that read it.
        if state.followHeld != model.timeline.followHeld { model.timeline.followHeld = state.followHeld }
        if state.headLeftView != model.timeline.headLeftView { model.timeline.headLeftView = state.headLeftView }
        if gesture.isActive {
            if turn != nil, !pressed { turnWaits = true }
            return
        }
        turnWaits = false
        guard let turn, !pressed, liveScrollOrigin == nil else { return }
        // Stopped with no seek: the turn waited for the mouse-up, and a head in view needs none.
        let inView = playhead >= origin && playhead < origin + visibleFrames
        if !taking, playback == .stopped, !seeked, inView { return }
        scroll(toFrame: turn)
    }
}
