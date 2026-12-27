import Foundation
import Testing

@testable import DirigibleCore

/// A file suite of one track effect: the helpers that set the effect and read the saved bytes.
protocol TrackEffectFile {
    associatedtype Effect
    static var effect: WritableKeyPath<Track, Effect> { get }
}

extension TrackEffectFile {
    /// `session` with `value` on each track of `tracks`.
    static func with(_ value: Effect, _ session: Session, tracks: Set<TrackID>) -> Session {
        var session = session
        for index in session.tracks.indices where tracks.contains(session.tracks[index].id) {
            session.tracks[index][keyPath: effect] = value
        }
        return session
    }

    static func written(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }
}

/// A track effect suite that edits the saved text.
protocol EditedTrackEffectFile: TrackEffectFile {
    /// The value in the text that `edited` changes.
    static var sample: Effect { get throws }
}

extension EditedTrackEffectFile {
    /// The saved text of a session with `sample` on "t1", with `old` replaced by `new`.
    func edited(_ old: String, _ new: String) throws -> Data {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        let saved = Self.written(try Self.with(try Self.sample, session, tracks: ["t1"]).checkedData())
        let edited = saved.replacingOccurrences(of: old, with: new)
        #expect(edited != saved || old == new, "the saved text has no \(old)")
        return Data(edited.utf8)
    }
}

/// The `<eq>` element of a track (decision 0083 D6, criterion C2): each field saves and reads back,
/// a flat EQ writes no element (0024 P6), each bad value is refused with its attribute, and an
/// archived session with an EQ takes the EQ version.
struct SessionEQFileTests: EditedTrackEffectFile {
    let files = SessionFileTests()

    static var effect: WritableKeyPath<Track, TrackEQ> { \.eq }
    static var sample: TrackEQ { get throws { try example() } }

    /// The EQ of the C2 example: highPass 80, low "shelf 120 -3.0", mid "3000 2.0 1.40", and high
    /// "peak 8000 2.0 0.70".
    static func example() throws -> TrackEQ {
        try trackEQ(highPass: 80, low: (120, -30, nil), mid: (3_000, 20, 140), high: (8_000, 20, 70))
    }

    /// A random EQ in range, through the checked inits.
    static func randomEQ(using random: inout SplitMix) throws -> TrackEQ {
        func gain() throws -> TrackEQ.Gain {
            try #require(TrackEQ.Gain(tenths: Int.random(in: -120...120, using: &random)))
        }
        func q(_ range: ClosedRange<Int>) throws -> TrackEQ.Q {
            try #require(TrackEQ.Q(hundredths: Int.random(in: range, using: &random)))
        }
        func band(_ hertz: ClosedRange<Int>, q range: ClosedRange<Int>) throws -> TrackEQ.Band {
            let frequency = Int.random(in: hertz, using: &random)
            let level = try gain()
            if Bool.random(using: &random) { return TrackEQ.Band(hertz: frequency, gain: level, shape: .shelf) }
            return TrackEQ.Band(hertz: frequency, gain: level, shape: .peak(try q(range)))
        }
        var pass: TrackEQ.HighPass?
        if Bool.random(using: &random) { pass = TrackEQ.HighPass(hertz: Int.random(in: 40...400, using: &random)) }
        let low = try band(TrackEQ.lowHertz, q: 50...TrackEQ.lowPeakQLimit.hundredths)
        let midHertz = Int.random(in: TrackEQ.midHertz, using: &random)
        let mid = TrackEQ.Peak(hertz: midHertz, gain: try gain(), q: try q(50...300))
        let high = try band(TrackEQ.highHertz, q: 50...300)
        return try TrackEQ(highPass: pass, low: low, mid: mid, high: high, isBypassed: Bool.random(using: &random))
    }

    /// C2: the example EQ on "t1", an EQ of range ends that is bypassed on "t2", and the flat EQ on
    /// "t3" save and read back equal. Only "t1" and "t2" write an element, each with its values.
    @Test func eachFieldSavesAndReadsBack() throws {
        var session = try files.fullSession()
        try session.addTrack("t3", name: "Music", layout: .mono)
        let example = try Self.example()
        let ends = try trackEQ(
            low: (60, 120, 80), mid: (250, -120, 50), high: (16_000, -5, nil), bypassed: true)
        session = Self.with(example, Self.with(ends, session, tracks: ["t2"]), tracks: ["t1"])

        try session.write(to: files.package)
        let read = try Session(contentsOf: files.package)

        let equal = read == session
        #expect(equal, "the read session equals the saved session")
        #expect(read.track("t1")?.eq == example && read.track("t2")?.eq == ends)
        #expect(read.track("t3")?.eq == .flat)
        let saved = try String(contentsOf: files.sessionXML, encoding: .utf8)
        let first = #"<eq highPass="80" low="shelf 120 -3.0" mid="3000 2.0 1.40" high="peak 8000 2.0 0.70">"#
        let second = #"<eq low="peak 60 12.0 0.80" mid="250 -12.0 0.50" high="shelf 16000 -0.5" bypassed="true">"#
        #expect(saved.contains(first) && saved.contains(second), "\(saved)")
        #expect(saved.components(separatedBy: "<eq ").count == 3, "\(saved)")
        #expect(saved.contains(#"version="\#(eqSessionVersion)""#), "\(saved)")
    }

    /// C2 and 0024 P6: the flat EQ writes no element and the version of the other data, also after
    /// the last EQ goes back to flat, with the same bytes as before.
    @Test func aFlatEQWritesNoElementAndTheOldVersion() throws {
        var session = try files.fullSession()
        try session.setRole(.dialogue, tracks: ["t1"])
        let document = Self.written(session.xmlDocument().xmlData())
        #expect(!document.contains("<eq"), "P6: a flat EQ writes no element")
        let before = try session.checkedData()
        #expect(session.fileVersion == 11 && Self.written(before).contains(#"version="11""#))

        session = Self.with(TrackEQ.Preset.voice.eq, session, tracks: ["t1", "t2"])
        #expect(session.fileVersion == eqSessionVersion, "two tracks with an EQ")
        session = Self.with(.flat, session, tracks: ["t1"])
        #expect(session.fileVersion == eqSessionVersion, "one track keeps its EQ")
        session = Self.with(.flat, session, tracks: ["t2"])

        let after = try session.checkedData()
        #expect(session.fileVersion == 11 && after == before, "the last EQ goes back to flat")
    }

    /// C2 and 0072 State: an archived session with an EQ saves `eqSessionVersion` with
    /// `archive="flac"` and reads back equal. With the flat EQ it saves `archiveSessionVersion`.
    @Test func anArchivedSessionWithAnEQSavesVersion23() throws {
        var plain = try files.fullSession()
        plain.archive = .flac
        let session = Self.with(try Self.example(), plain, tracks: ["t1"])
        #expect(session.fileVersion == eqSessionVersion, "P7: an archived session with an EQ takes the EQ version")

        let data = try session.checkedData()
        let read = try Session(xml: data)

        let saved = Self.written(data)
        #expect(saved.contains(#"version="\#(eqSessionVersion)""#) && saved.contains(#"archive="flac""#), "\(saved)")
        let equal = read == session
        #expect(equal && read.archive == .flac, "the read session equals the archived session")
        let plainData = try plain.checkedData()
        #expect(plain.fileVersion == archiveSessionVersion)
        #expect(Self.written(plainData).contains(#"version="\#(archiveSessionVersion)""#))
    }

    /// C2: 100 pairs of random EQs in range, on a mono and a stereo track, save and read back equal.
    @Test func randomEQsSaveAndReadBack() throws {
        var random = SplitMix(seed: 20_261_212)
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.addTrack("t2", name: "Guest", layout: .stereo)
        for index in 0..<100 {
            let one = try Self.randomEQ(using: &random)
            let two = try Self.randomEQ(using: &random)
            session = Self.with(two, Self.with(one, session, tracks: ["t1"]), tracks: ["t2"])

            let read = try Session(xml: session.xmlDocument().xmlData(options: .nodePrettyPrint))

            let equal = read == session
            #expect(equal, "case \(index): the read session equals the saved session")
        }
    }
}
