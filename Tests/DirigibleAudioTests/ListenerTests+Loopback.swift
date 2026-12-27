import CoreAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The loopback rule of the Listener (decision 0044): a monitor that can feed its own input plays
/// zeros, and a change of the subdevices of an aggregate input reads the set again.
extension ListenerTests {
    /// A change of the active subdevices of an aggregate input mutes the ring at once and starts
    /// again, so the new appearance reads the loopback set again (code gate round 1, item 2).
    @Test func aSubdeviceChangeReadsTheLoopbackAgain() async throws {
        hal.setAggregate("mic", subdevices: [40, 41], virtual: [])
        output.setOutput(41)
        let listener = listener()
        listener.start()
        let first = try #require(await input(after: [.playing]))
        #expect(!first.ring.speakers, "no virtual subdevice: the monitor plays")
        hal.setAggregate("mic", subdevices: [40, 41], virtual: [41])
        listener.post(.subdevices, from: first)
        #expect(first.ring.speakers, "the ring plays zeros at once")
        await until("a second appearance reports the loopback") {
            hal.listenTries("mic").count == 2 && reports.all == [.playing, .loopback]
        }
        #expect(hal.listenTries("mic").last?.ring.speakers == true, "the new ring plays zeros")
        await listener.off()
    }

    /// A subdevice change between the loopback read and the listener add has no listener call.
    /// The Listener reads the set again after the attach, so it never plays with the old set: the
    /// first appearance fails, and the retry reads the new set (code gate round 2, item 3).
    @Test func aSubdeviceChangeBeforeTheAddReadsTheLoopbackAgain() async throws {
        hal.setAggregate("mic", subdevices: [40, 41], virtual: [])
        hal.setAggregateAtAttach("mic", subdevices: [40, 41], virtual: [41])
        output.setOutput(41)
        let listener = listener()
        listener.start()
        await until("the retry reports the loopback") { reports.all == [.quiet, .loopback] }
        #expect(hal.listenTries("mic").count == 2, "the first appearance fails, and the retry plays zeros")
        #expect(output.starts.count == 1, "only the appearance with the new set starts the unit")
        await listener.off()
    }

    /// An unknown loopback set plays zeros and reports quiet, so the header shows the text that
    /// asks for a toggle, which reads the set again. A known loopback device keeps `.loopback`
    /// (code gate round 2, item 4). The aggregate lists itself (the mic has ID 1), so its set
    /// is unknown.
    @Test func anUnknownLoopbackIsQuiet() async throws {
        hal.setAggregate("mic", subdevices: [1], virtual: [])
        output.setOutput(5)
        let listener = listener()
        listener.start()
        let input = try #require(await input(after: [.quiet]), "an unknown set reports quiet")
        #expect(input.ring.speakers, "an unknown set plays zeros")
        await listener.off()
    }

    /// The loopback devices of an aggregate (transport 'grup', or 'fgrp' for an auto-aggregate):
    /// the virtual devices under it and the aggregate itself; unknown when a read fails (fail
    /// closed). Device 2 is virtual, 3 is USB, 4 is an aggregate of 3 and 2, 5 is an aggregate
    /// of 3, 6 is an aggregate with no read, 7 is an auto-aggregate of 2, 8 is an
    /// auto-aggregate with no read, and 9 is an aggregate of 4 and 3.
    @Test func anAggregateGivesItsVirtualLeaves() {
        let transports: [AudioObjectID: UInt32] = [
            2: kAudioDeviceTransportTypeVirtual, 3: kAudioDeviceTransportTypeUSB,
            4: kAudioDeviceTransportTypeAggregate, 5: kAudioDeviceTransportTypeAggregate,
            6: kAudioDeviceTransportTypeAggregate, 7: kAudioDeviceTransportTypeAutoAggregate,
            8: kAudioDeviceTransportTypeAutoAggregate, 9: kAudioDeviceTransportTypeAggregate,
        ]
        let subdevices: [AudioObjectID: [AudioObjectID]] = [4: [3, 2], 5: [3], 7: [2], 9: [4, 3]]
        let loopback = { (device: AudioObjectID) in
            loopbackDevices(device, transport: { transports[$0] }, subdevices: { subdevices[$0] })
        }
        #expect(loopback(2) == .devices([2]), "a virtual device is its own loopback")
        #expect(loopback(3) == .devices([]), "a USB device is no loopback")
        #expect(loopback(4) == .devices([4, 2]), "an aggregate gives its virtual subdevice")
        #expect(loopback(5) == .devices([]), "an aggregate of hardware devices is no loopback")
        #expect(loopback(6) == .unknown, "an aggregate with a failed subdevice read is unknown")
        #expect(loopback(7) == .devices([7, 2]), "an auto-aggregate gives its virtual subdevice")
        #expect(loopback(8) == .unknown, "an auto-aggregate with a failed subdevice read is unknown")
        #expect(loopback(9) == .devices([9, 4, 2]), "a nested aggregate gives its virtual leaf")
    }
}
