import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// Edit-commands criterion 20: the edit commands during a take and during play, on a real Studio
/// with the counting HAL.
@Suite(.serialized) @MainActor struct EditTakeTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let hal = CountingHAL()

    init() throws { folder = try TemporaryFolder() }

    /// Tracks t1 and t2 on channels 1 and 2 of `duo`, each with a clip of the missing file f1 at
    /// 0..<2 880 000. The write runs off the main actor.
    func package() async throws -> URL {
        let url = folder.url.appending(path: "take.dirigible")
        try await Task.detached {
            var session = Session(sampleRate: 48_000)
            try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: 2_880_000))
            for (n, channel) in [(1, 1), (2, 2)] {
                let track = TrackID("t\(n)")
                try session.addTrack(track, name: "T\(n)", layout: .mono)
                try session.setRoute(Route.device(uid: "duo", channels: .mono(channel)), track: track)
                try session.place(
                    Clip(id: ClipID("c\(n)"), file: "f1", start: 0, offset: 0, length: 2_880_000), on: track)
            }
            try session.write(to: url)
        }.value
        return url
    }

    /// A marker name typed in the Marker pane saves at the take start, as a typed track name
    /// (`commitDrafts`). Control: a record that does not commit the drafts fails.
    @Test func aTypedMarkerNameSavesAtTheTakeStart() async throws {
        let (model, studio) = try await openWithHAL()
        model.run(.addMarker)
        let marker = try #require(model.timeline.marker)
        model.run(.markerInfo)
        model.typeMarker("Intro", in: .name, of: marker)

        await model.record()
        #expect(studio.transport == .recording(take: 1))
        #expect(studio.session.markers[marker]?.name == "Intro" && model.markerDraft == nil)
        await hal.feed(seconds: 0.5)
        await model.stop()
        await until("the take finalizes") { studio.transport == .idle }
        await model.close()
    }

    /// A mouse event at the document point `point` of the lanes of `view`, 40 pt right of and
    /// 10 pt under the top left of the box of c1 plus `dx` (the move zone).
    func onC1(_ type: NSEvent.EventType, dx: Double, in view: TimelineScrollView) throws -> NSEvent {
        let box = try #require(view.lanes.clipFrame("c1"))
        return try mouse(type, NSPoint(x: box.minX + 40 + dx, y: box.minY + 10), in: view)
    }

    /// Mouse-edits criterion 9: a take that starts during a move drag drops the commit, with no
    /// alert. The take goes on: after the stop, each track has a take clip. The take starts at
    /// 3,000,000, after c1, so it does not overwrite c1.
    @Test func aTakeDuringADragDropsTheCommit() async throws {
        let (model, studio, _, view) = try await openLanes(app, try await package())
        studio.environment = hal.environment
        await studio.perform(.seek(.frame(3_000_000)))
        view.lanes.mouseDown(with: try onC1(.leftMouseDown, dx: 0, in: view))
        view.lanes.mouseDragged(with: try onC1(.leftMouseDragged, dx: 20, in: view))
        #expect(view.lanes.inputs?.session.clip("c1")?.clip.start != 0, "the drag shows a preview")

        await model.record()
        #expect(studio.transport == .recording(take: 1))
        await hal.feed(seconds: 0.5)
        view.lanes.mouseDragged(with: try onC1(.leftMouseDragged, dx: 40, in: view))
        view.lanes.mouseUp(with: try onC1(.leftMouseUp, dx: 40, in: view))

        #expect(studio.session.clip("c1")?.clip.start == 0 && model.alert == nil)
        await hal.feed(seconds: 0.5)
        await model.stop()
        await until("the take finalizes") { studio.transport == .idle }
        #expect(studio.session.clip("c1")?.clip.start == 0)
        for track in studio.session.tracks {
            #expect(track.clips.contains { $0.file != "f1" && $0.length > .zero }, "\(track.id) has no take clip")
        }
        await model.close()
    }

    func openWithHAL() async throws -> (SessionWindow, Studio) {
        let model = await app.open(try await package())
        let studio = try #require(await model.opened() ? model.studio : nil)
        studio.environment = hal.environment
        return (model, studio)
    }

    func stopAndClose(_ model: SessionWindow, _ studio: Studio) async {
        await hal.feed(seconds: 0.2)
        await model.stop()
        await until("the take finalizes") { studio.transport == .idle }
        await model.close()
    }
}
