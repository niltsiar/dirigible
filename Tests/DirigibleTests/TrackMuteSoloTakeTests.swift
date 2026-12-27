import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Mute and solo C7 d and C8 d (decision 0039): during a take, M, S, and the Track items change
/// the mix, and the arm state and the take go on. A take start and a finalize refuse them.
extension EditTakeTests {
    @Test func muteAndSoloWorkDuringATake() async throws {
        let model = await app.open(try await package())
        let studio = try #require(await model.opened() ? model.studio : nil)
        studio.environment = hal.environment
        await model.record()
        try #require(studio.transport == .recording(take: 1))
        let armed = model.armed

        model.setFlag(.muted, true, track: "t1", all: false)
        model.timeline.selection = .range(Marks(tracks: ["t2"]))
        model.run(.soloTracks)

        let flags = studio.session.tracks.map { ($0.isMuted ? "M" : "-") + ($0.isSoloed ? "S" : "-") }
        #expect(flags == ["M-", "-S"], "M on t1 and S on t2 during the take: \(flags)")
        #expect(model.armed == armed && studio.transport == .recording(take: 1), "the arm state and the take stay")
        model.timeline.selection = .range(Marks(tracks: ["t1"]))
        model.run(.muteTracks)
        #expect(studio.session.track("t1")?.isMuted == false, "Track > Mute Track turns M off during the take")
        model.run(.raiseVolume)
        #expect(studio.session.track("t1")?.gain.dB == 1, "Raise acts during the take")
        await hal.feed(seconds: 0.2)
        await model.stop()
        await until("the take finalizes") { studio.transport == .idle }
        #expect(studio.session.track("t2")?.isSoloed == true, "the solo stays after the take")
        for track in studio.session.tracks {
            #expect(track.clips.contains { $0.file != "f1" && $0.length > .zero }, "\(track.id) has no take clip")
        }
        await model.close()
    }

    /// A take start and a finalize refuse M, S, and the volume items, with no alert.
    @Test func muteAndSoloStayOffInATakeStartAndAFinalize() async throws {
        let model = await app.open(try await package())
        let studio = try #require(await model.opened() ? model.studio : nil)
        for place in ["a take start", "a finalize"] {
            studio.isStarting = place == "a take start"
            studio.transport = place == "a finalize" ? .finalizing(take: 1) : .idle
            model.timeline.selection = .range(Marks(tracks: ["t1"]))
            model.setFlag(.muted, true, track: "t1", all: false)
            model.run(.soloTracks)
            model.run(.raiseVolume)
            let track = try #require(studio.session.track("t1"))
            #expect(!model.canMix && !model.isOn(.raiseVolume), "the mix is on in \(place)")
            #expect(!track.isMuted && !track.isSoloed && track.gain == .zero, "the mix changed in \(place)")
            #expect(model.alert == nil, "an alert in \(place)")
        }
        studio.isStarting = false
        studio.transport = .idle
        #expect(model.canMix, "control: the mix is on when idle")
        await model.close()
    }
}
