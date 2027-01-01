import Foundation
import Testing

@testable import DirigibleCore

/// The `preRoll` mark of a `<recording>` (decision 0024 P6 and P7): `preRollSessionVersion` while a
/// pre-roll take is in the session, and the version of before after it.
struct SessionVersionTests {
    let files = SessionFileTests()

    func withTake(_ session: Session, preRoll: Bool) throws -> Session {
        var session = session
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.setRecording(
            Recording(
                take: 2, playheadFrame: 96_000, takeStartHostTimeNanos: 13_018_583_333, armedTracks: ["t1"],
                isPreRoll: preRoll))
        return session
    }

    /// P31: a plain take and the session after the pre-roll take write the version of before, and
    /// no `preRoll` attribute.
    @Test func versionDropsAfterTheTake() throws {
        let repaired = try files.renderedBeforeSource(try files.allRepairs())
        for (base, before) in [(Session(sampleRate: 48_000), 1), (repaired, 14)] {
            var session = try withTake(base, preRoll: true)
            #expect(session.fileVersion == preRollSessionVersion)

            try session.setRecording(nil)
            let plain = try withTake(base, preRoll: false)

            for after in [session, plain] {
                let text = try after.xmlText()
                #expect(after.fileVersion == before)
                #expect(text.contains(#"version="\#(before)""#) && !text.contains("preRoll"), "\(text)")
            }
        }
    }

    /// A session writes the version of its other data after its last passage and its last link go.
    @Test func aSessionWithNoPassageKeepsItsVersion() throws {
        var session = try SessionFileTests.passageSession()
        #expect(session.fileVersion == passageSessionVersion)
        session.passages = []
        #expect(session.fileVersion == passageSessionVersion, "a link alone")

        try session.removeClips(["n1", "n2"])

        let text = try session.xmlText()
        #expect(session.fileVersion == 17)
        #expect(text.contains(#"version="17""#) && !text.contains("passage") && !text.contains(" at="), "\(text)")
    }

    /// C3: a session writes the version of its other data after a take over a range ends.
    @Test func aSessionWithNoRangeKeepsItsVersion() throws {
        var session = try SessionFileTests.passageSession()
        try session.setRecording(SessionFileTests.rangeTake(.fixed, armed: ["t"]))
        #expect(session.fileVersion == rangeSessionVersion)

        try session.setRecording(nil)

        let text = try session.xmlText()
        #expect(session.fileVersion == passageSessionVersion)
        #expect(text.contains(#"version="\#(passageSessionVersion)""#) && !text.contains("range"), "\(text)")
    }

    /// Each `package let <name>SessionVersion = <n>` of `SessionWriter.swift` has its own number, and
    /// `sessionVersion` names the largest, so two runs that take one number fail here. The number of
    /// a file version never changes, because files on disk have it.
    @Test func eachSessionVersionIsDistinctAndTheNewestIsTheLargest() throws {
        let frozen = [
            preRollSessionVersion, followSessionVersion, rideSessionVersion, matchSessionVersion, driftSessionVersion,
            presetSessionVersion, binSessionVersion, archiveSessionVersion, eqSessionVersion, compressorSessionVersion,
            panSessionVersion, deessSessionVersion, debleedSessionVersion, noiseGateSessionVersion,
            composerSessionVersion, passageSessionVersion, rangeSessionVersion,
        ]
        #expect(frozen == Array(15...31), "the number of a file version never changes")

        let writer = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/DirigibleCore/SessionWriter.swift")
        let text = try String(contentsOf: writer, encoding: .utf8)
        #expect(versionProblems(in: text).isEmpty, "\(versionProblems(in: text))")
        #expect(versionConstants(in: text).count >= 2)

        let shared = text + "\npackage let otherSessionVersion = \(sessionVersion)\n"
        #expect(!versionProblems(in: shared).isEmpty, "a second constant with the newest number")
        let oldest = try #require(versionConstants(in: text).min { $0.value < $1.value }?.key)
        let stale = text.replacing(#/package let sessionVersion = \w+/#, with: "package let sessionVersion = \(oldest)")
        #expect(!versionProblems(in: stale).isEmpty, "sessionVersion names a lower constant")
    }

    func versionConstants(in text: String) -> [String: Int] {
        var constants: [String: Int] = [:]
        for match in text.matches(of: #/package let (\w+SessionVersion) = (\d+)/#) {
            constants[String(match.1), default: 0] = Int(match.2) ?? -1
        }
        return constants
    }

    func versionProblems(in text: String) -> [String] {
        let constants = versionConstants(in: text)
        var problems: [String] = []
        let numbers = constants.values.sorted()
        if Set(numbers).count != numbers.count { problems.append("two constants share a number: \(constants)") }
        let newest = text.firstMatch(of: #/package let sessionVersion = (\w+)/#).map { String($0.1) }
        if newest.flatMap({ constants[$0] }) != numbers.last {
            problems.append("sessionVersion is \(newest ?? "missing"), not the largest of \(constants)")
        }
        return problems
    }

    /// From 12 on, `fileVersion` is the largest version of the present features. A
    /// repair origin (14), a pre-roll take, a follow track, a ride point, a voice match, a drift
    /// link, a track EQ, a track compressor, a track pan, a track de-ess, a track noise gate, a composer, a
    /// passage, and a take over a range, alone and together, write the larger constant and read back equal.
    @Test func fileVersionIsTheMaxOfThePresentFeatures() throws {
        let repaired = try files.renderedBeforeSource(try files.allRepairs())
        var ridden = repaired
        try ridden.addTrack("r", name: "Ride", layout: .mono)
        try ridden.place(Clip(id: "R", file: "z", start: 0, offset: 0, length: 1_000), on: "r")
        try ridden.setRides(["R": envelope([(500, -1.5)])])
        var followed = repaired
        try followed.addTrack("f", name: "Bed", layout: .mono)
        try followed.setFollowTrack(true, tracks: ["f"])
        var riddenFollowed = ridden
        try riddenFollowed.setFollowTrack(true, tracks: ["r"])
        var matched = riddenFollowed
        try matched.setMatch(["r": VoiceMatchTests.match(VoiceMatchTests.flat)])
        let link = DriftOrigin(
            source: "z", offset: 0, ratio: try #require(DriftRatio(1 / (1 + 50e-6))), addedGain: .zero)
        let driftFile = AudioFile(id: "z drift", path: "z drift.wav", layout: .mono, length: 999_000, drift: link)
        var drifted = repaired
        try drifted.addFile(driftFile)
        var matchedDrifted = matched
        try matchedDrifted.addFile(driftFile)
        let voice = TrackEQ.Preset.voice.eq
        let equalized = SessionEQFileTests.with(voice, matchedDrifted, tracks: ["r"])
        let bypassed = try SessionCompressorFileTests.compressor(20, bypassed: true)
        let compressed = SessionCompressorFileTests.with(bypassed, equalized, tracks: ["r"])
        let panned = try SessionPanFileTests.with(100, compressed, tracks: ["r"])
        let deess = try SessionDeEssFileTests.deess(16_000, 1, bypassed: true)
        let debleeded = try SessionFormatTests.debleeded()
        let gate = try SessionNoiseGateFileTests.gate(-20, 20, bypassed: true)
        var composed = SessionNoiseGateFileTests.with(gate, panned, tracks: ["r"])
        composed.setEpisode(try EpisodeSessionTests.fullEpisode())
        var passaged = try SessionFileTests.passageSession()
        passaged.setEpisode(try EpisodeSessionTests.fullEpisode())
        var ranged = passaged
        try ranged.setRecording(SessionFileTests.rangeTake(.free, armed: ["t"]))
        let cases: [(Session, Int)] = [
            (repaired, 14), (ridden, rideSessionVersion), (followed, followSessionVersion),
            (riddenFollowed, rideSessionVersion), (matched, matchSessionVersion),
            (drifted, driftSessionVersion), (matchedDrifted, driftSessionVersion),
            (SessionEQFileTests.with(voice, followed, tracks: ["f"]), eqSessionVersion),
            (equalized, eqSessionVersion),
            (SessionCompressorFileTests.with(bypassed, followed, tracks: ["f"]), compressorSessionVersion),
            (compressed, compressorSessionVersion),
            (try SessionPanFileTests.with(-1, followed, tracks: ["f"]), panSessionVersion),
            (panned, panSessionVersion),
            (SessionDeEssFileTests.with(deess, followed, tracks: ["f"]), deessSessionVersion),
            (SessionDeEssFileTests.with(deess, panned, tracks: ["r"]), deessSessionVersion),
            (SessionDeEssFileTests.with(deess, debleeded, tracks: ["t1"]), debleedSessionVersion),
            (SessionNoiseGateFileTests.with(gate, followed, tracks: ["f"]), noiseGateSessionVersion),
            (SessionNoiseGateFileTests.with(gate, panned, tracks: ["r"]), noiseGateSessionVersion),
            (SessionNoiseGateFileTests.with(gate, debleeded, tracks: ["t1"]), noiseGateSessionVersion),
            (composed, composerSessionVersion),
            (passaged, passageSessionVersion), (ranged, rangeSessionVersion),
            (try withTake(repaired, preRoll: true), preRollSessionVersion),
            (try withTake(followed, preRoll: true), followSessionVersion),
            (try withTake(ridden, preRoll: true), rideSessionVersion),
        ]
        for (session, version) in cases {
            #expect(session.fileVersion == version)
            #expect(try session.xmlText().contains(#"version="\#(version)""#))
            #expect(try Session(xml: try session.checkedData()) == session)
        }
    }
}
