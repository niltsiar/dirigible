import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

extension MixReaderDeEssTests {
    /// C9 c: a version 25 session whose clip plays a rendered de-ess level (an origin `<deess>`,
    /// 0064 D7) reads with the track de-ess `off`, and `MixReader` renders the level file samples
    /// times the unit gains, bit for bit, as the session before the save renders them.
    @Test func anOldRenderedDeEssLevelPlaysItsFileSamples() throws {
        let package = try MixPackage()
        try package.addFile("s", channels: [ramp(frames: 60_000)])
        let origin = RenderOrigin(source: "s", offset: 0, treatment: Treatment(.deess(.standard)), addedGain: .zero)
        try package.addFile("s DE", channels: [ramp(frames: 60_000, channel: 1)], origin: origin)
        try package.addTrack("t1", clip: "A", file: "s DE", start: 1_000, offset: 2_000, length: 50_000)
        try package.session.write(to: package.url)
        let xml = package.url.appending(path: "session.xml")
        let saved = try String(contentsOf: xml, encoding: .utf8)
        try #require(saved.contains(#"version="14""#) && saved.contains(#"<deess hz="6000" decibels="10">"#))
        try Data(saved.replacingOccurrences(of: #"version="14""#, with: #"version="25""#).utf8).write(to: xml)

        let read = try Session(contentsOf: package.url)
        let mix = try package.mix(0..<60_000, session: read)

        #expect(read.track("t1")?.deess == .off, "an origin de-ess gives the track no de-ess")
        let level = ramp(frames: 60_000, channel: 1)
        let expected = [Float](repeating: 0, count: 1_000) + level[2_000..<52_000] + [Float](repeating: 0, count: 9_000)
        let (left, right) = (mix[0] == expected, mix[1] == expected)
        #expect(left && right, "the mix plays the level file samples")
        let same = try package.mix(0..<60_000) == mix
        #expect(same, "the read session renders the bits of the session before the save")
    }
}
