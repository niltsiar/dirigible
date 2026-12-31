import Foundation
import Testing

@testable import DirigibleCore

/// The clips of a reading beside the clips of the tracks (decision 0090).
struct PassageTests {
    /// The mono clips "c" (0 to 10 000) and "x" (20 000 to 22 000) on "t" and "o" (0 to 4 000) on "u", and the
    /// stereo clip "s" on "v". A reading holds "c@4000", the ID of the right part of a cut of "c" at 4 000, and
    /// "s L", the ID of the left clip of a split of "s".
    static func session() throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 100_000))
        try session.addFile(AudioFile(id: "g", path: "g.wav", layout: .stereo, length: 100_000))
        try session.addTrack("t", name: "Host", layout: .mono)
        try session.addTrack("u", name: "Guest", layout: .mono)
        try session.addTrack("v", name: "Music", layout: .stereo)
        try session.place(Clip(id: "c", file: "f", start: 0, offset: 0, length: 10_000), on: "t")
        try session.place(Clip(id: "x", file: "f", start: 20_000, offset: 0, length: 2_000), on: "t")
        try session.place(Clip(id: "o", file: "f", start: 0, offset: 0, length: 4_000), on: "u")
        try session.place(Clip(id: "s", file: "g", start: 0, offset: 0, length: 10_000), on: "v")
        let stored = [
            Clip(id: "c@4000", file: "f", start: 0, offset: 0, length: 10),
            Clip(id: "s L", file: "f", start: 10, offset: 0, length: 10),
        ]
        session.passages = [
            try Passage(
                id: "take-1-1", layout: .mono, playing: 1, readings: [Reading(number: 1, length: 20, clips: stored)],
                files: session.files)
        ]
        return session
    }

    /// Control: `clipIDs` holds the stored IDs too, and the read throws `.duplicateID("n1")`.
    @Test func aReadingWithAnIDOfATrackClipReads() throws {
        let read = try Session(xml: try SessionFileTests.passageSession().checkedData())
        #expect(read.clip("n1")?.clip.start == 95_500)
        #expect(read.passages.first?.readings.last?.clips.map(\.id) == ["n1"])
    }

    /// Each edit that makes a clip ID.
    enum Maker: CaseIterable {
        case place, clear, split, splitClips, paste, replace, nudge, rippleDelete, rippleInsert, rippleTrim, drift
        case splitStereo
    }

    /// Without the stored IDs, each edit gives the first ID, "c@4000" or "s L".
    @Test(arguments: Maker.allCases) func aNewClipIDAvoidsTheStoredIDs(maker: Maker) throws {
        var session = try Self.session()
        var (stored, new): (ClipID, ClipID) = ("c@4000", "c@4000-2")
        switch maker {
        case .place: try session.place(Clip(id: "y", file: "f", start: 2_000, offset: 0, length: 2_000), on: "t")
        case .clear: try session.clear(2_000..<4_000, on: ["t"])
        case .split: try session.split("c", at: 4_000)
        case .splitClips: _ = try session.splitClips(at: [4_000], on: ["t"])
        case .paste: try session.paste(try session.excerpt(of: ["c"]), at: 4_000, on: ["t"])
        case .replace:
            _ = try session.replace(2_000..<4_000, with: try session.excerpt(of: ["x"]), on: ["t"])
        case .nudge: try session.nudge(["x"], by: -18_000)
        case .rippleDelete: try session.rippleDelete(2_000..<4_000, on: ["t"], naming: [])
        case .rippleInsert: try session.rippleInsert(1_000, at: 4_000, on: ["t"], naming: [])
        case .rippleTrim: try session.rippleTrim("o", edge: .end, by: -2_000, on: ["t"], naming: [])
        case .drift:
            let lines = try #require(DriftLines(slope: 0, lags: [0, 0], cuts: [4_000]))
            let files = ["f a", "f b"].map { DriftFile(stem: $0, length: 100_000, gain: .zero) }
            try session.correctDrift("c", lines: lines, files: files)
        case .splitStereo:
            let pairs = try session.clipRuns(of: ["s"]).map { MonoPair(run: $0, leftStem: "g L", rightStem: "g R") }
            _ = try session.splitStereo(pairs, names: ("L", "R"))
            (stored, new) = ("s L", "s L 2")
        }
        #expect(session.clip(stored) == nil && session.clip(new) != nil, "\(session.clipIDs)")
    }

    /// Control: `clipIDs` holds the stored IDs too, and each call returns with no clip.
    @Test func aRideEditOfAStoredClipIsRefused() throws {
        var session = try Self.session()
        #expect(throws: SessionError.unknownClip("c@4000")) { try session.rideGroups(["c@4000"]) }
        #expect(throws: SessionError.unknownClip("c@4000")) { try session.removeRides(["c@4000"], in: nil, ramp: 0) }
    }
}
