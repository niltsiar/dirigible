import AudioToolbox
import CoreAudio
import Testing

@testable import DirigibleAudio

extension OutputTerm {
    /// The term of the built-in speakers of the S1 step 0 probe (run 2026-10-28-pre-roll): device
    /// latency 19, stream latency 284, safety offset 77, and an IO buffer of 512 frames at 48 kHz.
    /// Each part differs, so a dropped or doubled part gives another sum.
    static let builtIn = OutputTerm.device(
        Device(latency: 19, streamLatency: 284, safetyOffset: 77, bufferFrames: 512, rate: 48_000, uid: "out-uid")!)
}

/// Criterion P29 (run 2026-10-28-pre-roll): the output term and its conversion at the device rate.
struct OutputLatencyTests {
    /// 19 + 284 + 77 + 512 = 892. A part dropped gives 873, 608, 815, or 380; a part counted twice
    /// gives 911, 1176, 969, or 1404.
    @Test func sumsTheFourTerms() throws {
        let fake = FakeLatencyHAL()
        let term = try readOutputTerm(device: fake.currentDevice, reads: fake.reads).get()
        guard case .device(let device) = term else {
            Issue.record("not a device term: \(term)")
            return
        }
        #expect(device.frames == 892)
        #expect(device.rate == 48_000 && device.uid == "out-uid")
        #expect(term == .builtIn)
        // At the 48 kHz device rate, not at the 44.1 kHz session rate (20.227 ms and 892 frames).
        #expect(term.nanos(sessionRate: 44_100) == 18_583_333)
        #expect(term.sessionFrames(sessionRate: 44_100) == 820)
        let bad = FakeLatencyHAL(failing: .streamLatency)
        #expect(
            readOutputTerm(device: bad.currentDevice, reads: bad.reads)
                == .failure(.read(FakeLatencyHAL.Read.streamLatency.fault)))
    }
}

/// A fake HAL with one output device and its stream. Each read checks its object and its scope,
/// and the `failing` read fails.
struct FakeLatencyHAL: Sendable {
    enum Read: CaseIterable, Sendable {
        case device, latency, streams, noStream, streamLatency, safety, buffer, rate, uid

        /// The fault that the reader gives when this read fails.
        var fault: HALReadFault {
            switch self {
            case .device: HALReadFault(read: .currentDevice, status: FakeLatencyHAL.status)
            case .latency: HALReadFault(read: .deviceLatency, status: FakeLatencyHAL.status)
            case .streams: HALReadFault(read: .streams, status: FakeLatencyHAL.status)
            case .noStream: HALReadFault(read: .streams, status: nil)
            case .streamLatency: HALReadFault(read: .streamLatency, status: FakeLatencyHAL.status)
            case .safety: HALReadFault(read: .safetyOffset, status: FakeLatencyHAL.status)
            case .buffer: HALReadFault(read: .bufferFrames, status: FakeLatencyHAL.status)
            case .rate: HALReadFault(read: .rate, status: FakeLatencyHAL.status)
            case .uid: HALReadFault(read: .uid, status: nil)
            }
        }
    }

    static let id: AudioObjectID = 71
    static let streamID: AudioStreamID = 72
    static let status = kAudioHardwareUnknownPropertyError

    var device: UInt32 = 19
    var stream: UInt32 = 284
    var safety: UInt32 = 77
    var buffer: UInt32 = 512
    var rate: Double = 48_000
    /// The scope of the device latency, the stream list, and the safety offset.
    var scope = kAudioObjectPropertyScopeOutput
    var failing: Read?

    /// The current device of the engine output unit.
    var currentDevice: Result<AudioObjectID, HALReadFault> {
        failing == .device ? .failure(Read.device.fault) : .success(Self.id)
    }

    var reads: LatencyReads {
        let fake = self
        return LatencyReads(
            number: { id, selector, scope throws(HALError) in
                // The object tells the two latencies apart: both selectors are 'ltnc'.
                let global = kAudioObjectPropertyScopeGlobal
                let parts: [(AudioObjectID, AudioObjectPropertySelector, AudioObjectPropertyScope, UInt32, Read)] = [
                    (Self.id, kAudioDevicePropertyLatency, fake.scope, fake.device, .latency),
                    (Self.streamID, kAudioStreamPropertyLatency, global, fake.stream, .streamLatency),
                    (Self.id, kAudioDevicePropertySafetyOffset, fake.scope, fake.safety, .safety),
                    (Self.id, kAudioDevicePropertyBufferFrameSize, global, fake.buffer, .buffer),
                ]
                guard let part = parts.first(where: { $0.0 == id && $0.1 == selector }), part.2 == scope,
                    fake.failing != part.4
                else { throw .status(Self.status) }
                return part.3
            },
            rate: { id throws(HALError) in
                guard id == Self.id, fake.failing != .rate else { throw .status(Self.status) }
                return fake.rate
            },
            uid: { id in id == Self.id && fake.failing != .uid ? "out-uid" : nil },
            streams: { id, scope throws(HALError) in
                guard id == Self.id, scope == fake.scope, fake.failing != .streams else { throw .status(Self.status) }
                return fake.failing == .noStream ? [] : [Self.streamID]
            })
    }
}
