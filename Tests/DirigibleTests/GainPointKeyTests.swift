import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// C11: Edit > Add Gain Point and Transport > Previous and Next Gain Point work on the clips of the
/// selected tracks at the playhead. Tracks t1 and t2 have a clip c1 and c2 of 2 s of file f1.
@Suite(.serialized) @MainActor struct GainPointKeyTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    func model() async throws -> (SessionWindow, Studio) {
        try await timelineModel(try await timelinePackage(in: folder.url, tracks: 2, seconds: 2), app: app)
    }

    func points(_ studio: Studio, _ clip: ClipID = "c1") -> [Frames] {
        studio.session.clip(clip)?.clip.envelope.points.map(\.frame) ?? []
    }

    func beeps(_ model: SessionWindow) -> () -> Int {
        var count = 0
        model.beep = { count += 1 }
        return { count }
    }

    @Test func addsAPointOnEachSelectedTrackAtThePlayhead() async throws {
        let (model, studio) = try await model()
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setEnvelope([0: Gain(dB: 0)!, 80_000: Gain(dB: -16)!], clip: "c1")
        }
        await studio.perform(.seek(.frame(40_000)))
        model.timeline.selection = .range(Marks(tracks: ["t1", "t2"]))
        let revision = studio.sessionRevision

        model.run(.addGainPoint)

        #expect(points(studio) == [0, 40_000, 80_000], "c1 has the new point")
        #expect(studio.session.clip("c1")?.clip.envelope.gain(at: 40_000) == -8, "the point has the value there")
        #expect(points(studio, "c2") == [40_000], "c2 had none, and its point is 0 dB")
        #expect(studio.sessionRevision == revision + 1, "one edit")
        try studio.undo()
        #expect(points(studio) == [0, 80_000] && points(studio, "c2").isEmpty, "one undo entry")
        await model.close()
    }

    /// C11: with no text field focused, the key goes to the item.
    @Test func withNoFieldFocusedTheKeyReachesTheItem() async throws {
        let (model, studio, window, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 1, seconds: 2))
        await studio.perform(.seek(.frame(40_000)))
        model.timeline.selection = .range(Marks(tracks: ["t1"]))
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\u{2DA}",
                charactersIgnoringModifiers: "k",
                isARepeat: false, keyCode: 40))

        app.timeline(.addGainPoint, event: event, in: window)

        #expect(points(studio) == [40_000])
        await model.close()
    }

    @Test func previousAndNextMoveThePlayheadToAPoint() async throws {
        let (model, studio) = try await model()
        let beeps = beeps(model)
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setEnvelope([24_000: Gain(dB: -3)!, 72_000: Gain(dB: -6)!], clip: "c1")
        }
        await studio.perform(.seek(.frame(48_000)))
        model.timeline.selection = .range(Marks(tracks: ["t1"]))

        model.run(.nextGainPoint)
        await until("the playhead is at the next point") { studio.playhead == 72_000 }
        model.run(.nextGainPoint)
        #expect(beeps() == 1, "C11: no point after the playhead")
        model.run(.previousGainPoint)
        await until("the playhead is at the point before") { studio.playhead == 24_000 }
        model.run(.previousGainPoint)
        #expect(beeps() == 2, "C11: no point before the playhead")
        await model.close()
    }
}
