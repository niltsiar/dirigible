import DirigibleCore
import Testing

@testable import DirigibleAudio

/// The forms of a tag that the reader takes, and those that it refuses.
extension ID3FileTagTests {
    /// The frames that the reader gives, as `Raw`.
    static func readFrames(_ tag: [UInt8]) throws -> [Raw] {
        try read(tag).frames.map { Raw(id: $0.id, body: $0.body, flags: $0.flags) }
    }

    @Test func anUnsynchronisedTagReads() throws {
        let frame = Raw(id: "PRIV", body: [0xFF, 0xE0, 0xFF, 0x00, 0x01])
        // The writer of the file puts a zero after each FF.
        let stored: [UInt8] = [0xFF, 0, 0xE0, 0xFF, 0, 0, 0x01]
        // v2.3: the flag of the header covers the tag, and the frame size is that of the data.
        let v3 = Self.tag(Array("PRIV".utf8) + [0, 0, 0, 5, 0, 0] + stored, flags: 0x80)
        #expect(try Self.readFrames(v3) == [frame])
        #expect(try Self.read(v3).audioStart == v3.count)

        let marked = Raw(id: "PRIV", body: stored, flags: [0, 2])
        let v4 = Self.tag(Self.bytes(marked, version: 4), version: 4, flags: 0x80)
        #expect(try Self.readFrames(v4) == [marked], "v2.4 with the frame flag")
        let headerOnly = Self.tag(Self.bytes(Raw(id: "PRIV", body: stored), version: 4), version: 4, flags: 0x80)
        #expect(try Self.readFrames(headerOnly) == [marked], "v2.4 with only the header flag")
        for tag in [v3, v4, headerOnly] {
            let merged = try Self.frames(try Self.read(tag).merged(with: try Self.episode(title: "New"), artwork: nil))
            #expect(merged.frames.last == (merged.version == 3 ? frame : marked))
        }
    }

    @Test func anExtendedHeaderAFooterAndPaddingAreRead() throws {
        // The frames and the padding of a Hindenburg PRO 2 file.
        let frames = [Self.latin("TIT2", "Old"), Self.latin("TYER", "2026"), Self.latin("TENC", "Hindenburg PRO")]
        let v3 = frames.flatMap { Self.bytes($0) }
        let v4 = frames.flatMap { Self.bytes($0, version: 4) }
        let padding = [UInt8](repeating: 0, count: 65_000)
        let short: [UInt8] = [0, 0, 0, 6, 0, 0, 0, 0, 0, 0]
        let checksum: [UInt8] = [0, 0, 0, 10, 0x80, 0, 0, 0, 0, 9, 1, 2, 3, 4]
        let shortV4: [UInt8] = [0, 0, 0, 6, 1, 0]
        let checksumV4: [UInt8] = [0, 0, 0, 12, 1, 0x20, 5, 1, 2, 3, 4, 5]
        let tags: [(String, [UInt8])] = [
            ("padding", Self.tag(v3 + padding)),
            ("a v2.3 extended header", Self.tag(short + v3, flags: 0x40)),
            ("a v2.3 extended header with a checksum", Self.tag(checksum + v3 + padding, flags: 0x40)),
            ("a v2.4 extended header", Self.tag(shortV4 + v4, version: 4, flags: 0x40)),
            ("a v2.4 extended header with a checksum", Self.tag(checksumV4 + v4, version: 4, flags: 0x40)),
            ("a footer", Self.tag(v4, version: 4, flags: 0x10)),
        ]
        for (name, tag) in tags {
            #expect(try Self.readFrames(tag) == frames, "\(name)")
            #expect(try Self.read(tag).audioStart == tag.count, "\(name)")
        }
    }

    /// Each refused tag beside the same tag with a good value.
    @Test func theRefusedTags() throws {
        let frame = Self.bytes(Self.latin("TIT2", "Old"))
        let good = Self.tag(frame)
        /// `good` with other bytes at `offset`.
        func changed(_ offset: Int, _ bytes: [UInt8]) -> [UInt8] {
            Array(good[..<offset]) + bytes + Array(good[(offset + bytes.count)...])
        }
        let long = Raw(id: "PRIV", body: [UInt8](repeating: 7, count: 300))
        let cases: [(String, TagWriteError, bad: [UInt8], good: [UInt8])] = [
            ("version 2", .versionNotSupported(2), changed(3, [2]), good),
            ("version 5", .versionNotSupported(5), changed(3, [5]), good),
            ("an unknown header flag", .damagedTag, changed(5, [0x10]), changed(5, [0x20])),
            ("a size byte of 0x80", .damagedTag, changed(8, [0x80]), good),
            ("a tag of 200 MB", .damagedTag, changed(6, Self.size(200_000_000, base: 128)), good),
            ("a frame past the end", .damagedTag, changed(17, [5]), good),
            ("a bad frame ID", .damagedTag, changed(13, Array("t".utf8)), changed(13, Array("3".utf8))),
            ("a byte in the padding", .damagedTag, Self.tag(frame + [0, 0, 1]), Self.tag(frame + [0, 0, 0])),
            ("a second tag", .damagedTag, good + good, good),
            (
                "a v2.4 frame with a plain size", .damagedTag, Self.tag(Self.bytes(long, version: 3), version: 4),
                Self.tag(Self.bytes(long, version: 4), version: 4)
            ),
        ]
        for (name, error, bad, good) in cases {
            #expect(throws: error, "\(name)") { try Self.read(bad) }
            #expect(try Self.read(good).frames.count == 1, "\(name): the good tag")
        }
    }

    /// 2,000 changes of one to four bytes. Each tag gives an error, or a tag that reads again with the
    /// same kept frames.
    @Test func aChangedTagNeverCrashes() throws {
        var random = SeededGenerator(seed: 178)
        let old = [
            Self.latin("TIT2", "Old"), Self.owned, Self.latin("TENC", "Other App"), Self.latin("TCON", "Comedy"),
        ]
        let episode = try Self.episode(title: "New")
        var read = 0
        for _ in 0..<2_000 {
            var tag = Self.tag(of: old, version: Bool.random(using: &random) ? 3 : 4)
            for _ in 0..<Int.random(in: 1...4, using: &random) {
                tag[Int.random(in: 0..<tag.count, using: &random)] = UInt8.random(in: 0...255, using: &random)
            }
            let file: ID3FileTag
            do { file = try Self.read(tag) } catch is TagWriteError { continue }
            read += 1
            let again = try Self.read(try file.merged(with: episode, artwork: nil))
            let kept = file.frames.filter { $0.id != "TIT2" }
            #expect(again.version == file.version && again.frames.suffix(kept.count) == kept[...], "\(tag)")
        }
        #expect(read > 200, "\(read) of the changed tags read")
    }
}
