import CoreAudio
import Foundation
import Testing

@testable import DirigibleAudio

/// The IO buffer requests of the Listener (decision 0044): the input device before the attach,
/// the output device of its unit, and the release at each end. The input is device 7, and the
/// output that requests is device 9.
extension ListenerTests {
    /// A Listener on `buffers`, whose attach notes "attach <device>" in `fake.events` and reads
    /// the block size that the fake write stored.
    func bufferListener(_ fake: BufferFake, _ buffers: IOBufferRequests, output: ListenOutput? = nil) -> Listener {
        var wrapped = hal.hal
        let attach = wrapped.attachListen
        wrapped.attachListen = { input throws(HALError) in
            fake.note("attach \(input.id)")
            let attached = try attach(input)
            return (fake.size(input.id), attached.rate, attached.detach)
        }
        let reports = reports
        return Listener(
            uid: "mic", tracks: unityTracks([.mono(1)]), hal: wrapped, output: output ?? self.output.output,
            buffers: buffers, report: { reports.add($0) }, retryInterval: .milliseconds(20))
    }

    /// The test output with `device` as the default output, whose start requests `device` first
    /// and releases it when the start throws.
    func requestingOutput(_ device: AudioObjectID) -> ListenOutput {
        output.setOutput(device)
        var wrapped = output.output
        let start = wrapped.start
        wrapped.start = { ring, rate, inputBlock, buffers throws(HALError) in
            let hold = buffers?.request(device, rate: 48_000)
            do throws(HALError) {
                return (try start(ring, rate, inputBlock, buffers).stop, hold)
            } catch {
                if let hold { buffers?.release(hold) }
                throw error
            }
        }
        return wrapped
    }

    /// C1: the attach reads the small size, so the ring rule takes an input block of 128.
    @Test func theInputRequestComesBeforeTheAttach() async throws {
        hal.set("mic", id: 7)
        let fake = BufferFake()
        let listener = bufferListener(fake, fake.registry())
        listener.start()
        _ = try #require(await input(after: [.playing]))
        #expect(fake.events == ["7 128", "attach 7"], "C1: the request comes before the attach")
        #expect(output.starts.map(\.inputBlock) == [128], "C1: the output starts at the input block of 128")
        await listener.off()
        #expect(fake.writes == ["7 128", "7 512"], "C4: the off restores the size")
    }

    /// C1: a failed try releases its hold, and the retries after it make no request.
    @Test func aFailedTryReleasesAndRetriesWriteNothing() async throws {
        hal.set("mic", id: 7)
        hal.failListen { _, count in count <= 3 ? .undone(kAudioHardwareUnspecifiedError) : nil }
        let fake = BufferFake()
        let listener = bufferListener(fake, fake.registry())
        listener.start()
        _ = try #require(await input(after: [.quiet, .playing]))
        #expect(hal.listenTries("mic").count == 4)
        #expect(fake.writes == ["7 128", "7 512"], "C1: one request and one release for 3 failed attaches")
        #expect(output.starts.map(\.inputBlock) == [512], "C1: the retry plays at the size of the device")
        await listener.off()
        #expect(fake.writes == ["7 128", "7 512"], "C1: no hold stays after the failed tries")
    }

    /// C1: a failed output start releases both holds, and the retries after it request neither
    /// device. A rate restart of the unit that a retry started requests nothing either.
    @Test func aFailedOutputStartReleasesAndRetriesWriteNothing() async throws {
        hal.set("mic", id: 7)
        output.failNextStarts(3)
        let fake = BufferFake()
        let listener = bufferListener(fake, fake.registry(), output: requestingOutput(9))
        listener.start()
        let input = try #require(await input(after: [.quiet, .playing]))
        #expect(hal.listenTries("mic").count == 4)
        let once = ["7 128", "9 128", "9 512", "7 512"]
        #expect(fake.writes == once, "C1: one request of each device for the failed tries")
        listener.post(.rate(44_100), from: input)
        await until("a rate change restarts the output") { output.starts.count == 2 }
        #expect(fake.writes == once, "the restart of a unit with no hold requests nothing")
        await listener.off()
        #expect(fake.writes == once, "C1: no hold stays after the failed tries")
    }

    /// A rate restart starts the new unit with a new output hold before it releases the old one,
    /// so the count of the output device never reaches 0.
    @Test func aRateRestartWritesNothing() async throws {
        hal.set("mic", id: 7)
        let fake = BufferFake()
        let listener = bufferListener(fake, fake.registry(), output: requestingOutput(9))
        listener.start()
        let input = try #require(await input(after: [.playing]))
        #expect(fake.writes == ["7 128", "9 128"])
        listener.post(.rate(44_100), from: input)
        await until("a rate change restarts the output") { output.starts.count == 2 }
        #expect(fake.writes == ["7 128", "9 128"], "the restart writes no size")
        await listener.off()
        #expect(fake.writes == ["7 128", "9 128", "7 512", "9 512"], "one output hold stays after the restart")
    }

    /// C8 (a): a lost device releases its hold, and its return requests again. The restore of the
    /// gone device fails, so the registry drops its entry.
    @Test func aDeviceThatComesBackRequestsAgain() async throws {
        hal.set("mic", id: 7)
        let fake = BufferFake()
        fake.fail("7 512")
        let listener = bufferListener(fake, fake.registry())
        listener.start()
        let first = try #require(await input(after: [.playing]))
        hal.set("mic", id: nil)
        listener.post(.alive(false), from: first)
        await until("the lost device is quiet") { reports.all == [.playing, .quiet] }
        #expect(fake.writes == ["7 128", "7 512"], "C8: the end releases the hold")
        fake.set(7, size: 512)
        hal.set("mic", id: 7)
        _ = try #require(await input(after: [.playing, .quiet, .playing]))
        #expect(fake.writes == ["7 128", "7 512", "7 128"], "C8: the return requests again")
        #expect(output.starts.map(\.inputBlock) == [128, 128])
        await listener.off()
    }

    /// C8 (c): the unit follows the default output (probe P6), so the output hold ends when the
    /// default output leaves its device. The restore moves the settle deadline of a take start.
    @Test func theOutputHoldEndsWhenTheDefaultOutputMoves() async throws {
        hal.set("mic", id: 7)
        let fake = BufferFake()
        let registry = fake.registry()
        let listener = bufferListener(fake, registry, output: requestingOutput(9))
        listener.start()
        _ = try #require(await input(after: [.playing]))
        let ring = try #require(output.starts.last?.ring)
        // The default output listener of the speaker guard ends in this refresh.
        func refresh(to device: AudioObjectID) async {
            SpeakerGuard.refresh(ring, output: { device }, watch: { _ in }, speakers: { _ in false })
            _ = await listener.counts()
        }
        await refresh(to: 9)
        #expect(fake.writes == ["7 128", "9 128"], "a refresh with the same output keeps the hold")
        output.setOutput(10)
        fake.at(.seconds(5))
        await refresh(to: 10)
        #expect(fake.writes == ["7 128", "9 128", "9 512"], "C8: the move releases the output hold")
        fake.at(.milliseconds(5100))
        await registry.settle()
        #expect(fake.sleeps == [fake.t0 + .seconds(6)], "a take start waits until 1 s after the restore")
        await listener.off()
        #expect(fake.writes == ["7 128", "9 128", "9 512", "7 512"], "the off restores only the input")
    }

    /// C8 (b): in a take, the release of a lost device waits, and its return joins the hold.
    @Test func aDeviceThatComesBackInATakeWritesNothing() async throws {
        hal.set("mic", id: 7)
        let fake = BufferFake()
        let registry = fake.registry()
        let listener = bufferListener(fake, registry)
        listener.start()
        let first = try #require(await input(after: [.playing]))
        registry.takeStarted()
        hal.set("mic", id: nil)
        listener.post(.alive(false), from: first)
        await until("the lost device is quiet") { reports.all == [.playing, .quiet] }
        fake.set(7, size: 512)
        hal.set("mic", id: 7)
        _ = try #require(await input(after: [.playing, .quiet, .playing]))
        #expect(fake.writes == ["7 128"], "C8: the return in a take writes nothing")
        registry.takeEnded()
        registry.queue.sync {}
        #expect(fake.writes == ["7 128"], "C8: the returned device keeps the hold after the take")
        await listener.off()
        #expect(fake.writes == ["7 128", "7 512"])
    }

    /// C9 (a): a failed write (another app holds the device) leaves the Listener playing at the
    /// size that the attach reads, with no hold.
    @Test func aFailedWritePlaysAtTheCurrentSize() async throws {
        hal.set("mic", id: 7)
        let fake = BufferFake()
        fake.fail("7 128")
        let listener = bufferListener(fake, fake.registry())
        listener.start()
        _ = try #require(await input(after: [.playing]))
        #expect(fake.writes == ["7 128"], "C9: the Listener requested the small size")
        #expect(output.starts.map(\.inputBlock) == [512], "C9: the output starts at the current size")
        await listener.off()
        #expect(fake.writes == ["7 128"], "C9: no hold, so no restore")
    }
}
