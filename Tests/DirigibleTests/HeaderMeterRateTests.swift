import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Run 2026-10-16-observation-hang C1 to C4: a meter report runs no track row body and makes no
/// registration on a stable key path, and a state report still runs the row. On macOS 14 a
/// registration that a body run makes again can stay until the next change of its key path, and
/// that change then cancels all of them on the main thread.
@Suite(.serialized) @MainActor struct HeaderMeterRateTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    /// A session window with 2 armed tracks in the monitor state, drawn with both meters.
    func open() async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        let (model, studio, window, view) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 2, seconds: 20))
        model.armed = ["t1", "t2"]
        for id in ["t1", "t2"] as [TrackID] {
            studio.liveTracks[id] = LiveTrack(state: .monitoring, droppedFrames: 0, peak: 0)
        }
        await until("the rows show both meters") {
            update(window)
            return meters(view).count == 2
        }
        return (model, studio, window, view)
    }

    /// One window update, as the main run loop gives it after a report.
    func update(_ window: NSWindow) {
        RunLoop.main.run(until: Date())
        window.contentView?.layoutSubtreeIfNeeded()
        drawNow(window)
    }

    /// The level of each meter of the headers on its 0 to 1 scale, top row first.
    func meters(_ view: TimelineScrollView) -> [Double] {
        func indicators(_ view: NSView) -> [NSProgressIndicator] {
            (view as? NSProgressIndicator).map { [$0] } ?? view.subviews.flatMap(indicators)
        }
        return indicators(view.headers.host)
            .sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
            .map { ($0.doubleValue - $0.minValue) / ($0.maxValue - $0.minValue) }
    }

    @Test func meterReportsRunNoRowBody() async throws {
        let (model, studio, window, view) = try await open()
        let rows = model.headerRuns.rows
        let observed = try #require(registrations(of: studio)).ids[\Studio.liveTracks]?.count ?? 0
        var made: [String: Int] = [:]
        for tick in 1...100 {
            let studioBefore = try #require(registrations(of: studio))
            let windowBefore = try #require(registrations(of: model))
            // -20 dBFS and -40 dBFS at the last report: 2/3 and 1/3 of the meter scale.
            let peaks: (Float, Float) = tick == 100 ? (0.1, 0.01) : (Float(tick % 50 + 1) / 100, 0.5)
            studio.liveTracks["t1"]?.peak = peaks.0
            studio.liveTracks["t2"]?.peak = peaks.1
            update(window)
            let studioAfter = try #require(registrations(of: studio))
            let windowAfter = try #require(registrations(of: model))
            for (path, count) in studioAfter.made(since: studioBefore.next) where path != \Studio.liveTracks {
                made["\(path)", default: 0] += count
            }
            for (path, count) in windowAfter.made(since: windowBefore.next) { made["\(path)", default: 0] += count }
        }
        let levels = meters(view)
        let follows = levels.count == 2 && abs(levels[0] - 2.0 / 3) < 0.001 && abs(levels[1] - 1.0 / 3) < 0.001
        #expect(follows, "C3: the meters show the last peaks: \(levels)")
        #expect(
            model.headerRuns.rows - rows == 0, "C1: row bodies at 100 meter reports: \(model.headerRuns.rows - rows)")
        let stable = made.isEmpty
        #expect(stable, "C2: new registrations at 100 meter reports: \(made.sorted { $0.key < $1.key })")
        let live = try #require(registrations(of: studio)).ids[\Studio.liveTracks]?.count ?? 0
        #expect(
            live <= levels.count,
            "only the meter views observe liveTracks: \(observed) live before, \(live) after, \(levels.count) meters")
        studio.liveTracks["t1"]?.state = .deviceLost
        await until("a state report runs the row") {
            update(window)
            return model.headerRuns.rows > rows
        }
        window.close()
        await model.close()
    }
}
