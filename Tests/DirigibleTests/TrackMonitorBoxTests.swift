import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Record monitor run 1b: the Monitor box of a header row, the second box after the arm box. Its
/// state is the state of Track > Monitor Track for its track (decision 0044). Real windows, real
/// packages, and the counting HAL.
@Suite(.serialized) @MainActor struct TrackMonitorBoxTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let hal = CountingHAL()

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    /// `t1` on channel 1 of `duo`, `t2` on channel 2, `t3` on an app, `t4` with no route, and
    /// `t5` on a device that is not connected.
    func open() async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        let package = folder.url.appending(path: "box.dirigible")
        try await Task.detached {
            var session = Session(sampleRate: 48_000)
            try session.addTrack("t1", name: "Host", layout: .mono)
            try session.addTrack("t2", name: "Guest", layout: .mono)
            try session.addTrack("t3", name: "Call", layout: .mono)
            try session.addTrack("t4", name: "Spare", layout: .mono)
            try session.addTrack("t5", name: "Lost", layout: .mono)
            try session.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t1")
            try session.setRoute(Route.device(uid: "duo", channels: .mono(2)), track: "t2")
            try session.setRoute(.app(bundleID: "us.zoom.xos"), track: "t3")
            try session.setRoute(Route.device(uid: "gone", channels: .mono(1)), track: "t5")
            try session.write(to: package)
        }.value
        let (model, studio, window, view) = try await openLanes(app, package)
        studio.environment = hal.environment
        return (model, studio, window, view)
    }

    /// Sets the transport and waits until the rows read it: they take it at a later run-loop turn.
    func setTransport(_ transport: Studio.Transport, _ model: SessionWindow, _ studio: Studio, _ window: NSWindow)
        async
    {
        let runs = model.headerRuns.rows
        studio.transport = transport
        await until("the rows take the transport") {
            drawNow(window)
            return model.headerRuns.rows > runs
        }
    }

    // MARK: B4

    /// During a take the Monitor box takes a click, on and off; R stays disabled.
    @Test func theBoxWorksDuringATake() async throws {
        let (model, studio, window, view) = try await open()
        await setTransport(.recording(take: 1), model, studio, window)
        try #require(!model.canEdit, "the take disables R, M, and S")
        let armed = model.armed
        try clickPoint(try headerBoxPoint(1, row: 0, in: view), in: window)
        #expect(model.listened == ["t1"], "a click during a take monitors t1: \(model.listened)")
        try clickPoint(try headerBoxPoint(0, row: 1, in: view), in: window)
        #expect(model.armed == armed, "R takes no click during a take: \(model.armed)")
        try clickPoint(try headerBoxPoint(1, row: 0, in: view), in: window)
        #expect(model.listened.isEmpty, "a second click turns it off: \(model.listened)")
        await setTransport(.idle, model, studio, window)
        await model.close()
    }

    // MARK: B24

    /// A route edit that leaves a listened track with no device route ends its monitor: Route >
    /// None, an app route, and an Undo of a route set. The filter runs in the onChange Task, so
    /// each assert after an edit waits.
    @Test func aClearedRouteEndsTheMonitor() async throws {
        let (model, studio, _, _) = try await open()
        model.setListen(true, track: "t1")
        model.setListen(true, track: "t2")
        await until("both monitor") { studio.listeners["duo"] != nil }
        model.setRoute(nil, device: nil, track: "t1")
        model.setAppRoute("us.zoom.xos", track: "t2")
        await until("no track stays listened") { model.listened.isEmpty }

        model.setRoute(.mono(1), device: AppRouteMenuTests.duo, track: "t4")
        await until("t4 has a device route") {
            if case .device = studio.session.track("t4")?.route { true } else { false }
        }
        model.setListen(true, track: "t4")
        await until("t4 monitors") { model.listened == ["t4"] && studio.listeners["duo"] != nil }
        model.undo()
        await until("the Undo ends the monitor of t4") { model.listened.isEmpty }
        await model.close()
    }
}
