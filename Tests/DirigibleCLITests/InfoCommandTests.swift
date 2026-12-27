import DirigibleCore
import Foundation
import Testing

/// Golden tests of the two views of `info`. The JSON view is a contract with scripts and agents
/// (decision 0011). The session is written through the library, not the CLI.
struct InfoCommandTests {
    let package: TemporaryPackage

    init() throws {
        var session = Session(sampleRate: 48_000)
        try session.addCapture(
            Capture(
                id: "k1", deviceUID: "usb-1", deviceName: "USB Mic", hostTimeNanos: 123_456_789, sampleTime: 1234.5,
                nominalSampleRate: 48_000, measuredSampleRate: 48_000.1, latency: 12, resampledFromRate: 44_100,
                driftCorrected: false))
        try session.addFile(AudioFile(id: "f1", path: "host-1.wav", layout: .mono, length: 480_000, capture: "k1"))
        try session.addFile(AudioFile(id: "f2", path: "guest.wav", layout: .stereo, length: 1000))
        try session.addTrack("host", name: "Host", layout: .mono)
        try session.setGain(Gain(dB: -3.5)!, track: "host")
        try session.setRoute(Route.device(uid: "BuiltIn", channels: .mono(1)), track: "host")
        try session.place(Clip(id: "c1", file: "f1", start: 0, offset: 0, length: 480_000), on: "host")
        try session.split("c1", at: 96_000)
        try session.setGain(Gain(dB: -6)!, clip: "c1@96000")
        try session.addTrack("guest", name: "Guest", layout: .stereo)
        try session.place(Clip(id: "c3", file: "f2", start: 0, offset: 0, length: 1000), on: "guest")
        try session.setMarker(Marker(id: "m1", name: "Note", position: 96_000, kind: .marker))
        try session.setMarker(Marker(id: "m2", name: "Intro", position: 48_000, kind: .chapter))
        try session.setRecording(
            Recording(take: 2, playheadFrame: 0, takeStartHostTimeNanos: 987_654_321, armedTracks: ["host"]))
        package = try TemporaryPackage(session)
    }
}

/// The sync state in `info`, `info --json`, and `info --json --compact` (decision 0061, C6).
struct SessionViewTests {
    /// The keys of the sync state in the JSON of `info`.
    struct SyncView: Decodable, Equatable {
        struct Take: Decodable, Equatable {
            let take: Int
            let state: String
            let offset: Int?
            let from: Int?
            let shifts: Int?
        }
        struct Fault: Decodable, Equatable {
            let file: String
            let errno: Int32
        }
    }

    func json(_ package: TemporaryPackage, _ flags: String...) async throws -> SyncView {
        let result = try await package.run(["info", "PKG", "--json"] + flags)
        try #require(result.status == 0, "\(result)")
        return try JSONDecoder().decode(SyncView.self, from: Data(result.stdout.utf8))
    }
}
