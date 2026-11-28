import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Track fader C7, C10, C11, and C12 (F94): the fader on line 2 of a two-line row, from its measured
/// width, with no fault state and no quiet text, also while a take records.
/// The faders under `view`, in subview order.
@MainActor func faderViews(_ view: NSView) -> [TrackFaderView] {
    (view as? TrackFaderView).map { [$0] } ?? view.subviews.flatMap(faderViews)
}

extension HeaderRowTests {
    /// The faders under `view`, top row first.
    func faders(_ view: NSView) -> [TrackFaderView] {
        faderViews(view).sorted { $0.convert($0.bounds, to: nil).minY > $1.convert($1.bounds, to: nil).minY }
    }

    /// C10: two-line rows show the fader from `faderTwoLineWidth`, where the route menu keeps
    /// `faderRouteWidth` and every view stays inside the row; one pt less hides it. One-line rows
    /// never show it.
    @Test func theFaderShowsOnlyWhereItFits() async throws {
        let (model, studio) = try await model(tracks: 3)
        let gate = TrackHeaders.faderTwoLineWidth
        #expect((180...340).contains(gate), "the default header width shows the fader: \(gate)")
        for (lane, width, expected) in [(100.0, gate, 3), (100, gate - 1, 0), (60, gate, 3), (50, 480, 0)] {
            let (window, host) = rows(model, studio, laneHeight: lane, width: width)
            let label = "\(lane) pt lanes at \(width) pt"
            #expect(faders(host).count == expected, "a fader in each row from the gate: \(label)")
            let out = outside(host, width: width)
            #expect(out.isEmpty, "inside the row: \(label): \(out)")
            if expected > 0 {
                let routes = controls(host, in: host).filter { $0.kind == "route" }.map(\.frame.width)
                #expect(
                    routes.count == 3 && routes.allSatisfy { $0 == TrackHeaders.faderRouteWidth },
                    "the gate is the narrowest width where the route menu keeps its width: \(label): \(routes)")
            }
            window.close()
        }
        await model.close()
    }

    /// C10: a fault state, and the quiet symbol of a row under 80 pt, take line 2: no fader. A tall
    /// row has the quiet text on line 3 (`aTallQuietRowKeepsTheFader`).
    @Test func aFaultStateOrAQuietTextHidesTheFader() async throws {
        let (model, studio) = try await model(tracks: 3)
        studio.liveTracks["t1"] = LiveTrack(state: .deviceLost, droppedFrames: 0, peak: 0)
        studio.listenRequest = ["t2"]
        studio.deviceReports["mic"] = .quiet
        let (window, host) = rows(model, studio, laneHeight: 60, width: 340)
        #expect(faders(host).map(\.slider.track) == ["t3"], "C10: only the row with no fault shows a fader")
        window.close()
        await model.close()
    }

    /// C12: a row with a live state (a monitor or a take) shows the fader after the meter from
    /// `faderLiveWidth`, the narrowest width where the route menu keeps `faderRouteWidth` and every
    /// view stays inside the row, for a full live state (short-term text and dropped frames). One pt
    /// less hides it. A one-line row, and a fault state, never show it.
    @Test func aLiveRowShowsTheFaderFromItsGate() async throws {
        let (model, studio) = try await model(tracks: 3)
        let gate = TrackHeaders.faderLiveWidth
        #expect((TrackHeaders.faderTwoLineWidth...340).contains(gate), "the default header width shows it: \(gate)")
        func t1Fader(_ state: LiveTrack.State, lane: Double, width: Double) -> (NSWindow, NSView, Bool) {
            studio.liveTracks["t1"] = LiveTrack(
                state: state, droppedFrames: 3, peak: 0.1, shortTerm: LUFS(value: -17.4))
            let (window, host) = rows(model, studio, laneHeight: lane, width: width)
            return (window, host, faders(host).contains { $0.slider.track == "t1" })
        }
        for (state, take) in [(LiveTrack.State.monitoring, false), (.recording, true)] {
            studio.transport = take ? .recording(take: 1) : .idle
            for (width, shown) in [(gate - 1, false), (gate, true), (480, true)] {
                let (window, host, found) = t1Fader(state, lane: 100, width: width)
                let label = "\(state) at \(width) pt"
                #expect(found == shown, "the fader of the live row: \(label)")
                let out = outside(host, width: width)
                #expect(out.isEmpty, "inside the row: \(label): \(out)")
                if shown, width == gate, !take {
                    let route = try #require(controls(host, in: host).first { $0.kind == "route" }).frame.width
                    #expect(
                        abs(route - TrackHeaders.faderRouteWidth) < 1, "the route keeps its room at the gate: \(route)")
                }
                window.close()
            }
        }
        studio.transport = .idle
        let (oneLine, _, oneLineFader) = t1Fader(.monitoring, lane: 50, width: 480)
        #expect(!oneLineFader, "a one-line row has no fader")
        oneLine.close()
        let (fault, _, faultFader) = t1Fader(.deviceLost, lane: 100, width: 480)
        #expect(!faultFader, "a fault state keeps the room of the row")
        fault.close()
        await model.close()
    }

    @Test func theFaderWorksDuringATake() async throws {
        let (model, studio) = try await model()
        studio.transport = .recording(take: 1)
        defer { studio.transport = .idle }
        let (window, host) = rows(model, studio, laneHeight: 100, width: 340)
        let found = faders(host)
        #expect(found.count == 2 && found.allSatisfy { $0.slider.isEnabled }, "C12: the faders are on")

        let slider = try #require(found.first).slider
        let revision = studio.sessionRevision
        slider.beginDrag()
        slider.doubleValue = FaderScale(start: 0).position(dB: -6)
        slider.sendAction(slider.action, to: slider.target)
        slider.endDrag()
        #expect(studio.session.track("t1")?.gain.dB == -6, "C12: the mouse-up commits the value during the take")
        #expect(studio.sessionRevision == revision + 1, "C12: one edit")
        window.close()
        await model.close()
    }

    /// Plan gate 1 item 1: a row body that runs during a drag (a monitor level report of another
    /// track) keeps the dragged value in the slider and in the readout, and the mouse-up commits it.
    @Test func aRowBodyDuringADragKeepsTheDraggedValue() async throws {
        let (model, studio) = try await model(tracks: 3)
        let (window, host) = rows(model, studio, laneHeight: 100, width: 340)
        let fader = try #require(faders(host).first)
        let position = FaderScale(start: 0).position(dB: -6)

        fader.slider.beginDrag()
        fader.slider.doubleValue = position
        fader.slider.sendAction(fader.slider.action, to: fader.slider.target)
        model.headerRuns.rows = 0
        studio.liveTracks["t3"] = LiveTrack(state: .monitoring, droppedFrames: 0, peak: 0.2)
        await until("the level report runs the row bodies") {
            drawNow(window)
            return model.headerRuns.rows > 0
        }

        // SwiftUI skips `updateNSView` when the inputs of the fader are equal, so the test also
        // calls the update with the session value, as SwiftUI does when an input changes.
        fader.update(model: model, track: "t1", name: "T1", dB: 0, enabled: true)
        #expect(fader.slider.doubleValue == position, "C7: the slider keeps the dragged value")
        #expect(fader.slider.shown == -6, "C7: the readout keeps the dragged value")
        fader.slider.endDrag()
        #expect(studio.session.track("t1")?.gain.dB == -6, "C7: the mouse-up commits the dragged value")
        window.close()
        await model.close()
    }

    /// C11: a drag step writes no state that a row reads, so no row body runs.
    @Test func aFaderDragRunsNoRowBody() async throws {
        let (model, studio) = try await model(tracks: 3)
        let (window, host) = rows(model, studio, laneHeight: 100, width: 340)
        let slider = try #require(faders(host).first).slider

        slider.beginDrag()
        model.headerRuns.rows = 0
        for dB in [-1.0, -2, -3, -4, -5] {
            slider.doubleValue = FaderScale(start: 0).position(dB: dB)
            slider.sendAction(slider.action, to: slider.target)
            // A turn of the main run loop, where SwiftUI runs the bodies of changed rows.
            try await Task.sleep(for: .milliseconds(20))
            drawNow(window)
        }
        #expect(model.headerRuns.rows == 0, "C11: no row body during the drag: \(model.headerRuns.rows)")
        slider.endDrag()
        #expect(studio.session.track("t1")?.gain.dB == -5)
        window.close()
        await model.close()
    }
}
