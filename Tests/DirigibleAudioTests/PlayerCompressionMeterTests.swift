import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C13 of run track-compressor (decision 0084 D8): the Player gives the largest reduction e of each
/// compressed heard track over the piece frames of each chunk, when the output plays the chunk.
/// The Player renders offline; one pull is one chunk of 4 800 frames (0.1 s). A 1 kHz sine at
/// -10 dBFS RMS is 26 dB over the threshold of amount 100, so e is 0.75 x 26 = 19.5 dB.
struct PlayerCompressionMeterTests {
    let forward = Shuttle(direction: .forward, rate: .one)

    /// A stereo 1 kHz sine at `dBFS` RMS for `seconds`, after `silence` seconds of zeros.
    static func sine(_ dBFS: Double, seconds: Double, silence: Double = 0) -> [[Float]] {
        let amplitude = pow(10, dBFS / 20) * 2.squareRoot()
        let (zeros, frames) = (Int(silence * 48_000), Int(seconds * 48_000))
        let samples =
            [Float](repeating: 0, count: zeros)
            + (0..<frames).map { Float(amplitude * sin(2 * Double.pi * 1_000 * Double($0) / 48_000)) }
        return [samples, samples]
    }

    static func compressed(_ amount: Int, _ session: Session, tracks: Set<TrackID>) throws -> Session {
        MixReaderCompressorTests.with(try MixReaderCompressorTests.compressor(amount), session, tracks: tracks)
    }

    /// The reading after each of `chunks` pulls of one chunk.
    func readings(_ player: Player, chunks: Int) async -> [Player.Reading] {
        var readings: [Player.Reading] = []
        for _ in 0..<chunks {
            _ = await player.renderOffline(frames: 4_800)
            readings.append(await player.reading())
        }
        return readings
    }

    /// `t1` plays the sine after 1 s of silence, `t2` a sine at -50 dBFS RMS, under the knee start;
    /// both have amount 100. `t3` plays the sine at amount 100 but is muted, and `t4` plays it with
    /// its compressor off. The feed runs at least one chunk ahead of the output, so a value at
    /// render time shows the reduction of the sine one chunk early.
    @Test func eachChunkGivesItsReductionWhenTheOutputPlaysIt() async throws {
        let package = try MixPackage()
        try package.addFile("loud", channels: Self.sine(-10, seconds: 3, silence: 1))
        try package.addFile("quiet", channels: Self.sine(-50, seconds: 4))
        for (track, file) in [("t1", "loud"), ("t2", "quiet"), ("t3", "loud"), ("t4", "loud")] {
            try package.addTrack(
                TrackID(track), layout: .stereo, clip: ClipID("c" + track), file: FileID(file), start: 0, offset: 0,
                length: 192_000)
        }
        var session = try Self.compressed(100, package.session, tracks: ["t1", "t2", "t3"])
        try session.setMuted(true, tracks: ["t3"])
        let url = package.url
        let player = Player(package: { url }, output: .offline, session: session)
        await player.apply(.play(from: 0, shuttle: forward), number: 1)
        for reading in await readings(player, chunks: 30) {
            let (values, heard) = (reading.compression, reading.frame)
            #expect(values["t2"] == 0, "C13: a track under the threshold gives 0 at \(heard): \(values)")
            #expect(values["t3"] == nil && values["t4"] == nil, "C13: muted and off give no value at \(heard)")
            let value = try #require(values["t1"], "C13: the compressed track has a value at \(heard)")
            if heard <= 48_000 {
                #expect(value == 0, "C13: the chunk before the sine gives 0 when heard at \(heard), not \(value)")
            } else if heard >= 52_800 {
                #expect(abs(value - 19.5) <= 0.05, "C13: the sine gives 19.5 dB at \(heard), not \(value)")
            }
        }
        await player.apply(.stop, number: 2)
        #expect(await player.reading().compression.isEmpty, "C13: a stopped Player gives no value")
    }

    /// An amount change from 100 to 1 crossfades the next chunk. The value of that chunk is the
    /// value of amount 1, from the soft knee: near input, the render of the old session (amount 100)
    /// gives 19.5 dB.
    @Test func theMeterShowsTheNewAmountInACrossfade() async throws {
        let package = try MixPackage()
        try package.addFile("loud", channels: Self.sine(-10, seconds: 4))
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "loud", start: 0, offset: 0, length: 192_000)
        let url = package.url
        let player = Player(
            package: { url }, output: .offline, session: try Self.compressed(100, package.session, tracks: ["t1"]))
        await player.apply(.play(from: 0, shuttle: forward), number: 1)
        _ = await readings(player, chunks: 5)
        // Offline, the node moves only at a pull: a full feed schedules no chunk before the next pull.
        let full = 5 * 4_800 + Player.depth * 4_800
        _ = await untilHolds("the feed is full") { await player.scheduledFrames >= full }
        let start = await player.scheduledFrames
        await player.update(try Self.compressed(1, package.session, tracks: ["t1"]), revision: 1)
        var values: [Frames: Float] = [:]
        for reading in await readings(player, chunks: 6) { values[reading.frame] = reading.compression["t1"] }

        let curve = try TrackCompressor.Amount(1).curve
        let over = -10 - curve.threshold
        let knee = over + curve.knee / 2
        let expected = Float((1 - 1 / curve.ratio) * knee * knee / (2 * curve.knee))
        let old = try #require(values[Frames(start)], "the chunk before the crossfade is heard")
        #expect(abs(old - 19.5) <= 0.05, "control: the chunk before the crossfade gives amount 100: \(old)")
        let crossfaded = try #require(values[Frames(start + 4_800)], "the crossfade chunk is heard")
        #expect(
            abs(crossfaded - expected) <= 0.05,
            "C13: the crossfade chunk gives \(crossfaded) dB, not the \(expected) dB of amount 1")
    }

    /// The reader gives the largest e over the piece frames of a render of 9 600 frames from 1 s.
    /// An 8-frame burst at full scale in the first warm-up frame of the detector gives no
    /// reduction. The same burst 200 frames into the piece gives about 13.7 dB, and its release
    /// ends before the piece end, so the last e of the piece is 0.
    @Test func aBurstInTheWarmUpFramesOnlyGivesNoReduction() throws {
        func largest(burstAt burst: Int) throws -> Float? {
            let package = try MixPackage()
            var samples = [Float](repeating: 0, count: 96_000)
            for frame in burst..<burst + 8 { samples[frame] = 1 }
            try package.addFile("f1", channels: [samples, samples])
            try package.addTrack("t1", layout: .stereo, clip: "c1", file: "f1", start: 0, offset: 0, length: 96_000)
            package.session = try Self.compressed(100, package.session, tracks: ["t1"])
            let reader = package.reader()
            _ = try package.render(reader, 48_000..<57_600)
            return reader.reductions["t1"]
        }
        let lead = TrackStage(sampleRate: 48_000, span: 9_600).detectorLead(before: 48_000)
        let warmUp = try #require(try largest(burstAt: 48_000 - lead), "the compressed track has a value")
        #expect(warmUp == 0, "C13: a burst in the warm-up frames only gives \(warmUp) dB")
        let inPiece = try #require(try largest(burstAt: 48_200), "the compressed track has a value")
        #expect(inPiece > 10, "C13: a burst in the piece gives its largest e, not \(inPiece) dB")
    }

    /// The studio reads the Player value in play, and no value after the stop.
    @MainActor @Test func theStudioReadsThePlayerInPlay() async throws {
        let package = try MixPackage()
        try package.addFile("loud", channels: Self.sine(-10, seconds: 4))
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "loud", start: 0, offset: 0, length: 192_000)
        package.session = try Self.compressed(100, package.session, tracks: ["t1"])
        try package.session.write(to: package.url)
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([]))
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        _ = await studio.renderOffline(frames: 96_000)
        await until("C13: the studio reads 19.5 dB of the Player in play") {
            abs((studio.compression["t1"] ?? 0) - 19.5) <= 0.05
        }
        await studio.perform(.playStop)
        #expect(studio.compression.isEmpty, "C13: a stopped studio with no monitor reads no value")
        await studio.settle()
    }

    /// The Player copies the reductions of each chunk, so the reader keeps the only reference to its
    /// reduction storage, and each render reuses it, also the render of a crossfade chunk.
    @Test func eachRenderReusesTheReductionStorageOfTheReader() async throws {
        let package = try MixPackage()
        try package.addFile("loud", channels: Self.sine(-10, seconds: 4))
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "loud", start: 0, offset: 0, length: 192_000)
        let url = package.url
        let player = Player(
            package: { url }, output: .offline, session: try Self.compressed(100, package.session, tracks: ["t1"]))
        await player.apply(.play(from: 0, shuttle: forward), number: 1)
        _ = await player.renderOffline(frames: 4_800)
        let first = try #require(await player.reductionStorage(), "the feed reader has reductions")
        var storages: Set<Int> = []
        for chunk in 0..<8 {
            if chunk == 4 { await player.update(try Self.compressed(1, package.session, tracks: ["t1"]), revision: 1) }
            _ = await player.renderOffline(frames: 4_800)
            storages.insert(try #require(await player.reductionStorage()))
        }
        #expect(storages == [first], "the reader reduction storage moved: \(storages.count) storages")
    }

    /// A play start and a stop clear the Player value of the studio: after a play and a stop, the
    /// next play reads no value until the Player gives one of that play.
    @MainActor @Test func aNewPlayReadsNoValueOfTheLastPlay() async throws {
        let package = try MixPackage()
        try package.addFile("loud", channels: Self.sine(-10, seconds: 4))
        try package.addTrack("t1", layout: .stereo, clip: "c1", file: "loud", start: 0, offset: 0, length: 192_000)
        package.session = try Self.compressed(100, package.session, tracks: ["t1"])
        try package.session.write(to: package.url)
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([]))
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        _ = await studio.renderOffline(frames: 96_000)
        await until("the first play gives 19.5 dB") { abs((studio.compression["t1"] ?? 0) - 19.5) <= 0.05 }
        await studio.perform(.playStop)
        #expect(studio.play.compression.isEmpty, "the stop keeps \(studio.play.compression)")
        await studio.perform(.seek(.start))
        let start = Task { await studio.perform(.playStop) }
        // The play start sets `playback` before its first await; the Player reading comes later.
        var yields = 0
        while studio.playback == .stopped, yields < 1_000 {
            await Task.yield()
            yields += 1
        }
        #expect(studio.playback != .stopped, "the second play starts")
        #expect(studio.compression.isEmpty, "the second play reads \(studio.compression) of the first play")
        await start.value
        _ = await studio.renderOffline(frames: 96_000)
        await until("the second play gives 19.5 dB") { abs((studio.compression["t1"] ?? 0) - 19.5) <= 0.05 }
        await studio.perform(.playStop)
        await studio.settle()
    }
}

extension Player {
    /// The address of the reduction storage of the feed reader: a storage identity, for a test.
    func reductionStorage() -> Int? {
        feed.map { unsafeBitCast($0.mix.reductions, to: Int.self) }
    }
}
