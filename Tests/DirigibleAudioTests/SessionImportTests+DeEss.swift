import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C11 of run live-deess (decision 0086): the import copies the de-ess of each source track as it
/// is, and a paste of the same clips into another package does not. In a 22,050 Hz session a
/// 16,000 Hz de-ess is over the corner limit (9,922 Hz), so the de-ess-only track plays its plain
/// mix, not silence; near input: 9,922 Hz plays the de-ess. A bypassed de-ess stays bypassed.
extension SessionImportTests {
    @Test func importCopiesTheDeEssAndAPasteCopiesNone() throws {
        let rate = 22_050
        let (source, target) = (try Self.package("Guest", rate: rate), try Self.package("Host", rate: rate))
        let frames = 2 * rate
        let left = MixReaderDeEssTests.sibilant(frames, seed: 1, rate: rate)
        let right = MixReaderDeEssTests.sibilant(frames, seed: 2, rate: rate)
        try source.addFile("f1", channels: [left, right])
        for track: TrackID in ["t1", "t2", "t3"] {
            try source.addTrack(
                track, layout: .stereo, clip: ClipID("\(track)A"), file: "f1", start: 0, offset: 0,
                length: Frames(frames))
        }
        let (over, near) = (try MixReaderDeEssTests.deess(16_000, 40), try MixReaderDeEssTests.deess(9_922, 40))
        let value: DeEss = try #require(DeEss(hertz: 8_000, decibels: 25))
        let bypassed = TrackDeEss(value, isBypassed: true)
        try source.session.setDeEss(["t1": over, "t2": near, "t3": bypassed])
        try source.session.write(to: source.url)
        let excerpt = try source.session.excerpt(of: 0..<Frames(frames), on: ["t1", "t2", "t3"])

        let imported = try run(source.url, into: target)
        let pasted = try pasteClipboard(
            Clipboard(excerpt, package: source.url, origin: PackageID(lockFileOf: source.url)), from: source.url,
            into: self.target.session, in: self.target.url, identity: PackageID(lockFileOf: self.target.url),
            mode: .over(at: 0), on: .unselected, freeBytes: { .max })

        #expect(imported.tracks.map { imported.session.track($0)?.deess } == [over, near, bypassed], "C11: import")
        #expect(pasted.tracks.map { pasted.session.track($0)?.deess } == [.off, .off, .off], "C11: a paste")
        let range = Frames(0)..<Frames(frames)
        func mix(_ deesses: [TrackDeEss]) throws -> [[Float]] {
            var session = imported.session
            try session.setDeEss(Dictionary(uniqueKeysWithValues: zip(imported.tracks, deesses)))
            return try target.render(MixReader(package: target.url, session: session), range)
        }
        let (played, plain, nearOnly) = (try mix([over, .off]), try mix([.off, .off]), try mix([.off, near]))
        #expect(played == plain, "C11: a 16,000 Hz de-ess at 22,050 Hz plays the plain mix")
        #expect(played.allSatisfy { $0.allSatisfy(\.isFinite) && $0.contains { $0 != 0 } }, "C11: finite, not 0")
        #expect(nearOnly != plain, "C11: 9,922 Hz plays the de-ess")
    }
}
