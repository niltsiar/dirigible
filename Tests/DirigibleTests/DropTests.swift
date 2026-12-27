import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// A Finder drop of audio files on the lanes of a real session window (run 13c, C1 to C8 and C15).
/// A fake `NSDraggingInfo` gives the drag; the Finder drag itself is manual check M1.
@Suite(.serialized) @MainActor struct DropTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    /// A WAV of 1 s of silence at 48 kHz in the test folder.
    func wav(_ name: String, channels: Int = 1) throws -> URL {
        let url = folder.url.appending(path: name)
        try writePCM16WAV(url, channels: channels, frames: 48_000)
        return url
    }

    /// A key window with the lanes of tracks t1 to t<tracks> (T1 to T<tracks>, a clip from 0 each)
    /// at 480 frames per point and `laneHeight` pt lanes, at origin 0. A `package` replaces the
    /// tracks.
    func open(tracks: Int = 2, seconds: Int = 2, laneHeight: Double = 60, package: URL? = nil) async throws
        -> (SessionWindow, Studio, TimelineScrollView)
    {
        let package =
            if let package { package } else {
                try await timelinePackage(in: folder.url, tracks: tracks, seconds: seconds)
            }
        let (model, studio, _, view) = try await openLanes(app, package)
        await until("the first view is fitted") { view.fitted }
        model.timeline.scale = TimelineScale(framesPerPoint: 480)
        model.timeline.laneHeight = .fixed(laneHeight)
        await until("the lanes take the zoom and the height") {
            view.framesPerPoint == 480 && view.lanes.inputs?.laneHeight == laneHeight
        }
        view.scroll(toFrame: 0)
        return (model, studio, view)
    }

    /// C4 a and C15 a: one file on lane 1 goes on t2 at the frame under the pointer, is selected,
    /// and one Undo removes it. The drop commits the name typed in a header first.
    @Test func aDropOnALaneImportsOnThatTrackAtThePointer() async throws {
        let (model, studio, view) = try await open()
        model.drafts["t1"] = "Typed"

        #expect(await drop(fileDrag([try wav("Voice.wav")], at: NSPoint(x: 100, y: 90), in: view), on: view, model))

        let placed = studio.session.clip("Voice")
        #expect(placed?.track == "t2" && placed?.clip.start == 48_000, "the clip is on t2 at 48,000")
        #expect(studio.session.tracks.count == 2, "no new track")
        #expect(model.timeline.selection == ClipSet(["Voice"]).map { .clips($0) }, "the new clip is selected")
        #expect(model.alert == nil)
        #expect(studio.session.track("t1")?.name == "Typed", "C15 a: the typed name is saved")
        #expect(studio.session.track("t2")?.name == "T2", "a track with no draft keeps its name")
        model.undo()
        #expect(studio.session.clip("Voice") == nil, "one Undo removes the clip")
        await model.close()
    }

    /// C6 a: two files on lane 0 make one new track each at the drop frame.
    @Test func aDropOfTwoFilesMakesOneTrackPerFile() async throws {
        let (model, studio, view) = try await open()
        let t1 = studio.session.track("t1")

        let drag = fileDrag([try wav("A.wav"), try wav("B.wav")], at: NSPoint(x: 100, y: 30), in: view)
        #expect(await drop(drag, on: view, model))

        #expect(studio.session.tracks.map(\.name) == ["T1", "T2", "A", "B"], "one new track per file")
        let clips = ["A", "B"].map { studio.session.clip(ClipID($0)) }
        #expect(clips.allSatisfy { $0?.clip.start == 48_000 }, "each clip is at the drop frame")
        #expect(studio.session.track("t1") == t1, "t1 does not change")
        #expect(model.timeline.selection == ClipSet(["A", "B"]).map { .clips($0) }, "both clips are selected")
        #expect(model.alert == nil)
        await model.close()
    }

    /// C6 b: a file with 3 channels is skipped, the chain goes on, and one alert names the file.
    @Test func aBadMiddleFileIsSkippedAndNamed() async throws {
        let (model, studio, view) = try await open()
        let files = [try wav("A.wav"), try wav("Mid.wav", channels: 3), try wav("C.wav")]

        #expect(await drop(fileDrag(files, at: NSPoint(x: 100, y: 30), in: view), on: view, model))

        #expect(studio.session.tracks.map(\.name) == ["T1", "T2", "A", "C"], "files 1 and 3 import")
        #expect(
            model.alert == .importChain([.audioImport(.tooManyChannels(file: "Mid.wav", channels: 3))], notImported: [])
        )
        await model.close()
    }

    /// C6: a full disk stops the chain; the alert gives the error and each file not imported.
    @Test func aFullDiskStopsTheChainAndNamesTheRest() async throws {
        let (model, studio, view) = try await open()
        studio.environment.freeBytes = { _ in 0 }

        let drag = fileDrag([try wav("A.wav"), try wav("B.wav")], at: NSPoint(x: 100, y: 30), in: view)
        #expect(await drop(drag, on: view, model))

        #expect(studio.session.tracks.count == 2, "nothing imports")
        guard case .importChain(let errors, let rest) = model.alert,
            case .audioImport(.space(let file, _, _)) = errors.first
        else {
            Issue.record("no stop alert: \(String(describing: model.alert))")
            return await model.close()
        }
        #expect(errors.count == 1 && file == "A.wav" && rest == ["B.wav"], "the error of A and the name of B")
        await model.close()
    }
}
