import DirigibleCore
import Foundation

/// A chapter of the MP3 tag: its title, its start and end in ms from the range start, its link,
/// and its image.
struct ID3Chapter: Hashable, Sendable {
    var title: String
    var start: Int
    var end: Int
    var url: String?
    var image: ChapterImage?
}

/// The bytes of a chapter image and their type (plan gate G10).
enum ChapterImage: Hashable, Sendable {
    case jpeg(Data)
    case png(Data)

    var data: Data {
        switch self {
        case .jpeg(let data), .png(let data): data
        }
    }

    var mime: String {
        switch self {
        case .jpeg: "image/jpeg"
        case .png: "image/png"
        }
    }
}

/// The ID3 chapters of `chapters`, a list of `Session.chapterList(in: range)`: each chapter ends at
/// the start of the next one, and the last one at the range end. An MP3 has no added chapter at 0.
/// `images` has the bytes of the image of each chapter that has one.
func id3Chapters(
    _ chapters: [Marker], in session: Session, range: Range<Frames>, images: [MarkerID: Data]
) -> [ID3Chapter] {
    let starts = chapters.map { session.milliseconds($0.position - range.lowerBound) }
    let ends = starts.dropFirst() + [session.milliseconds(range.upperBound - range.lowerBound)]
    return zip(chapters, zip(starts, ends)).map { marker, times in
        let image = images[marker.id].map { marker.image?.isPNG == true ? ChapterImage.png($0) : .jpeg($0) }
        return ID3Chapter(title: marker.name, start: times.0, end: times.1, url: marker.url?.text, image: image)
    }
}

/// The ID3v2.3 tag of `episode` (decision 0045), with `artwork` as the front cover, and of
/// `chapters`: one `CTOC` and one `CHAP` for each chapter, with no byte offsets. No bytes for an
/// empty episode with no chapter. Text frames are UTF-16 with a BOM; URL frames are ISO-8859-1,
/// and `WebURL` is ASCII. It throws before any file exists: `.tooManyChapters` over
/// `maximumChapters`, `.chaptersTooLong` for a time over `maximumChapterMilliseconds`, and
/// `.tagTooLarge` over `maximumTagSize`.
func id3Tag(_ episode: Episode, artwork: Data? = nil, chapters: [ID3Chapter] = []) throws(ExportError) -> [UInt8] {
    guard !episode.isEmpty || !chapters.isEmpty else { return [] }
    guard chapters.count <= maximumChapters else { throw .tooManyChapters(chapters.count) }
    guard chapters.allSatisfy({ max($0.start, $0.end) <= maximumChapterMilliseconds }) else {
        throw .chaptersTooLong
    }
    var frames = episode.isEmpty ? [] : episodeFrames(episode, artwork: artwork, version: .v3)
    if !chapters.isEmpty {
        let ids = chapters.indices.map { Array("chp\($0)".utf8) + [0] }
        // Flags 3: the top-level table, in order.
        let head: [UInt8] = Array("toc".utf8) + [0, 3, UInt8(chapters.count)]
        let toc = head + ids.flatMap { $0 }
        frames.append(ID3Frame(id: "CTOC", body: toc + textFrame("TIT2", "Chapters").bytes(.v3)))
        for (id, chapter) in zip(ids, chapters) {
            // 0xFFFFFFFF byte offsets: a player uses the times.
            let times = bigEndian(UInt32(chapter.start)) + bigEndian(UInt32(chapter.end))
            var body = id + times + [UInt8](repeating: 0xFF, count: 8) + textFrame("TIT2", chapter.title).bytes(.v3)
            // WXXX: ISO-8859-1, an empty description, then the URL.
            if let url = chapter.url { body += ID3Frame(id: "WXXX", body: [0, 0] + Array(url.utf8)).bytes(.v3) }
            // APIC: ISO-8859-1, the MIME type, picture type 0 (other), an empty description.
            if let image = chapter.image {
                body += ID3Frame(id: "APIC", body: [0] + Array(image.mime.utf8) + [0, 0, 0] + image.data).bytes(.v3)
            }
            frames.append(ID3Frame(id: "CHAP", body: body))
        }
    }
    return try id3Tag(frames, version: .v3)
}

/// The tag of `frames`, with no flags in its header. It throws `.tagTooLarge` over `maximumTagSize`.
func id3Tag(_ frames: [ID3Frame], version: ID3Version) throws(ExportError) -> [UInt8] {
    let body = frames.flatMap { $0.bytes(version) }
    return Array("ID3".utf8) + [version.rawValue, 0, 0] + (try tagHeaderSize(body.count)) + body
}

/// The versions that Dirigible reads and writes. Another version has no value here.
enum ID3Version: UInt8 {
    case v3 = 3
    case v4 = 4
}

/// An ID3v2 frame: its ID, its two flag bytes, and its body, as the file holds them.
struct ID3Frame: Hashable, Sendable {
    let id: String
    var flags: [UInt8] = [0, 0]
    let body: [UInt8]

    /// The frame in a tag of `version`: only the form of the size differs.
    func bytes(_ version: ID3Version) -> [UInt8] {
        let size =
            switch version {
            case .v3: bigEndian(UInt32(body.count))
            case .v4: syncsafe(body.count)
            }
        return Array(id.utf8) + size + flags + body
    }
}

private func textFrame(_ id: String, _ value: String) -> ID3Frame { ID3Frame(id: id, body: [1] + utf16(value)) }

/// The encoder tag of an MP3 (`TENC`) and of an M4A (`©too`).
let encoderName = "Dirigible"

/// The frames of a non-empty episode. v2.4 has one frame for the date.
func episodeFrames(_ episode: Episode, artwork: Data?, version: ID3Version) -> [ID3Frame] {
    let language = episode.language?.code ?? "XXX"
    var frames: [ID3Frame] = []
    func text(_ id: String, _ value: String?) {
        if let value { frames.append(textFrame(id, value)) }
    }
    text("TIT2", episode.title?.text)
    text("TALB", episode.show?.text)
    text("TPE1", episode.author?.text)
    text("TPE2", episode.author?.text)
    text("TCOM", episode.composer?.text)
    text("TENC", encoderName)
    text("TRCK", episode.number?.description)
    text("TPOS", episode.season?.description)
    if let date = episode.date {
        switch version {
        case .v3:
            text("TYER", String(format: "%04d", date.year))
            text("TDAT", String(format: "%02d%02d", date.day, date.month))
        case .v4: text("TDRC", date.description)
        }
    }
    text("TCON", "Podcast")
    text("TLAN", episode.language?.code)
    text("TCOP", episode.copyright?.text)
    if episode.explicit {
        frames.append(ID3Frame(id: "TXXX", body: [1] + utf16("ITUNESADVISORY") + [0, 0] + utf16("1")))
    }
    if let summary = episode.summary {
        frames.append(
            ID3Frame(id: "COMM", body: [1] + Array(language.utf8) + utf16("") + [0, 0] + utf16(summary.text)))
    }
    text("TDES", episode.notes?.text)
    if let url = episode.episodeURL {
        frames.append(ID3Frame(id: "WOAF", body: Array(url.text.utf8)))
        frames.append(ID3Frame(id: "WXXX", body: [0, 0] + Array(url.text.utf8)))
    }
    // WFED as a URL frame: AVFoundation reads a text frame with its encoding byte as an empty URL.
    // Only the presence of PCST counts (LAME id3tag.c).
    if let url = episode.feedURL { frames.append(ID3Frame(id: "WFED", body: Array(url.text.utf8))) }
    frames.append(ID3Frame(id: "PCST", body: [0, 0, 0, 1]))
    text("TGID", episode.guid?.text)
    if let artwork, let name = episode.artwork {
        // ISO-8859-1, the MIME type, picture type 3 (front cover), and an empty description.
        let mime = name.isPNG ? "image/png" : "image/jpeg"
        frames.append(ID3Frame(id: "APIC", body: [0] + Array(mime.utf8) + [0, 3, 0] + artwork))
    }
    return frames
}

/// The 4 bytes of `value`, the most significant byte first.
func bigEndian(_ value: UInt32) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) } }

/// The size of a tag, and of a v2.4 frame: 7 bits in each byte.
private func syncsafe(_ size: Int) -> [UInt8] {
    [21, 14, 7, 0].map { UInt8((size >> $0) & 0x7F) }
}

/// UTF-16 little-endian with a BOM.
private func utf16(_ text: String) -> [UInt8] {
    [0xFF, 0xFE] + text.utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }
}

/// The most chapters of an MP3 export: the entry count of the ID3 table of contents is one byte.
public let maximumChapters = 255

/// The last start or end of an ID3 chapter in ms: the `CHAP` times are 32-bit (about 49.7 days).
public let maximumChapterMilliseconds = Int(UInt32.max)

/// The largest ID3 tag body: the size in the header has 7 bits in each of its 4 bytes.
public let maximumTagSize = (1 << 28) - 1

/// The size bytes of the tag header for a body of `size` bytes.
func tagHeaderSize(_ size: Int) throws(ExportError) -> [UInt8] {
    guard size <= maximumTagSize else { throw .tagTooLarge }
    return syncsafe(size)
}
