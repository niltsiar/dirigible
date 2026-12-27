import CoreAudio
import Testing
import os

@testable import DirigibleAudio

/// The device list (criterion 5): the parse of HAL property values, and read-only checks of the
/// real list of this Mac. No test opens a device or asks for the microphone.
struct DeviceListTests {
    /// Calls `body` with an input stream configuration of `channels` per buffer.
    func withConfiguration<Result>(_ channels: [Int], _ body: (UnsafePointer<AudioBufferList>) -> Result) -> Result {
        let list = AudioBufferList.allocate(maximumBuffers: max(1, channels.count))
        defer { free(list.unsafeMutablePointer) }
        list.unsafeMutablePointer.pointee.mNumberBuffers = UInt32(channels.count)
        for (index, count) in channels.enumerated() {
            list[index] = AudioBuffer(mNumberChannels: UInt32(count), mDataByteSize: 0, mData: nil)
        }
        return body(list.unsafePointer)
    }

    func device(_ counts: [Int]) -> InputDevice? {
        withConfiguration(counts) { configuration in
            InputDevice(
                uid: "usb-1", name: "USB Mic", nominalRate: 48_000,
                valueRanges: [AudioValueRange(mMinimum: 44_100, mMaximum: 44_100)],
                channelsPerBuffer: channels(of: configuration), latency: 0)
        }
    }

    @Test func theParseKeepsTheChannelsOfEachBuffer() throws {
        let parsed = try #require(device([2, 1]))
        #expect(parsed.channelsPerBuffer == [2, 1])
        #expect(parsed.channelCount == 3)
        #expect(parsed.availableRates == [44_100...44_100])
    }

    /// The real list, read only: invariants, because each Mac has other devices.
    @Test func eachListedDeviceHasInputAndItsUIDLooksItUp() {
        let devices = InputDevice.all()
        #expect(Set(devices.map(\.uid)).count == devices.count)
        for device in devices {
            #expect(device.channelCount > 0)
            #expect(InputDevice.lookUp(uid: device.uid)?.device == device)
        }
    }

    // MARK: B2, the default devices

    /// B2b: each read also reads the defaults, also when the devices did not change.
    @MainActor @Test func aChangeReadsTheDefaultsAgain() async {
        let speakers = OSAllocatedUnfairLock(initialState: true)
        let list = DeviceList(
            read: { [] }, defaults: { AudioDefaults(inputUID: "mic", speakers: speakers.withLock { $0 }) })
        await until("no first read") { list.reads >= 1 }
        #expect(list.defaults == AudioDefaults(inputUID: "mic", speakers: true), "the first read set no defaults")
        speakers.withLock { $0 = false }
        list.changed()
        await until("no second read") { list.reads >= 2 }
        #expect(!list.defaults.speakers, "the read again kept the old speaker flag")
    }
}
