import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The input monitor of decision 0015: a device writer with no take meters the armed tracks and
/// writes no file. Each test has its control.
@MainActor
struct MonitorTests {
    let duo = duoInput

    /// A package with `t1` on channel 1 of `duo`, `t2` on channel 2, and `t3` with no route. The
    /// file work runs off the main actor (the tdd skill).
    func package() async throws -> (folder: TemporaryFolder, url: URL) {
        let folder = try TemporaryFolder()
        let url = folder.url.appending(path: "Show.dirigible")
        try await offMainActor {
            var session = Session(sampleRate: 48_000)
            try session.addTrack("t1", name: "Host", layout: .mono)
            try session.addTrack("t2", name: "Guest", layout: .mono)
            try session.addTrack("t3", name: "Music", layout: .mono)
            try session.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t1")
            try session.setRoute(Route.device(uid: "duo", channels: .mono(2)), track: "t2")
            try session.write(to: url)
        }
        return (folder, url)
    }

    func open(_ url: URL, _ hal: TestHAL, access: MicrophoneAccess? = nil) async throws -> Studio {
        let studio = try await Studio.open(url)
        studio.environment = .test(hal, access: access)
        return studio
    }

    /// The recursive file list of the package and the bytes of `session.xml`.
    func files(_ url: URL) async throws -> (paths: [String], session: Data) {
        let result = LockedBox<([String], Data)>()
        try await offMainActor {
            let paths = FileManager.default.enumerator(atPath: url.path)?.compactMap { $0 as? String } ?? []
            result.value = (paths.sorted(), try Data(contentsOf: url.appending(path: "session.xml")))
        }
        let (paths, session) = try #require(result.value)
        return (paths, session)
    }

    func peak(_ studio: Studio, _ track: TrackID) -> Float { studio.liveTracks[track]?.peak ?? 0 }

    // MARK: Criterion 9

    @Test func aMissingDeviceStartsLost() async throws {
        let (folder, url) = try await package()
        let hal = TestHAL([duo])
        hal.set("duo", id: nil)
        let studio = try await open(url, hal)

        try await studio.monitor(armed: ["t1"])
        await until("t1 is not lost") { studio.liveTracks["t1"]?.state == .deviceLost }
        #expect(hal.tries("duo").isEmpty)

        hal.set("duo", id: 7)
        studio.monitorWriter("duo")?.post(.devicesChanged, from: nil)
        let input = SyntheticInput(hal, "duo")
        var clock = DeviceClock()
        input.play(clock.run(seconds: 0.1))
        await input.wait()
        await until("t1 did not come back") { studio.liveTracks["t1"]?.state == .monitoring }
        await studio.settle()
        _ = folder
    }

    /// After the attach of a come back, the track stays lost. Only a record, also one of zeros, says
    /// that the device works again (run first-episode, C7).
    @Test func aComeBackHasNoInputUntilItsFirstRecord() async throws {
        let (folder, url) = try await package()
        let hal = TestHAL([duo])
        let studio = try await open(url, hal)
        let input = SyntheticInput(hal, "duo")
        var clock = DeviceClock()
        try await studio.monitor(armed: ["t1"])
        input.play(clock.run(seconds: 0.1, value: 0))
        await input.wait()
        await until("a record gives no input") { studio.liveTracks["t1"]?.hasInput == true }

        hal.set("duo", id: nil)
        studio.monitorWriter("duo")?.post(.devicesChanged, from: nil)
        await until("t1 is not lost") { studio.liveTracks["t1"]?.state == .deviceLost }
        #expect(studio.liveTracks["t1"]?.hasInput == true, "a record came before the loss")

        hal.set("duo", id: 8)
        studio.monitorWriter("duo")?.post(.devicesChanged, from: nil)
        await until("an attach with no record gives input") { studio.liveTracks["t1"]?.hasInput == false }
        #expect(studio.liveTracks["t1"]?.state == .deviceLost)
        input.play(clock.run(seconds: 0.1, value: 0))
        await input.wait()
        await until("the first record gives no input") { studio.liveTracks["t1"]?.hasInput == true }
        await until("the first record does not end the loss") { studio.liveTracks["t1"]?.state == .monitoring }
        await studio.settle()
        _ = folder
    }

    /// Input Levels shows a muted microphone before the take (run first-episode, C8). The smallest
    /// sound ends the warning: a quiet room is not a mute.
    @Test func aSilentMicrophoneShowsNoSignalInInputLevels() async throws {
        let (folder, url) = try await package()
        let hal = TestHAL([duo])
        let studio = try await open(url, hal)
        let input = SyntheticInput(hal, "duo")
        let zeros = [Float](repeating: 0, count: 2 * 48_000 * 6)
        try await studio.monitor(armed: ["t1"])
        input.play(records([zeros], layout: [2], rate: 48_000))
        await input.wait()
        await until("no warning") { studio.liveTracks["t1"]?.state == .noSignal }

        let quiet = [Float](repeating: 0.00001, count: 2 * 4_800)
        input.play(
            records([quiet], layout: [2], rate: 48_000, sampleStart: 288_000, hostStart: takeStart + 6_000_000_000))
        await input.wait()
        await until("a sound does not end the warning") { studio.liveTracks["t1"]?.state == .monitoring }

        // The microphone comes back dead: its sound from before the loss does not count.
        hal.set("duo", id: nil)
        studio.monitorWriter("duo")?.post(.devicesChanged, from: nil)
        await until("t1 is not lost") { studio.liveTracks["t1"]?.state == .deviceLost }
        hal.set("duo", id: 8)
        studio.monitorWriter("duo")?.post(.devicesChanged, from: nil)
        await until("duo did not attach again") { hal.inputs("duo").count == 2 }
        input.play(
            records([zeros], layout: [2], rate: 48_000, sampleStart: 336_000, hostStart: takeStart + 7_000_000_000))
        await input.wait()
        await until("no warning after the come back") { studio.liveTracks["t1"]?.state == .noSignal }
        await studio.settle()
        _ = folder
    }
}

/// A value that a `@Sendable` closure sets and the test reads after it.
final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?

    var value: Value? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// The mono `meterTone`, and the one of `duo`: the tone on channel 1, silence on channel 2. A
/// global is made once.
private let monoTone = meterTone(channels: 1)
private let duoTone = meterTone(channels: 2)

/// The tone, made off the main actor, so it does not hold the main-actor tests.
@concurrent nonisolated func toneRecords(channels: Int = 2) async -> [InputRecord] {
    channels == 1 ? monoTone : duoTone
}
