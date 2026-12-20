import Foundation
import Testing

@testable import DirigibleCore

/// The `<noisegate>` element of a track (decision 0088 D8, criterion C9): each field saves and reads
/// back, `off` writes no element (0024 P6), and each bad value is refused with its attribute.
struct SessionNoiseGateFileTests {
    let files = SessionFileTests()

    static func gate(_ threshold: Int, _ range: Int, bypassed: Bool = false) throws -> TrackNoiseGate {
        let value: NoiseGate = try #require(NoiseGate(threshold: threshold, range: range))
        return TrackNoiseGate(value, isBypassed: bypassed)
    }

    /// `session` with `gate` on each track of `tracks`.
    static func with(_ gate: TrackNoiseGate, _ session: Session, tracks: Set<TrackID>) -> Session {
        var session = session
        for index in session.tracks.indices where tracks.contains(session.tracks[index].id) {
            session.tracks[index].noiseGate = gate
        }
        return session
    }

    static func written(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    /// The saved text of a session with -55 dBFS and 20 dB on "t1", with `old` replaced by `new`.
    func edited(_ old: String, _ new: String) throws -> Data {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        let saved = Self.written(try Self.with(try Self.gate(-55, 20), session, tracks: ["t1"]).checkedData())
        let edited = saved.replacingOccurrences(of: old, with: new)
        #expect(edited != saved || old == new, "the saved text has no \(old)")
        return Data(edited.utf8)
    }

    /// -55 dBFS and 20 dB on "t1", -80 dBFS and 1 dB bypassed on "t2", and `off` on "t3" save and read
    /// back equal. Only "t1" and "t2" write an element, and `bypassed` is only on "t2".
    @Test func eachFieldSavesAndReadsBack() throws {
        var session = try files.fullSession()
        try session.addTrack("t3", name: "Music", layout: .mono)
        let standard = try Self.gate(-55, 20)
        let bypassed = try Self.gate(-80, 1, bypassed: true)
        session = Self.with(standard, Self.with(bypassed, session, tracks: ["t2"]), tracks: ["t1"])

        try session.write(to: files.package)
        let read = try Session(contentsOf: files.package)

        let equal = read == session
        #expect(equal, "the read session equals the saved session")
        #expect(read.track("t1")?.noiseGate == standard && read.track("t2")?.noiseGate == bypassed)
        #expect(read.track("t3")?.noiseGate == .off)
        let saved = try String(contentsOf: files.sessionXML, encoding: .utf8)
        #expect(saved.contains(#"<noisegate threshold="-55" range="20">"#), "\(saved)")
        #expect(saved.contains(#"<noisegate threshold="-80" range="1" bypassed="true">"#), "\(saved)")
        #expect(saved.components(separatedBy: "<noisegate ").count == 3, "\(saved)")
        #expect(noiseGateSessionVersion == 28 && saved.contains(#"version="28""#), "\(saved)")
    }

    /// `<noisegate>` follows `<deess>`, else `<eq>`, else `<match>`, else `<route>`, and comes before
    /// `<compressor>` and the clips.
    @Test func theElementFollowsTheDeEssAndPrecedesTheCompressor() throws {
        var session = try files.fullSession()
        try session.addTrack("t3", name: "Guest app", layout: .mono)
        try session.setRoute(.app(bundleID: "us.zoom.xos"), track: "t3")
        try session.addTrack("t4", name: "Music", layout: .mono)
        let match = try VoiceMatchTests.match(VoiceMatchTests.flat)
        try session.setMatch(["t1": match, "t2": match])
        session = SessionEQFileTests.with(try SessionEQFileTests.example(), session, tracks: ["t1", "t4"])
        session = SessionDeEssFileTests.with(try SessionDeEssFileTests.deess(5_000, 12), session, tracks: ["t1"])
        let compressor = try SessionCompressorFileTests.compressor(40)
        session = SessionCompressorFileTests.with(compressor, session, tracks: ["t1", "t2", "t3", "t4"])
        session = Self.with(try Self.gate(-50, 12), session, tracks: ["t1", "t2", "t3", "t4"])

        let saved = Self.written(try session.checkedData())

        let gates = saved.ranges(of: "<noisegate ").map(\.lowerBound)
        try #require(gates.count == 4, "\(saved)")
        let compressors = saved.ranges(of: "<compressor ").map(\.lowerBound)
        try #require(compressors.count == 4, "\(saved)")
        let matches = saved.ranges(of: "<match ").map(\.lowerBound)
        try #require(matches.count == 2, "\(saved)")
        let eqs = saved.ranges(of: "<eq ").map(\.lowerBound)
        try #require(eqs.count == 2, "\(saved)")
        func at(_ part: String) -> String.Index { saved.range(of: part)?.lowerBound ?? saved.endIndex }
        let order = [
            at(#"<route device="usb-1""#), matches[0], eqs[0], at("<deess "), gates[0], compressors[0],
            at(#"<clip id="c1""#),
            at(#"<route device="usb-2""#), matches[1], gates[1], compressors[1], at(#"<clip id="c3""#),
            at(#"<route app="us.zoom.xos""#), gates[2], compressors[2],
            at(#"<track id="t4""#), eqs[1], gates[3], compressors[3],
        ]
        #expect(order == order.sorted(), "\(saved)")
        #expect(try Session(xml: Data(saved.utf8)) == session)
    }

    /// 0024 P6: `off` writes no element and the version of the other data, also after the last noise
    /// gate goes off, with the same bytes as before. A bypassed noise gate keeps its version.
    @Test func offWritesNoElementAndTheOldVersion() throws {
        var session = try files.fullSession()
        try session.setRole(.dialogue, tracks: ["t1"])
        session = Self.with(TrackNoiseGate(nil, isBypassed: true), session, tracks: ["t2"])
        let before = try session.checkedData()
        #expect(!Self.written(before).contains("<noisegate"), "P6: off writes no element, also with a bypass")
        #expect(session.fileVersion == 11 && Self.written(before).contains(#"version="11""#))

        session = Self.with(try Self.gate(-55, 20), session, tracks: ["t1", "t2"])
        #expect(session.fileVersion == noiseGateSessionVersion, "two tracks with a noise gate")
        session = Self.with(.off, session, tracks: ["t1"])
        #expect(session.fileVersion == noiseGateSessionVersion, "one track keeps its noise gate")
        session = Self.with(try Self.gate(-55, 20, bypassed: true), session, tracks: ["t2"])
        #expect(session.fileVersion == noiseGateSessionVersion, "a bypassed noise gate keeps its value")
        session = Self.with(.off, session, tracks: ["t2"])

        let after = try session.checkedData()
        #expect(session.fileVersion == 11 && after == before, "the last noise gate goes off")
    }

    /// Each bad value of record 0088 D8 is refused with its attribute, and its near value reads.
    @Test func eachRefusalNamesItsAttribute() throws {
        let invalid = { (attribute: String) in
            SessionFileError.invalidValue(element: "noisegate", attribute: attribute)
        }
        let value = #"threshold="-55" range="20""#
        let threshold = { (text: String) in #"threshold="\#(text)" range="20""# }
        let range = { (text: String) in #"threshold="-55" range="\#(text)""# }
        let cases: [(bad: String, good: String, error: SessionFileError)] = [
            (threshold("-81"), threshold("-80"), invalid("threshold")),
            (threshold("-19"), threshold("-20"), invalid("threshold")),
            (threshold("-55.0"), value, invalid("threshold")),
            (threshold("abc"), value, invalid("threshold")),
            (threshold(""), value, invalid("threshold")),
            (threshold("-"), value, invalid("threshold")),
            (threshold(" -55"), value, invalid("threshold")),
            (threshold("--55"), value, invalid("threshold")),
            (threshold("55"), value, invalid("threshold")),
            (threshold("-99999999999999999999"), threshold("-79"), invalid("threshold")),
            (range("0"), range("1"), invalid("range")),
            (range("21"), range("20"), invalid("range")),
            (range("20.0"), value, invalid("range")),
            (range("abc"), value, invalid("range")),
            (range("+20"), value, invalid("range")),
            (range("-20"), value, invalid("range")),
            (#"range="20""#, value, SessionFileError.missingAttribute(element: "noisegate", attribute: "threshold")),
            (#"threshold="-55""#, value, SessionFileError.missingAttribute(element: "noisegate", attribute: "range")),
            (value + #" bypassed="yes""#, value + #" bypassed="false""#, invalid("bypassed")),
            (value + #" bypassed="TRUE""#, value + #" bypassed="true""#, invalid("bypassed")),
        ]
        for (bad, good, error) in cases {
            #expect(throws: error, "\(bad)") { try Session(xml: try edited(value, bad)) }
            #expect(try Session(xml: try edited(value, good)).track("t1")?.noiseGate != .off, "\(good)")
        }
        let near: [(String, TrackNoiseGate)] = [
            (threshold("-80"), try Self.gate(-80, 20)), (threshold("-20"), try Self.gate(-20, 20)),
            (range("1"), try Self.gate(-55, 1)), (range("20"), try Self.gate(-55, 20)),
            (threshold("-055"), try Self.gate(-55, 20)),
            (value + #" bypassed="false""#, try Self.gate(-55, 20)),
            (value + #" bypassed="true""#, try Self.gate(-55, 20, bypassed: true)),
        ]
        for (text, gate) in near {
            #expect(try Session(xml: try edited(value, text)).track("t1")?.noiseGate == gate, "\(text)")
        }
    }

    /// A `<noisegate>` in a file of the version before `noiseGateSessionVersion` and two in a track are
    /// refused; the saved file with one `<noisegate>` reads.
    @Test func aNoiseGateBelowItsVersionOrTwiceIsRefused() throws {
        let version = #"version="\#(noiseGateSessionVersion)""#
        #expect(throws: SessionFileError.invalidValue(element: "noisegate", attribute: "version")) {
            try Session(xml: try edited(version, #"version="\#(noiseGateSessionVersion - 1)""#))
        }
        let second = #"</noisegate><noisegate threshold="-40" range="6"></noisegate>"#
        #expect(throws: SessionFileError.invalidValue(element: "noisegate", attribute: "count")) {
            try Session(xml: try edited("</noisegate>", second))
        }
        #expect(try Session(xml: try edited(version, version)).track("t1")?.noiseGate == (try Self.gate(-55, 20)))
    }

    /// Seeded: random noise gates, bypasses, and `off` on five tracks save and read back equal, at
    /// `noiseGateSessionVersion` when a track has a noise gate and at the version of the other data else.
    @Test(arguments: [UInt64(20_261_220)]) func randomNoiseGatesReadBackEqual(seed: UInt64) throws {
        var random = SplitMix(seed: seed)
        var withAny = 0
        for _ in 0..<40 {
            var session = Session(sampleRate: 48_000)
            let gated = Bool.random(using: &random)
            for index in 0..<5 {
                let id = TrackID("t\(index)")
                try session.addTrack(id, name: "Track \(index)", layout: .mono)
                guard gated, Bool.random(using: &random) else { continue }
                let gate = try Self.gate(
                    Int.random(in: NoiseGate.thresholds, using: &random),
                    Int.random(in: NoiseGate.ranges, using: &random),
                    bypassed: Bool.random(using: &random))
                session = Self.with(gate, session, tracks: [id])
            }
            let hasGate = session.tracks.contains { $0.noiseGate != .off }
            if hasGate { withAny += 1 }
            let data = try session.checkedData()
            #expect(try Session(xml: data) == session, "seed \(seed)")
            let version = hasGate ? 28 : 1
            #expect(Self.written(data).contains(#"version="\#(version)""#), "seed \(seed)")
        }
        #expect(withAny > 0 && withAny < 40, "the cases hold both forms")
    }
}
