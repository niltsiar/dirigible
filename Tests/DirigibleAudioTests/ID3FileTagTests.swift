import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The ID3 tag of a finished MP3, read and merged with an episode (run complete-tags, criteria C6, C8,
/// C10, C13). The tests write and read the tag bytes with their own code, not with `ID3Frame.bytes`.
/// The frame IDs, sizes, and encodings are those of an ffmpeg v2.4 and a Hindenburg v2.3 file.
struct ID3FileTagTests {
    /// A frame of a tag as its bytes say it.
    struct Raw: Equatable {
        var id: String
        var body: [UInt8]
        var flags: [UInt8] = [0, 0]
    }

    static func size(_ value: Int, base: Int) -> [UInt8] {
        [base * base * base, base * base, base, 1].map { UInt8(value / $0 % base) }
    }

    static func bytes(_ frame: Raw, version: UInt8 = 3) -> [UInt8] {
        Array(frame.id.utf8) + size(frame.body.count, base: version == 4 ? 128 : 256) + frame.flags + frame.body
    }

    /// A tag with `body` after the header. A footer does not count in the size.
    static func tag(_ body: [UInt8], version: UInt8 = 3, flags: UInt8 = 0) -> [UInt8] {
        let head = [version, 0, flags] + size(body.count, base: 128)
        let footer = version == 4 && flags & 0x10 != 0 ? Array("3DI".utf8) + head : []
        return Array("ID3".utf8) + head + body + footer
    }

    static func tag(of frames: [Raw], version: UInt8 = 3) -> [UInt8] {
        tag(frames.flatMap { bytes($0, version: version) }, version: version)
    }

    /// Reads the tag at the start of a file with these bytes and 64 bytes of audio.
    static func read(_ tag: [UInt8]) throws -> ID3FileTag {
        let file = tag + [UInt8](repeating: 0xAA, count: 64)
        return try ID3FileTag(fileSize: file.count) { Array(file[$0..<($0 + $1)]) }
    }

    /// The version and the frames of a merged tag, which has no flags and no padding.
    static func frames(_ tag: [UInt8]) throws -> (version: UInt8, frames: [Raw]) {
        try #require(tag.count >= 10 && tag[..<3] == [0x49, 0x44, 0x33] && tag[5] == 0)
        let base = tag[3] == 4 ? 128 : 256
        let size: Int = tag[6..<10].reduce(0) { $0 * 128 + Int($1) }
        #expect(size == tag.count - 10, "the size of the tag")
        var (at, result) = (10, [Raw]())
        while at < tag.count {
            let end = at + 10 + tag[(at + 4)..<(at + 8)].reduce(0) { $0 * base + Int($1) }
            try #require(end <= tag.count, "a frame ends after the tag")
            let id = String(decoding: tag[at..<(at + 4)], as: UTF8.self)
            result.append(Raw(id: id, body: Array(tag[(at + 10)..<end]), flags: Array(tag[(at + 8)..<(at + 10)])))
            at = end
        }
        return (tag[3], result)
    }

    /// The frames of the file with `old` after a merge with `episode`.
    static func merge(
        _ old: [Raw], with episode: Episode, artwork: Data? = nil, version: UInt8 = 3
    ) throws -> [Raw] {
        let merged = try frames(try read(tag(of: old, version: version)).merged(with: episode, artwork: artwork))
        #expect(merged.version == version)
        return merged.frames
    }

    static func episode(title: String) throws -> Episode {
        var episode = Episode()
        episode.title = try EpisodeLine(title)
        return episode
    }

    /// Each field, with artwork.
    static func fullEpisode() throws -> Episode {
        var episode = try ID3TagTests.fullEpisode()
        episode.artwork = try ArtworkName("0B3C5B2E-6F1A-4D2B-9E57-1C8F2A9D4E60.png")
        return episode
    }

    static let artwork = Data("new cover".utf8)

    /// `text` in the ID3 encoding, with a byte order mark for encoding 1, and its terminator.
    static func text(_ text: String, _ encoding: UInt8) -> [UInt8] {
        guard encoding == 1 || encoding == 2 else { return Array(text.utf8) + [0] }
        var bytes: [UInt8] = encoding == 1 ? [0xFF, 0xFE] : []
        for unit in text.utf16 {
            let (high, low) = (UInt8(unit >> 8), UInt8(unit & 0xFF))
            bytes += encoding == 1 ? [low, high] : [high, low]
        }
        return bytes + [0, 0]
    }

    static func latin(_ id: String, _ text: String) -> Raw { Raw(id: id, body: [0] + Array(text.utf8)) }

    static let owned = Raw(id: "PRIV", body: Array("owner".utf8) + [0, 1, 2, 3])

    @Test func aNewTitleKeepsEachOtherFrame() throws {
        let link = Self.bytes(Raw(id: "WXXX", body: [0, 0] + Array("https://example.com/one".utf8)))
        let kept: [Raw] = [
            Self.latin("TCON", "Comedy"), Self.latin("TENC", "Other App 1.0"), Self.owned,
            Raw(id: "CHAP", body: Array("ch0".utf8) + [0] + [UInt8](repeating: 0, count: 8) + link),
            Raw(id: "USLT", body: [0] + Array("eng".utf8) + [0] + Array("words".utf8)),
        ]

        let frames = try Self.merge([Self.latin("TIT2", "Old")] + kept, with: try Self.episode(title: "New"))

        #expect(frames.map(\.id) == ["TIT2", "PCST", "TCON", "TENC", "PRIV", "CHAP", "USLT"])
        #expect(frames.first?.body == [1, 0xFF, 0xFE, 0x4E, 0, 0x65, 0, 0x77, 0], "the new title")
        #expect(Array(frames.dropFirst(2)) == kept, "the five other frames")
    }

    /// Each frame that a full episode replaces, and a near frame that stays.
    @Test func theFramesThatGo() throws {
        let language = Array("eng".utf8)
        func picture(_ type: UInt8, _ description: String = "cover") -> Raw {
            Raw(id: "APIC", body: [0] + Self.text("image/png", 0) + [type] + Self.text(description, 0) + [9, 9])
        }
        let gone: [Raw] = [
            Raw(id: "COMM", body: [0] + language + [0] + Array("old".utf8)),
            Raw(id: "WXXX", body: [0, 0] + Array("https://example.com/old".utf8)),
            Raw(id: "TXXX", body: [0] + Self.text("ITUNESADVISORY", 0) + Array("2".utf8)),
            picture(3), picture(0, ""),
            Self.latin("TIT2", "Old"), Self.latin("TIT2", "Older"),
            Self.latin("TYER", "2020"), Self.latin("TDAT", "0101"), Self.latin("TIME", "1200"),
            Self.latin("TRDA", "Jan 1"), Self.latin("TDRC", "2020"),
        ]
        let kept: [Raw] = [
            Raw(id: "COMM", body: [0] + language + Self.text("other", 0) + Array("old".utf8)),
            Raw(id: "WXXX", body: [0] + Self.text("other", 0) + Array("https://example.com/old".utf8)),
            Raw(id: "TXXX", body: [0] + Self.text("other", 0) + Array("2".utf8)),
            picture(4), picture(0),
            // Compressed, so its description is not readable.
            Raw(id: "COMM", body: [0] + language + [0] + Array("old".utf8), flags: [0, 0x80]),
        ]

        let frames = try Self.merge(gone + kept, with: try Self.fullEpisode(), artwork: Self.artwork)

        for frame in gone { #expect(!frames.contains(frame), "\(frame.id) stays") }
        #expect(Array(frames.suffix(kept.count)) == kept)
        #expect(frames.filter { $0.id == "TIT2" }.count == 1 && frames.filter { $0.id == "APIC" }.count == 3)
    }

    @Test func aFieldWithNoValueKeepsTheTagOfTheFile() throws {
        let kept: [Raw] = [
            Self.latin("TIT2", "Old"), Self.latin("TPE1", "Ana"), Self.latin("TCOM", "Bo"), Self.latin("TYER", "2020"),
            Self.latin("TCON", "Comedy"), Self.latin("TENC", "Other App 1.0"), Raw(id: "PCST", body: [0, 0, 0, 0]),
            Raw(id: "TXXX", body: [0] + Self.text("ITUNESADVISORY", 0) + Array("1".utf8)),
            Raw(id: "COMM", body: [0] + Array("eng".utf8) + [0] + Array("old".utf8)),
            Raw(id: "APIC", body: [0] + Array("image/png".utf8) + [0, 3, 0, 9]),
        ]
        var episode = Episode()
        episode.show = try EpisodeLine("The Show")

        let frames = try Self.merge(kept, with: episode)

        #expect(frames.map(\.id).first == "TALB" && Array(frames.dropFirst()) == kept)
    }

    @Test func aFileWithNoneGetsTheGenreTheFlagAndTheEncoderOfAnExport() throws {
        let frames = try Self.merge([Self.owned], with: try Self.episode(title: "New"))

        #expect(frames.map(\.id) == ["TIT2", "TENC", "TCON", "PCST", "PRIV"])
        let texts = frames[1...2].map { String(bytes: $0.body.dropFirst(3), encoding: .utf16LittleEndian) }
        #expect(texts == ["Dirigible", "Podcast"])
        #expect(frames[3].body == [0, 0, 0, 1])
    }

    /// The v2.4 flags: unsynchronisation, a grouping byte, a data length, and all three.
    @Test(arguments: [0x02, 0x40, 0x01, 0x43] as [UInt8])
    func aFrameMatchesByItsContent(flags: UInt8) throws {
        func stored(_ id: String, _ content: [UInt8]) -> Raw {
            var body = content
            if flags & 0x02 != 0 {
                body = content.flatMap { (byte: UInt8) -> [UInt8] in byte == 0xFF ? [0xFF, 0] : [byte] }
            }
            if flags & 0x01 != 0 { body = Self.size(content.count, base: 128) + body }
            if flags & 0x40 != 0 { body = [0x47] + body }
            return Raw(id: id, body: body, flags: [0, flags])
        }
        for encoding in UInt8(0)...3 {
            func described(_ description: String, _ advisory: String) -> [Raw] {
                let (text, value) = (Self.text(description, encoding), Self.text("old", encoding))
                return [
                    stored("COMM", [encoding] + Array("eng".utf8) + text + value),
                    stored("WXXX", [encoding] + text + Array("https://example.com/old".utf8)),
                    stored("TXXX", [encoding] + Self.text(advisory, encoding) + value),
                ]
            }
            func picture(_ type: UInt8, _ description: String) -> Raw {
                let head = [encoding] + Self.text("image/png", 0) + [type]
                return stored("APIC", head + Self.text(description, encoding) + [0xFF])
            }
            let gone = described("", "ITUNESADVISORY") + [picture(3, "cover"), picture(0, "")]
            let kept = described("other", "other") + [picture(4, ""), picture(0, "cover")]

            let frames = try Self.merge(
                gone + kept, with: try Self.fullEpisode(), artwork: Self.artwork, version: 4)

            #expect(Array(frames.suffix(kept.count)) == kept, "encoding \(encoding)")
            for frame in gone { #expect(!frames.contains(frame), "\(frame.id) stays, encoding \(encoding)") }
        }
    }

    /// The frames of a v2.4 file that ffmpeg made from an export: three frames are `TXXX` now.
    @Test func theFramesOfFFmpegGo() throws {
        func text(_ id: String, _ text: String) -> Raw { Raw(id: id, body: [3] + Self.text(text, 3)) }
        let user = [("TDES", "Notes"), ("comment", "Summary"), ("TGID", "guid")].map { name, value in
            Raw(id: "TXXX", body: [3] + Self.text(name, 3) + Self.text(value, 3))
        }
        let chapter = Self.bytes(text("TIT2", "One"), version: 4)
        let times: [UInt8] = [0, 0, 0, 0, 0, 0, 0x0B, 0xA1] + [UInt8](repeating: 0xFF, count: 8)
        let others: [Raw] = [
            Self.owned, text("TENC", "Dirigible"), text("TSSE", "Lavf"),
            Raw(id: "CTOC", body: Array("toc".utf8) + [0, 3, 1] + Array("ch0".utf8) + [0]),
            Raw(id: "CHAP", body: Array("ch0".utf8) + [0] + times + chapter),
        ]
        let file = [text("TIT2", "Old")] + user + others
        var episode = Episode()
        episode.summary = EpisodeNotes("New summary")
        episode.notes = EpisodeNotes("New notes")
        episode.guid = try EpisodeLine("new-guid")

        let frames = try Self.merge(file, with: episode, version: 4)

        #expect(frames.map(\.id) == ["TCON", "COMM", "TDES", "PCST", "TGID", "TIT2"] + others.map(\.id))
        #expect(Array(frames.suffix(others.count)) == others)
        let titled = try Self.merge(file, with: try Self.episode(title: "New"), version: 4)
        #expect(titled.filter { $0.id == "TXXX" } == user, "an episode with only a title keeps the three")
    }

    /// The bodies of `TIT2` in the file, and the titles that "New" replaces.
    @Test func theReplacedTitlesAreNamed() throws {
        let new = try Self.episode(title: "New")
        func replaced(_ bodies: [[UInt8]], flags: UInt8 = 0, version: UInt8 = 3) throws -> [String?] {
            let frames = bodies.map { Raw(id: "TIT2", body: $0, flags: [0, flags]) }
            return try Self.read(Self.tag(of: frames, version: version)).replacedTitles(by: new)
        }
        let old: [UInt8] = [0] + Array("Old".utf8)
        #expect(try replaced([old]) == ["Old"])
        #expect(try replaced([old + [0]]) == ["Old"], "no zero byte in the title")
        #expect(try replaced([old, [0] + Array("Older".utf8)]) == ["Old", "Older"])
        #expect(try replaced([old], flags: 0x80) == [nil], "a compressed title")
        #expect(try replaced([[0] + Array("New".utf8)]) == [])
        // The TIT2 bytes of ffmpeg for "New", in a v2.3 and in a v2.4 file.
        #expect(try replaced([[0, 0x4E, 0x65, 0x77, 0]]) == [])
        #expect(try replaced([[3, 0x4E, 0x65, 0x77, 0]], version: 4) == [])
        #expect(try replaced([[1, 0xFF, 0xFE, 0x4E, 0, 0x65, 0, 0x77, 0, 0, 0]]) == [])
        #expect(try replaced([[1, 0xFE, 0xFF, 0, 0x4E, 0, 0x65, 0, 0x77, 0, 0]]) == [])
        #expect(try replaced([[0, 0], [1, 0xFF, 0xFE, 0, 0]]) == [], "a title with no text")
        let tag = try Self.read(Self.tag(of: [Raw(id: "TIT2", body: old)]))
        #expect(tag.replacedTitles(by: Episode()) == [], "an episode with no title")
    }

    /// The body of `TRCK` in the file, and the track number that 12 replaces.
    @Test func theReplacedTrackNumbersAreNamed() throws {
        var new = Episode()
        new.number = try EpisodeNumber(12)
        func replaced(_ body: [UInt8], flags: UInt8 = 0) throws -> [String?] {
            let frame = Raw(id: "TRCK", body: body, flags: [0, flags])
            return try Self.read(Self.tag(of: [frame])).replacedNumbers(by: new)
        }
        #expect(try replaced([0] + Array("2".utf8)) == ["2"])
        #expect(try replaced([0] + Array("1/3".utf8)) == ["1/3"])
        #expect(try replaced([0] + Array("12/20".utf8)) == ["12/20"], "the count of the tracks goes")
        #expect(try replaced([0] + Array("2".utf8), flags: 0x80) == [nil], "a compressed number")
        #expect(try replaced([0] + Array("12".utf8) + [0]) == [])
        #expect(try replaced([0]) == [], "a number with no text")
        let tag = try Self.read(Self.tag(of: [Self.latin("TRCK", "2")]))
        #expect(tag.replacedNumbers(by: try Self.episode(title: "New")) == [], "an episode with no number")
    }

    @Test func aVersion4TagStaysVersion4() throws {
        let kept = [127, 128, 300].map { Raw(id: "PRIV", body: [UInt8](repeating: 7, count: $0)) }
        var episode = Episode()
        episode.date = try CalendarDate("2026-10-09")

        let frames = try Self.merge([Self.latin("TDRC", "2020")] + kept, with: episode, version: 4)

        #expect(frames.map(\.id) == ["TENC", "TDRC", "TCON", "PCST", "PRIV", "PRIV", "PRIV"])
        #expect(Array(frames.suffix(3)) == kept)
        let date = frames.first { $0.id == "TDRC" }.flatMap { id3Text($0.body[1...], encoding: $0.body[0])?.text }
        #expect(date == "2026-10-09")
    }
}
