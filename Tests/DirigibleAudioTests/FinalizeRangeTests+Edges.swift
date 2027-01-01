import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The join of a take over a range to the audio around it (decisions 0004 **Timing** and 0036).
extension FinalizeRangeTests {
    /// A session rate, the frames of the take file before the range and after it, and the crossfades at the edges.
    struct Edges: CustomTestStringConvertible {
        var rate = 48_000
        var before = 4_800
        var after = 4_800
        let start: Frames
        let end: Frames
        var testDescription: String { "\(rate) Hz, \(before) and \(after)" }
    }

    @Test(arguments: [
        Edges(start: 480, end: 480), Edges(rate: 44_100, start: 440, end: 440),
        Edges(before: 100, start: 200, end: 480), Edges(after: 100, start: 480, end: 200),
        Edges(before: 0, after: 0, start: 0, end: 0),
    ])
    func eachEdgeOfARangeTakeHasACrossfade(edges: Edges) throws {
        let fixture = try RangeTake(rate: edges.rate)
        let frames = edges.before + 96_000 + edges.after
        try fixture.segment(at: -edges.before, seconds: Double(frames) / Double(edges.rate))

        let lane = RangeTake.lane(try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session)

        #expect(lane.map(\.range) == [0..<96_000, 96_000..<192_000, 192_000..<480_000])
        #expect(lane.map(\.crossfades.start) == [0, edges.start, edges.end])
        #expect(lane.map(\.crossfades.end) == [edges.start, edges.end, 0])
    }

    /// A crossfade of 480 frames sounds 240 frames before the range and 240 after it.
    @Test func theAudioOutsideTheRangeDoesNotChange() throws {
        let fixture = try RangeTake(tracks: ["t1", "t2"])
        for arm in 1...2 { try fixture.segment(arm: arm, at: -4_800, seconds: 3) }
        let before = try fixture.package.read()
        let after = try finalizeTake(of: before, in: fixture.package.url).session

        for track in ["t1", "t2"] as [TrackID] {
            func render(_ session: Session) throws -> [Float] {
                let reader = MixReader(package: fixture.package.url, session: session, tracks: [track])
                return try MixPackage().render(reader, 0..<480_000)[0]
            }
            let (old, new) = (try render(before), try render(after))
            let changed = old.indices.filter { old[$0] != new[$0] }
            let (first, last) = (try #require(changed.first), try #require(changed.last))
            #expect(first >= 96_000 - 240, "\(track)")
            #expect(last < 192_000 + 240, "\(track)")
        }
    }

    enum Before: String, CaseIterable, CustomTestStringConvertible {
        case clip, gap, overTheLimit, noClip
        var testDescription: String { rawValue }
    }

    /// The old clip starts at 0. Its audio before the range is there, ends 1 s before it, or is not there.
    @Test(arguments: Before.allCases) func aNewClipGetsTheGainOfTheClipBeforeTheRange(before: Before) throws {
        let fixture = try RangeTake()
        let gain = try #require(Gain(dB: before == .overTheLimit ? 24 : -6))
        try fixture.edit { session in
            try session.setGains(["old-t1": gain])
            switch before {
            case .clip, .overTheLimit: break
            case .gap: try session.clear(48_000..<96_000, on: ["t1"])
            case .noClip: try session.clear(0..<96_000, on: ["t1"])
            }
        }
        try fixture.segment(at: 0, seconds: 3)

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        let expected: Double =
            switch before {
            case .clip, .gap: -6
            case .overTheLimit: 20
            case .noClip: 0
            }
        #expect(session.clip("take1-1-1")?.clip.gain.dB == expected)
    }

    enum OldFile: String, CaseIterable, CustomTestStringConvertible {
        case overFullScale, rendered, driftFixed, noRecord
        var testDescription: String { rawValue }
    }

    /// The clip before the range is at -6 dB plus the corrections of its files. The new take goes over full scale
    /// too, so its clip is at -6 dB plus its own correction.
    @Test(arguments: OldFile.allCases) func aCopiedGainLeavesOutTheCorrectionOfTheOldFile(old: OldFile) throws {
        let fixture = try RangeTake()
        let capture = fixture.package.capture
        try fixture.package.segment(take: 7, samples: [Float](repeating: 0.1, count: 4_800))
        if old != .noRecord {
            let record = FinalizeRecord(
                cafFrames: 4_800, sourceRate: 48_000, conversionGain: try #require(Gain(dB: 3)))
            try #require(Sidecar.append(record, toSidecarAt: capture.appending(path: "take7-1-1.sidecar")) == nil)
        }
        let added = try #require(Gain(dB: 2))
        let ratio = try #require(DriftRatio(1.0001))
        let gain: Double =
            switch old {
            case .overFullScale: -6 + 3
            case .rendered: -6 + 3 + 2
            case .driftFixed: -6 + 2
            case .noRecord: -6
            }
        try fixture.edit { session in
            try session.addCapture(
                Capture(
                    id: "take7-1-1", deviceUID: "usb-1", deviceName: "USB Mic", hostTimeNanos: takeStart, sampleTime: 0,
                    nominalSampleRate: 48_000, measuredSampleRate: 48_000, latency: 0))
            try session.addFile(
                AudioFile(
                    id: "take7-1-1", path: "take7-1-1.wav", layout: .mono, length: 90_000, capture: "take7-1-1"))
            try session.addFile(
                AudioFile(
                    id: "rendered", path: "rendered.wav", layout: .mono, length: 90_000,
                    origin: RenderOrigin(
                        source: "take7-1-1", offset: 0, treatment: Treatment(.noise(.standard)), addedGain: added)))
            try session.addFile(
                AudioFile(
                    id: "fixed", path: "fixed.wav", layout: .mono, length: 90_000,
                    drift: DriftOrigin(source: "old", offset: 0, ratio: ratio, addedGain: added)))
            let file: FileID =
                switch old {
                case .overFullScale, .noRecord: "take7-1-1"
                case .rendered: "rendered"
                case .driftFixed: "fixed"
                }
            try session.place(
                Clip(id: "before", file: file, start: 0, offset: 0, length: 90_000, gain: Gain(dB: gain)!), on: "t1")
            // The rest of the old clip before the range goes, so the clip "before" is the last one there.
            try session.clear(90_000..<96_000, on: ["t1"])
        }
        try fixture.segment(at: 0, seconds: 3, dBFS: 9)

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        let sidecar = try Sidecar.decode(Data(contentsOf: capture.appending(path: "take1-1-1.sidecar")))
        let own = try #require(sidecar?.finalized?.conversionGain.dB)
        #expect(abs(own - 9) < 0.01)
        let copied = try #require(session.clip("take1-1-1")?.clip.gain.dB)
        #expect(abs(copied - (-6 + own)) < 1e-9, "the gain is \(copied) dB")
    }
}
