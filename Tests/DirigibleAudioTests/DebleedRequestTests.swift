import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The reference of a debleed request (decision 0087 D3): the reference track, its take files by
/// take time, the kind of each capture, and the refusals of C9 and C23 of the bleed-removal run.
struct DebleedRequestTests {
    /// A 48 kHz session with the mic track `mic` on a USB device and each track of `apps` routed to
    /// an app, with the anchors of take 1 and take 2.
    struct Fixture {
        static let takeStart: UInt64 = 1_000_000_000_000
        /// The device UID that the capture of an app source gets in a take (`appUID`).
        static let tap = appUID("us.zoom.xos")
        static let length = 480_000
        var session = Session(sampleRate: 48_000)
        var anchors: [Int: Result<Recording, FinalizeError>] = [:]
        var map: TakeMap { TakeMap.of(session, anchors: .success(anchors)).map }

        init(apps: [TrackID] = ["call"], devices: [TrackID] = []) throws {
            for track in ["mic"] + devices {
                try session.addTrack(track, name: track.rawValue, layout: .mono)
                try session.setRoute(.device(uid: "usb", channels: .mono(1)), track: track)
            }
            for track in apps {
                try session.addTrack(track, name: track.rawValue, layout: .mono)
                try session.setRoute(.app(bundleID: "us.zoom.xos"), track: track)
            }
            for take in 1...2 {
                anchors[take] = .success(
                    Recording(
                        take: take, playheadFrame: 0, takeStartHostTimeNanos: Self.takeStart,
                        armedTracks: session.tracks.map(\.id)))
            }
        }

        /// Adds the take file `take<take>-<arm>-<segment>` of `frames` (10 s) of a capture of `uid`,
        /// which starts at take frame `first`, by default where a segment of its length before it
        /// ends, and its clip of the same ID on `track`.
        @discardableResult
        mutating func add(
            take: Int, arm: Int, segment: Int = 1, frames: Int = length, first: Int? = nil, uid: String,
            on track: TrackID, layout: ChannelLayout = .mono
        ) throws -> ClipID {
            let id = "take\(take)-\(arm)-\(segment)"
            let first = first ?? (segment - 1) * frames
            let nanos = UInt64(first) * 1_000_000_000 / 48_000
            try session.addCapture(
                Capture(
                    id: CaptureID(id), deviceUID: uid, deviceName: uid, hostTimeNanos: Self.takeStart + nanos,
                    sampleTime: 0, nominalSampleRate: 48_000, measuredSampleRate: 48_000, latency: 0))
            try session.addFile(
                AudioFile(
                    id: FileID(id), path: "\(id).wav", layout: layout, length: Frames(frames), capture: CaptureID(id)))
            let start = Frames((take - 1) * 10 * Self.length + first)
            try session.place(
                Clip(id: ClipID(id), file: FileID(id), start: start, offset: 0, length: Frames(frames)), on: track)
            return ClipID(id)
        }

        /// A take 1 mic clip and a take 1 call clip from the tap.
        static func call() throws -> Fixture {
            var fixture = try Fixture()
            try fixture.add(take: 1, arm: 1, uid: "usb", on: "mic")
            try fixture.add(take: 1, arm: 2, uid: tap, on: "call")
            return fixture
        }

        func resolve(_ track: TrackID? = nil) throws(ClipRenderError) -> DebleedReference {
            try DebleedReference.resolve(session, map: map, clips: ["take1-1-1"], track: track)
        }
    }

    static func refusal(_ body: () throws(ClipRenderError) -> DebleedReference) -> DebleedRefusal? {
        do throws(ClipRenderError) {
            _ = try body()
            return nil
        } catch {
            if case .debleed(let refusal) = error { return refusal }
            Issue.record("not a debleed refusal: \(error)")
            return nil
        }
    }

    @Test func oneAppTrackIsTheReference() throws {
        let fixture = try Fixture.call()

        let reference = try fixture.resolve()

        #expect(reference.track == "call")
        #expect(reference.files == [.init(id: "take1-2-1", origin: .init(take: 1, frame: 0), kind: .app)])
        #expect(
            Debleed(reference: reference.track, decibels: 10, files: reference.files.map(\.id))
                == Debleed(reference: "call", decibels: 10, files: ["take1-2-1"]))
    }

    @Test func ownTrackRefuses() throws {
        let fixture = try Fixture.call()

        #expect(
            Self.refusal { () throws(ClipRenderError) in try fixture.resolve("mic") } == .ownTrack(clip: "take1-1-1"))
        #expect(try fixture.resolve("call").track == "call")
    }

    @Test func noAppTrackRefuses() throws {
        var fixture = try Fixture(apps: [], devices: ["cohost"])
        try fixture.add(take: 1, arm: 1, uid: "usb", on: "mic")
        try fixture.add(take: 1, arm: 2, uid: "usb2", on: "cohost")

        #expect(Self.refusal { () throws(ClipRenderError) in try fixture.resolve() } == .noAppTrack)
        // U8: a device track that the request names is a reference, with the device lag range.
        #expect(try fixture.resolve("cohost").files.map(\.kind) == [.device])
    }

    @Test func micOnTheOnlyAppTrackFindsNoOtherAppTrack() throws {
        var fixture = try Fixture(apps: ["call"], devices: ["cohost"])
        try fixture.add(take: 1, arm: 1, uid: Fixture.tap, on: "call")
        try fixture.add(take: 1, arm: 2, uid: "usb2", on: "cohost")

        let refusal = Self.refusal { () throws(ClipRenderError) in
            try DebleedReference.resolve(fixture.session, map: fixture.map, clips: ["take1-1-1"], track: nil)
        }

        #expect(refusal == .noAppTrack)
    }

    @Test func twoAppTracksRefuse() throws {
        var fixture = try Fixture(apps: ["call", "call2"])
        try fixture.add(take: 1, arm: 1, uid: "usb", on: "mic")
        try fixture.add(take: 1, arm: 2, uid: Fixture.tap, on: "call")
        try fixture.add(take: 1, arm: 3, uid: Fixture.tap + "2", on: "call2")

        #expect(Self.refusal { () throws(ClipRenderError) in try fixture.resolve() } == .appTracks(["call", "call2"]))
        #expect(try fixture.resolve("call2").files.map(\.id) == ["take1-3-1"])
    }

    @Test func micWithoutAnchorRefuses() throws {
        var fixture = try Fixture.call()
        let anchored = try fixture.resolve()
        fixture.anchors[1] = nil

        #expect(Self.refusal { () throws(ClipRenderError) in try fixture.resolve() } == .noTakeTime(clip: "take1-1-1"))
        #expect(anchored.files.map(\.id) == ["take1-2-1"])
    }

    @Test func unreadableAnchorRefuses() throws {
        var fixture = try Fixture.call()
        fixture.anchors[1] = .failure(.readFailed(file: "take1.anchor", errno: EIO))

        #expect(Self.refusal { () throws(ClipRenderError) in try fixture.resolve() } == .noTakeTime(clip: "take1-1-1"))
    }

    @Test func importedMicRefuses() throws {
        var fixture = try Fixture.call()
        try fixture.session.addFile(
            AudioFile(id: "import", path: "import.wav", layout: .mono, length: Frames(Fixture.length)))
        try fixture.session.place(
            Clip(id: "import", file: "import", start: 9_000_000, offset: 0, length: Frames(Fixture.length)), on: "mic")

        let refusal = Self.refusal { () throws(ClipRenderError) in
            try DebleedReference.resolve(fixture.session, map: fixture.map, clips: ["import"], track: nil)
        }

        #expect(refusal == .noTakeTime(clip: "import"))
    }

    @Test func referenceWithoutTheTakeRefuses() throws {
        var fixture = try Fixture()
        try fixture.add(take: 1, arm: 1, uid: "usb", on: "mic")
        try fixture.add(take: 2, arm: 2, uid: Fixture.tap, on: "call")

        #expect(Self.refusal { () throws(ClipRenderError) in try fixture.resolve() } == .noReferenceTake(take: 1))

        try fixture.add(take: 1, arm: 2, uid: Fixture.tap, on: "call")
        #expect(try fixture.resolve().files.map(\.id) == ["take1-2-1"])
    }

    @Test func placedSegmentFollowsItsTrack() throws {
        var fixture = try Fixture(devices: ["other"])
        try fixture.add(take: 1, arm: 1, uid: "usb", on: "mic")
        try fixture.add(take: 1, arm: 2, uid: Fixture.tap, on: "call")
        var placed = fixture
        try fixture.add(take: 1, arm: 2, segment: 2, uid: Fixture.tap, on: "other")
        try placed.add(take: 1, arm: 2, segment: 2, uid: Fixture.tap, on: "call")

        #expect(try fixture.resolve().files.map(\.id) == ["take1-2-1"])
        #expect(
            try placed.resolve().files == [
                .init(id: "take1-2-1", origin: .init(take: 1, frame: 0), kind: .app),
                .init(id: "take1-2-2", origin: .init(take: 1, frame: Fixture.length), kind: .app),
            ])
    }

    @Test func renderedReferenceClipGivesItsRootFile() throws {
        var fixture = try Fixture(devices: ["mic2"])
        try fixture.add(take: 1, arm: 1, uid: "usb", on: "mic")
        try fixture.add(take: 1, arm: 2, uid: Fixture.tap, on: "mic2")
        let origin = RenderOrigin(
            source: "take1-2-1", offset: 4_800, treatment: Treatment(.noise(.standard)), addedGain: .zero)
        try fixture.session.addFile(
            AudioFile(id: "call NR", path: "call NR.wav", layout: .mono, length: 48_000, origin: origin))
        try fixture.session.place(Clip(id: "c", file: "call NR", start: 0, offset: 0, length: 48_000), on: "call")

        #expect(
            try fixture.resolve().files == [.init(id: "take1-2-1", origin: .init(take: 1, frame: 0), kind: .app)])
    }

    @Test func routeChangeKeepsCaptureKind() throws {
        var device = try Fixture()
        try device.add(take: 1, arm: 1, uid: "usb", on: "mic")
        try device.add(take: 1, arm: 2, uid: "usb2", on: "call")

        let kinds = try device.resolve().files.map(\.kind)

        #expect(kinds == [.device] && kinds.map(\.earliestMilliseconds) == [-50])
        #expect(try Fixture.call().resolve().files.map(\.kind.earliestMilliseconds) == [-10])
    }

    @Test func deviceLagOnOnePairRefusesRequest() throws {
        var fixture = try Fixture(apps: [], devices: ["cohost"])
        try fixture.add(take: 1, arm: 1, uid: "usb", on: "mic")
        try fixture.add(take: 1, arm: 2, uid: "usb2", on: "cohost")
        let reference = try fixture.resolve("cohost")
        let lead = BleedLag.Outcome.deviceLead(-144)

        #expect(throws: ClipRenderError.debleed(.deviceLead(track: "cohost"))) {
            try reference.check([.lag(144), lead])
        }
        #expect(throws: ClipRenderError.debleed(.deviceLead(track: "cohost"))) {
            try reference.check([lead, .noLag])
        }
        try reference.check([.lag(0), .lag(144), .noLag])
    }
}
