import DirigibleCore
import Foundation
import Testing

/// `info` and `info --json` give the range of a pending take.
extension SessionViewTests {
    @Test func theRangeOfATake() async throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.setRecording(
            Recording(
                take: 4, playheadFrame: 96_000, takeStartHostTimeNanos: 5, armedTracks: ["t1"], isPreRoll: true,
                range: Recording.Range(end: 192_000, length: .free)))
        let package = try TemporaryPackage(session)

        let text = try await dirigible("info", package.path).stdout
        let json = try await dirigible("info", "--json", package.path).stdout

        let line = "recording take 4 at 96000 host time 5 armed t1 pre-roll range end 192000 free\n"
        #expect(text.contains(line), "\(text)")
        let view = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let recording = try #require(view["recording"] as? NSDictionary)
        #expect(recording["rangeEnd"] as? Int == 192_000 && recording["rangeLength"] as? String == "free")
    }
}
