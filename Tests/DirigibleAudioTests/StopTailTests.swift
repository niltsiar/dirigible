import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The last frames that a device writer keeps on a device with an input latency (decision 0004,
/// **Timing**).
@MainActor
struct StopTailTests {
    let folder: TemporaryFolder
    /// The latency is 300 ms at 48 kHz.
    let box = InputDevice(
        uid: "box", name: "Slow Box", nominalRate: 48_000, availableRates: [24_000...24_000, 48_000...48_000],
        channelsPerBuffer: [1], latency: 14_400)!

    init() throws { folder = try TemporaryFolder() }

    /// The frames of the segment file `stem`.
    func frames(_ stem: String) throws -> Int {
        try readAudio(folder.url.appending(path: "\(stem).caf")).samples.count
    }

    /// The rate drops to 24 kHz 0.5 s before the end, so the latency frames last 600 ms there: the
    /// second segment has 1.1 s. The latency at the rate of the device gives 19,200 frames.
    @Test func theEndUsesTheLatencyAtTheRateOfTheRecord() async throws {
        let hal = TestHAL([box])
        let url = folder.url
        let writer = DeviceWriter(
            device: box, tracks: [(arm: 1, channels: .mono(1))], files: TakeFiles(take: 1, folder: { url }),
            hal: hal.hal, silenceLimit: noWatchdog, firstRecordLimit: noWatchdog)
        writer.end(atHostNanos: takeStart + 1_000_000_000)
        writer.start()
        let input = SyntheticInput(hal, "box")
        var clock = DeviceClock()
        var records = clock.run(seconds: 0.5)
        clock.headerRate = 24_000
        clock.realRate = 24_000
        records += clock.run(seconds: 1.5)

        input.play(records)
        await input.wait()
        let gaps = await writer.finish()

        #expect(gaps == [:])
        #expect(try frames("take1-1-1") == 24_000)
        #expect(try frames("take1-1-2") == 26_400)
    }
}
