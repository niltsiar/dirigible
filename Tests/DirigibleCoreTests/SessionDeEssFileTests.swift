import Foundation
import Testing

@testable import DirigibleCore

/// The `<deess>` element of a track (decision 0086, criterion C9): each field saves and reads back,
/// `off` writes no element (0024 P6), each bad value is refused with its attribute, and the origin
/// `<deess>` of a rendered file (0064 D7) stays apart from the track de-ess.
struct SessionDeEssFileTests: EditedTrackEffectFile {
    let files = SessionFileTests()

    static var effect: WritableKeyPath<Track, TrackDeEss> { \.deess }
    static var sample: TrackDeEss { get throws { try deess(6_000, 10) } }

    static func deess(_ hertz: Int, _ decibels: Int, bypassed: Bool = false) throws -> TrackDeEss {
        let value: DeEss = try #require(DeEss(hertz: hertz, decibels: decibels))
        return TrackDeEss(value, isBypassed: bypassed)
    }

    /// C9 a: 6,000 Hz and 10 dB on "t1", 7,250 Hz and 40 dB bypassed on "t2", and `off` on "t3" save
    /// and read back equal. Only "t1" and "t2" write an element, and `bypassed` is only on "t2".
    @Test func eachFieldSavesAndReadsBack() throws {
        var session = try files.fullSession()
        try session.addTrack("t3", name: "Music", layout: .mono)
        let standard = try Self.deess(6_000, 10)
        let bypassed = try Self.deess(7_250, 40, bypassed: true)
        session = Self.with(standard, Self.with(bypassed, session, tracks: ["t2"]), tracks: ["t1"])

        try session.write(to: files.package)
        let read = try Session(contentsOf: files.package)

        let equal = read == session
        #expect(equal, "the read session equals the saved session")
        #expect(read.track("t1")?.deess == standard && read.track("t2")?.deess == bypassed)
        #expect(read.track("t3")?.deess == .off)
        let saved = try String(contentsOf: files.sessionXML, encoding: .utf8)
        #expect(saved.contains(#"<deess hz="6000" decibels="10">"#), "\(saved)")
        #expect(saved.contains(#"<deess hz="7250" decibels="40" bypassed="true">"#), "\(saved)")
        #expect(saved.components(separatedBy: "<deess ").count == 3, "\(saved)")
        #expect(deessSessionVersion == 26 && saved.contains(#"version="26""#), "\(saved)")
    }

    /// C9 a and 0024 P6: `off` writes no element and the version of the other data, also after the
    /// last de-ess goes off, with the same bytes as before.
    @Test func offWritesNoElementAndTheOldVersion() throws {
        var session = try files.fullSession()
        try session.setRole(.dialogue, tracks: ["t1"])
        session = Self.with(TrackDeEss(nil, isBypassed: true), session, tracks: ["t2"])
        let before = try session.checkedData()
        #expect(!Self.written(before).contains("<deess"), "P6: off writes no element, also with a bypass")
        #expect(session.fileVersion == 11 && Self.written(before).contains(#"version="11""#))

        session = Self.with(try Self.deess(6_000, 10), session, tracks: ["t1", "t2"])
        #expect(session.fileVersion == deessSessionVersion, "two tracks with a de-ess")
        session = Self.with(.off, session, tracks: ["t1"])
        #expect(session.fileVersion == deessSessionVersion, "one track keeps its de-ess")
        session = Self.with(.off, session, tracks: ["t2"])

        let after = try session.checkedData()
        #expect(session.fileVersion == 11 && after == before, "the last de-ess goes off")
    }

    /// C9 b: a rendered file with an origin `<deess>` reads as before at versions 14 and 25, its track
    /// has `off`, and a save keeps the origin element and the file version. Beside a track de-ess, the
    /// origin keeps its own value.
    @Test func anOriginDeEssStaysApartFromTheTrackDeEss() throws {
        var session = try files.renderedBeforeSource(try files.allRepairs())
        try session.addTrack("t", name: "Host", layout: .mono)
        try session.place(Clip(id: "c", file: "a NR", start: 0, offset: 0, length: 300_000), on: "t")
        let data = try session.checkedData()
        let text = Self.written(data)
        #expect(text.contains(#"version="14""#) && text.contains(#"<deess hz="7250" decibels="17">"#), "\(text)")

        for version in ["14", "25"] {
            let old = text.replacingOccurrences(of: #"version="14""#, with: #"version="\#(version)""#)
            let read = try Session(xml: Data(old.utf8))
            let equal = read == session
            #expect(equal && read.track("t")?.deess == .off, "version \(version)")
            #expect(read.files["a NR"]?.origin?.treatment == (try files.allRepairs()), "version \(version)")
            #expect(try read.checkedData() == data, "version \(version): the save keeps the origin and version 14")
        }

        let deess = try Self.deess(3_000, 5, bypassed: true)
        let tracked = Self.with(deess, session, tracks: ["t"])
        let read = try Session(xml: try tracked.checkedData())
        #expect(read == tracked && read.track("t")?.deess == deess)
        #expect(read.files["a NR"]?.origin?.treatment == (try files.allRepairs()))
    }

    /// C9 a, seeded: random de-ess values, bypasses, and `off` on five tracks save and read back equal,
    /// at `deessSessionVersion` when a track has a de-ess and at the version of the other data else.
    @Test(arguments: [UInt64(20_261_216)]) func randomDeEssesReadBackEqual(seed: UInt64) throws {
        var random = SplitMix(seed: seed)
        var withAny = 0
        for _ in 0..<40 {
            var session = Session(sampleRate: 48_000)
            for index in 0..<5 {
                let id = TrackID("t\(index)")
                try session.addTrack(id, name: "Track \(index)", layout: .mono)
                guard Bool.random(using: &random) else { continue }
                let deess = try Self.deess(
                    Int.random(in: 2_000...16_000, using: &random), Int.random(in: 1...40, using: &random),
                    bypassed: Bool.random(using: &random))
                session = Self.with(deess, session, tracks: [id])
            }
            let hasDeEss = session.tracks.contains { $0.deess != .off }
            if hasDeEss { withAny += 1 }
            let data = try session.checkedData()
            #expect(try Session(xml: data) == session, "seed \(seed)")
            let version = hasDeEss ? 26 : 1
            #expect(Self.written(data).contains(#"version="\#(version)""#), "seed \(seed)")
        }
        #expect(withAny > 0 && withAny < 40, "the cases hold both forms")
    }
}
