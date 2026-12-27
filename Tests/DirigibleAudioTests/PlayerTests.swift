import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The Player of decision 0016 (timeline-playback criteria 5 to 10), on the real graph in offline
/// manual rendering. Tolerance: ± 1e-6 per sample (no gain).
struct PlayerTests {
    let package: MixPackage
    let forward = Shuttle(direction: .forward, rate: .one)
    let reverse = Shuttle(direction: .reverse, rate: .one)

    /// A mono track with one clip of 96000 distinct frames at timeline 0.
    init() throws {
        package = try MixPackage()
        try package.addFile("f1", channels: [ramp(frames: 100_000)])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 96_000)
    }

    func player() -> Player {
        let url = package.url
        return Player(package: { url }, output: .offline, session: package.session)
    }

    func expectEqual(_ out: [[Float]], _ mix: [[Float]], _ comment: Comment) {
        #expect(out.count == 2 && mix.count == 2, comment)
        for (a, b) in zip(out, mix) { #expect(maxError(a, b) <= 1e-6, comment) }
    }

    /// A refill that comes late (a slow disk): the node runs dry for one chunk, and its time goes
    /// on. The playhead stays on the frame that the user hears, and the next chunk plays the
    /// frames after the last heard frame. Found by the code gate.
    @Test func anUnderrunKeepsThePlayheadOnTheHeardFrame() async throws {
        let player = player()
        await player.apply(.play(from: 2400, shuttle: forward), number: 1)

        let starved = await player.renderOffline(frames: 4 * 4800, starve: true)
        expectEqual(slice(starved, 0..<14_400), try package.mix(2400..<16_800), "the 3 chunks ahead")
        #expect(starved.allSatisfy { $0[14_400...].allSatisfy { $0 == 0 } }, "the node ran dry")
        let out = await player.renderOffline(frames: 4800)

        expectEqual(out, try package.mix(16_800..<21_600), "the chunk after the last heard frame")
        #expect(await player.reading().frame == 21_600)
    }

    /// A file that does not open because the process has no free descriptor stops the play with
    /// its own cause at the refill, and the file gets no media fault. The open of f2 gives
    /// EMFILE. Control: an open that works plays with no stop. Found by the code gate (sibling
    /// of item 2).
    @Test(arguments: [true, false])
    func noFreeDescriptorStopsThePlay(fails: Bool) async throws {
        try package.addFile("f2", channels: [ramp(frames: 24_000, channel: 1)])
        try package.addTrack("t2", clip: "c2", file: "f2", start: 0, offset: 0, length: 24_000)
        let url = package.url
        let player = Player(
            package: { url }, output: .offline, session: package.session,
            open: { file, clips, rate throws(POSIXError) in
                if fails && file.id == "f2" { throw POSIXError(.EMFILE) }
                return try openMedia(file, in: clips, rate: rate)
            })
        await player.apply(.play(from: 0, shuttle: forward), number: 1)

        let reading = await player.reading()
        #expect(reading.stop == (fails ? .noFreeDescriptor(Int(EMFILE)) : nil))
        #expect(reading.faults == [:], "not a fault of the file")
    }

    /// Fades C12: a forward play from 900 has the fades of the mix.
    @Test func forwardPlayHasTheFades() async throws {
        let package = try fadedPackage()
        let url = package.url
        let player = Player(package: { url }, output: .offline, session: package.session)
        await player.apply(.play(from: 900, shuttle: forward), number: 1)
        let mix = try fadedMix(900..<6900)
        expectEqual(await player.renderOffline(frames: 6000), [mix, mix], "L from 900, faded")
    }
}
