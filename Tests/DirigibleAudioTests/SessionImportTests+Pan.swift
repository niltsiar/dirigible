import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C9 of run track-pan (decision 0085 D7): the import keeps the layout of each track, so it copies
/// the pan; a paste of the same clips into another package copies the clips, not the pan.
extension SessionImportTests {
    @Test func importCopiesThePanAndAPasteCopiesNone() throws {
        let source = try Self.package("Guest")
        try source.addFile("f1", channels: [sine(seconds: 1, rate: 48_000)])
        try source.addTrack("t1", clip: "A", file: "f1", start: 0, offset: 0, length: 48_000)
        try source.addTrack("t2", clip: "B", file: "f1", start: 0, offset: 0, length: 24_000)
        let pan = try TrackPan(-30)
        try source.session.setPan(pan, track: "t1")
        try source.session.write(to: source.url)
        let excerpt = try source.session.excerpt(of: 0..<48_000, on: ["t1", "t2"])

        let imported = try run(source.url)
        let pasted = try pasteClipboard(
            Clipboard(excerpt, package: source.url, origin: PackageID(lockFileOf: source.url)), from: source.url,
            into: target.session, in: target.url, identity: PackageID(lockFileOf: target.url), mode: .over(at: 0),
            on: .unselected, freeBytes: { .max })

        #expect(imported.tracks.map { imported.session.track($0)?.pan } == [pan, .center], "C9: import")
        #expect(pasted.tracks.map { pasted.session.track($0)?.pan } == [.center, .center], "C9: a paste")
    }
}
