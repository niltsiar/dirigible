import DirigibleAudio
import DirigibleCore
import Testing

@testable import DirigibleApp
@testable import DirigibleTimeline

/// The zoom, follow, and playhead rules of decision 0017 (timeline-view criteria 13 to 15): the
/// zoom and follow tables in the run design, with literal frames. The view is 1440 pt wide at
/// 512 frames per point (737,280 visible frames) unless a test says otherwise.
struct ViewportTests {
    static let twoHours = Frames(48_000 * 7200)

    @Test func zoomInHalvesAndZoomOutDoublesAtTheAnchor() {
        let limits = TimelineScale.limits(end: Self.twoHours, rate: 48_000, width: 1440)
        let scale = TimelineScale(framesPerPoint: 512)

        let zoomedIn = scale.zoomed(by: 0.5, anchor: 1_000_000, at: 400, limits: limits)
        let zoomedOut = scale.zoomed(by: 2, anchor: 1_000_000, at: 400, limits: limits)

        #expect(zoomedIn.scale.framesPerPoint == 256 && zoomedIn.origin == 897_600)
        #expect(zoomedOut.scale.framesPerPoint == 1024 && zoomedOut.origin == 590_400)
        // The origin never goes before 0.
        #expect(scale.zoomed(by: 2, anchor: 100_000, at: 400, limits: limits).origin == 0)
    }
}

/// The record-over warning (criterion 19): 8 tracks, each with the clips of `clips` (by default one
/// clip at 0 ..< 1,000,000), 5 lanes in view, and the frames 0 ..< 737,280 in view.
struct RecordOverTests {
    static func session(clips: [Range<Frames>] = [0..<1_000_000]) throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 1_000_000))
        for n in 1...8 {
            try session.addTrack(TrackID("t\(n)"), name: "T\(n)", layout: .mono)
            for (i, range) in clips.enumerated() {
                let clip = Clip(
                    id: ClipID("c\(n)-\(i)"), file: "f", start: range.lowerBound, offset: 0,
                    length: range.upperBound - range.lowerBound)
                try session.place(clip, on: TrackID("t\(n)"))
            }
        }
        return session
    }

    static let visible = TimelineVisible(frames: 0..<737_280, lanes: 0..<5)

    static func warning(_ armed: Set<TrackID>, _ playhead: Frames, clips: [Range<Frames>] = [0..<1_000_000]) throws
        -> RecordOverWarning
    {
        recordOverHidden(session: try session(clips: clips), armed: armed, playhead: playhead, visible: visible)
    }

    static func warns(_ armed: Set<TrackID>, _ playhead: Frames, clips: [Range<Frames>] = [0..<1_000_000]) throws
        -> Bool
    {
        try !warning(armed, playhead, clips: clips).isEmpty
    }

    @Test func aClipAfterThePlayheadOutOfViewWarns() throws {
        #expect(
            try Self.warns(["t2"], 100_000, clips: [800_000..<1_000_000]),
            "a clip that starts after the visible frames warns")
        #expect(
            try Self.warns(["t2"], 100_000, clips: [0..<50_000, 800_000..<1_000_000]),
            "a clip that ends before the playhead does not count")
    }
}
