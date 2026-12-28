import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// `count` frames of the loop of `sound` from its frame `place`.
func loopFrames(_ sound: [[Float]], from place: Int, count: Int) -> [[Float]] {
    sound.map { channel in (0..<count).map { channel[(place + $0) % channel.count] } }
}

/// The frames of `new`, the first 240 of which come from `old`: frame i has (i + 1)/240 of the way.
private func crossfaded(_ old: [[Float]], to new: [[Float]]) -> [[Float]] {
    zip(old, new).map { (old: [Float], new: [Float]) -> [Float] in
        new.indices.map { (i: Int) -> Float in
            i < 240 ? old[i] + (new[i] - old[i]) * Float(i + 1) / 240 : new[i]
        }
    }
}

/// A change of the sound or of the window while the preview loops (criteria C1, C2, and C5 of the
/// sound-preview run): the place in the loop, the crossfade, and the sound before the change.
extension EffectPreviewTests {
    /// A stereo file of 4 s of noise, another one on each side, and the clip "c1" on it from 1 s.
    private func stereo(length: Int = 144_000) throws -> RenderFixture {
        let fixture = try RenderFixture()
        let sides = [UInt64(7), 8].map { seededNoise(frames: 192_000, level: 0.05, seed: $0) }
        try fixture.add("f1", sides, track: "t1", clips: [("c1", 48_000, length)])
        return fixture
    }

    /// The window of a rumble at `hertz` on c1 of `session`, and its sounds.
    private func rumble(
        _ hertz: Int, of session: Session, in fixture: RenderFixture
    ) throws -> (window: PreviewWindow, audio: PreviewAudio) {
        let request = self.request([.rumble(Rumble(hertz: hertz)!)])
        let window = try previewWindow(of: "c1", among: ["c1"], request: request, playhead: .zero, in: session)
        return (window, try renderPreview(window, of: session, in: fixture.package.url, readFault: nil) { false })
    }

    /// C2, C5: Removed Sound comes in for Result at the place of the loop, also over the loop end. Fail:
    /// the new sound starts at its frame 0. Control: the frames of that restart differ.
    @Test func aSwitchKeepsThePlaceInTheLoop() async throws {
        let fixture = try stereo()
        let session = fixture.package.session
        let (window, audio) = try rumble(80, of: session, in: fixture)
        let preview = engine(fixture)
        preview.supersede(1)
        #expect(try await preview.play(window, of: session, number: 1))
        _ = await preview.renderOffline(frames: 100_000)

        preview.listen.withLock { $0 = .removedSound }
        await preview.hear()
        let out = await preview.renderOffline(frames: 100_000)

        let old = loopFrames(audio.result, from: 100_000, count: 100_000)
        let new = loopFrames(audio.removed, from: 100_000, count: 100_000)
        expectMix(out, crossfaded(old, to: new), "the new sound is not at the place of the loop")
        let restart = loopFrames(audio.removed, from: 0, count: 100_000)
        #expect(maxError(new[0], restart[0]) > 1e-3, "a restart gives the same frames")
        #expect(await preview.windows == 1)
    }

    /// C2: a new window of the same frames of the clip comes in at the place of the old loop, and one of
    /// the clip cut to 2 s at its frame 0. A third window comes 100 frames into that crossfade, so the
    /// actor frees the first sound there, and it starts after the crossfade.
    @Test(arguments: [144_000, 96_000]) func aNewWindowCrossfadesFromTheOldLoop(length: Int) async throws {
        let (fixture, cut) = (try stereo(), try stereo(length: length))
        let first = try rumble(80, of: fixture.package.session, in: fixture)
        let session = cut.package.session
        let second = try rumble(200, of: session, in: fixture)
        let third = try rumble(300, of: session, in: fixture)
        let preview = engine(fixture)
        preview.supersede(1)
        #expect(try await preview.play(first.window, of: fixture.package.session, number: 1))
        _ = await preview.renderOffline(frames: 100_000)

        preview.supersede(2)
        #expect(try await preview.play(second.window, of: session, number: 2))
        var out = await preview.renderOffline(frames: 100)
        preview.supersede(3)
        #expect(try await preview.play(third.window, of: session, number: 3))
        // The first pull of 4,096 frames starts in the crossfade, so the third window comes after it.
        for (channel, more) in await preview.renderOffline(frames: 8_192).enumerated() { out[channel] += more }

        let start = length == 144_000 ? 100_000 : 0
        let toSecond = crossfaded(
            loopFrames(first.audio.result, from: 100_000, count: 4_196),
            to: loopFrames(second.audio.result, from: start, count: 4_196))
        let toThird = crossfaded(
            loopFrames(second.audio.result, from: start + 4_196, count: 4_096),
            to: loopFrames(third.audio.result, from: start + 4_196, count: 4_096))
        try #require(out.allSatisfy { $0.count == 8_292 })
        expectMix(slice(out, 0..<4_196), toSecond, "the second window")
        expectMix(slice(out, 4_196..<8_292), toThird, "the third window")
        #expect(await preview.windows == 3)
    }

    /// C2: a change 100 frames into a crossfade waits for the first pull after its end. Control: a
    /// change that cuts the crossfade gives other frames from 100 on.
    @Test func aChangeInACrossfadeWaitsForItsEnd() async throws {
        let fixture = try stereo()
        let session = fixture.package.session
        let (window, audio) = try rumble(80, of: session, in: fixture)
        let preview = engine(fixture)
        preview.supersede(1)
        #expect(try await preview.play(window, of: session, number: 1))
        _ = await preview.renderOffline(frames: 1_000)

        var out: [[Float]] = [[], []]
        for (listen, pulls) in [(Listen.removedSound, [100]), (Listen.result, [100, 100, 4_096])] {
            preview.listen.withLock { $0 = listen }
            await preview.hear()
            for frames in pulls {
                for (channel, more) in await preview.renderOffline(frames: frames).enumerated() { out[channel] += more }
            }
        }

        let result = loopFrames(audio.result, from: 1_000, count: 4_396)
        let removed = loopFrames(audio.removed, from: 1_000, count: 4_396)
        try #require(out.allSatisfy { $0.count == 4_396 })
        expectMix(slice(out, 0..<300), slice(crossfaded(result, to: removed), 0..<300), "the first change")
        expectMix(
            slice(out, 300..<4_396), crossfaded(slice(removed, 300..<4_396), to: slice(result, 300..<4_396)),
            "the second change")
    }

    /// C1: Before is the current file of the clip, in both channels. Its stored noise reduction is over
    /// the rumble of the request, so the window reads the raw file. Fail: Before is that raw file. Near
    /// inputs: the raw file and Result differ.
    @Test func beforeHasEachStoredEffect() async throws {
        let fixture = try self.fixture()
        let session = try rendered(fixture, [request([.noise(.standard)])])
        let (window, audio) = try rumble(80, of: session, in: fixture)
        let clip = try #require(session.clip("c1")?.clip)
        try #require(clip.file != "f1" && window.file == "f1")
        let preview = engine(fixture)
        preview.listen.withLock { $0 = .before }
        preview.supersede(1)

        #expect(try await preview.play(window, of: session, number: 1))
        let out = await preview.renderOffline(frames: 144_000)

        let start = clip.offset.count
        let current = Array(try fixture.samples(clip.file, in: session)[start..<start + 144_000])
        let raw = try fixture.source("f1", 576_000..<720_000, channels: 1)
        expectMix(out, [current, current], tolerance: Level.step, "Before is not the current file")
        #expect(maxError(raw, current) > Level.step, "the stored noise reduction changed nothing")
        #expect(maxError(audio.result[0], current) > Level.step, "the rumble changed nothing")
    }

    /// C1: Before of a stereo clip has the two channels of its file. Fail: one channel on both sides.
    @Test func beforeOfAStereoClipHasItsTwoChannels() async throws {
        let fixture = try stereo()
        let session = fixture.package.session
        let window = try rumble(80, of: session, in: fixture).window
        let preview = engine(fixture)
        preview.listen.withLock { $0 = .before }
        preview.supersede(1)

        #expect(try await preview.play(window, of: session, number: 1))
        let out = await preview.renderOffline(frames: 4_096)

        let file = try fixture.source("f1", 48_000..<52_096, channels: 2)
        let sides = (0..<2).map { side in stride(from: side, to: file.count, by: 2).map { file[$0] } }
        expectMix(out, sides, "Before has not the two channels of the file")
    }
}
