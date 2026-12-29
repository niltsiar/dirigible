import DirigibleCore
import Foundation

/// The ID3v2 tag at the start of an MP3 file, checked. `frames` has each frame in file order.
struct ID3FileTag: Hashable, Sendable {
    let version: ID3Version
    let frames: [ID3Frame]
    /// The first byte after the tag, 0 for a file with no tag.
    let audioStart: Int

    /// Reads bytes through `read` (offset, count). It checks each size against `fileSize` before
    /// it reads or allocates. A file with no tag gives version 2.3, the version of an export.
    init(fileSize: Int, read: (Int, Int) throws(TagWriteError) -> [UInt8]) throws(TagWriteError) {
        let header = fileSize >= headerSize ? try read(0, headerSize) : []
        guard header.starts(with: "ID3".utf8) else {
            (self.version, self.frames, self.audioStart) = (.v3, [], 0)
            return
        }
        guard let version = ID3Version(rawValue: header[3]) else { throw .versionNotSupported(Int(header[3])) }
        let known = version == .v4 ? HeaderFlag.all : HeaderFlag.all & ~HeaderFlag.footer
        let flags = header[5]
        guard flags & ~known == 0, let size = syncsafeSize(header[6..<10]) else { throw .damagedTag }
        let audioStart = headerSize + size + (flags & HeaderFlag.footer == 0 ? 0 : headerSize)
        guard audioStart <= fileSize else { throw .damagedTag }
        if fileSize - audioStart >= 3, try read(audioStart, 3).starts(with: "ID3".utf8) { throw .damagedTag }

        var body = try read(headerSize, size)
        let unsynchronised = flags & HeaderFlag.unsynchronisation != 0
        // In v2.3 the flag covers the whole tag, the frame headers too.
        if version == .v3, unsynchronised { body = removingUnsynchronisation(body[...]) }
        let start = flags & HeaderFlag.extended == 0 ? 0 : try extendedHeaderSize(body, version)
        var frames = try readFrames(body[start...], version)
        if version == .v4, unsynchronised {
            for index in frames.indices { frames[index].flags[1] |= V4Flag.unsynchronisation }
        }
        (self.version, self.frames, self.audioStart) = (version, frames, audioStart)
    }

    /// The bytes of the new tag: the frames of `episode`, then each frame of the file that they do
    /// not replace. The new tag has no padding, no extended header, and no footer.
    func merged(with episode: Episode, artwork: Data?) throws(TagWriteError) -> [UInt8] {
        // No field of the episode holds these three, so the file keeps its own (decision 0045).
        let kept = Set(["TCON", "PCST", "TENC"]).intersection(frames.map(\.id))
        let new = episodeFrames(episode, artwork: artwork, version: version).filter { !kept.contains($0.id) }
        let ids = Set(new.map(\.id))
        let old = frames.filter { !isReplaced($0, by: ids, of: episode) }
        do { return try id3Tag(new + old, version: version) } catch { throw .tagTooLarge }
    }

    /// The titles of the file that the title of `episode` replaces with another text, in file order.
    /// Nil for a title that is not readable. A title frame with no text is no title. Empty when the
    /// episode has no title.
    func replacedTitles(by episode: Episode) -> [String?] { replacedTexts("TIT2", by: episode.title?.text) }

    /// The track numbers that the number of `episode` replaces, as `replacedTitles`. Whole texts are
    /// compared, so 1 replaces `1/3`.
    func replacedNumbers(by episode: Episode) -> [String?] {
        replacedTexts("TRCK", by: episode.number?.description)
    }

    private func replacedTexts(_ id: String, by new: String?) -> [String?] {
        guard let new else { return [] }
        return frames.filter { $0.id == id }.map { text(of: $0, at: 1) }.filter { $0 != new && $0 != "" }
    }

    /// `ids` has the frame IDs that `episode` gives.
    private func isReplaced(_ frame: ID3Frame, by ids: Set<String>, of episode: Episode) -> Bool {
        switch frame.id {
        case "TYER", "TDAT", "TIME", "TRDA", "TDRC": return episode.date != nil
        // The language is before the description.
        case "COMM": return ids.contains(frame.id) && text(of: frame, at: 4) == ""
        case "WXXX": return ids.contains(frame.id) && text(of: frame, at: 1) == ""
        case "TXXX":
            // ffmpeg writes COMM, TDES, and TGID as TXXX with the last three descriptions.
            switch text(of: frame, at: 1) {
            case "ITUNESADVISORY": return episode.explicit
            case "comment": return episode.summary != nil
            case "TDES": return episode.notes != nil
            case "TGID": return episode.guid != nil
            default: return false
            }
        case "APIC":
            // The MIME type is ISO-8859-1 text, then the picture type and the description.
            guard ids.contains(frame.id), let content = frame.content(version), let encoding = content.first,
                let rest = id3Text(content.dropFirst(), encoding: 0)?.rest
            else { return false }
            // Type 3 is the front cover. Some apps write the cover as type 0 (other) with no description.
            return rest.first == 3
                || rest.first == 0 && id3Text(rest.dropFirst(), encoding: encoding)?.text == ""
        default: return ids.contains(frame.id)
        }
    }

    /// The text at `offset` of the content of `frame`, in the encoding of its first byte. Nil when it is
    /// not readable.
    private func text(of frame: ID3Frame, at offset: Int) -> String? {
        guard let content = frame.content(version) else { return nil }
        guard let encoding = content.first else { return "" }
        guard content.count >= offset else { return nil }
        return id3Text(content[offset...], encoding: encoding)?.text
    }
}

extension ID3Frame {
    /// The body with no grouping byte, no data length, and no unsynchronisation. Nil for a compressed or
    /// an encrypted frame, and for a body too short for its flags. Only a match reads it.
    func content(_ version: ID3Version) -> [UInt8]? {
        let added: Int
        var unsynchronised = false
        switch version {
        case .v3:
            guard flags[1] & (V3Flag.compression | V3Flag.encryption) == 0 else { return nil }
            added = flags[1] & V3Flag.grouping == 0 ? 0 : 1
        case .v4:
            guard flags[1] & (V4Flag.compression | V4Flag.encryption) == 0 else { return nil }
            added = (flags[1] & V4Flag.grouping == 0 ? 0 : 1) + (flags[1] & V4Flag.dataLength == 0 ? 0 : 4)
            unsynchronised = flags[1] & V4Flag.unsynchronisation != 0
        }
        guard body.count >= added else { return nil }
        return unsynchronised ? removingUnsynchronisation(body[added...]) : Array(body[added...])
    }
}

/// The text of `bytes` to its first terminator, with no byte order mark, and the bytes after the
/// terminator. `encoding` is the ID3 encoding byte, 0 to 3. Nil for another one, or for bytes that are no
/// text in it.
func id3Text(_ bytes: ArraySlice<UInt8>, encoding: UInt8) -> (text: String, rest: ArraySlice<UInt8>)? {
    let isUTF16 = encoding == 1 || encoding == 2
    let width = isUTF16 ? 2 : 1
    // The terminator of a UTF-16 text is at an even place from its start.
    let end = stride(from: bytes.startIndex, through: bytes.endIndex - width, by: width).first { place in
        bytes[place..<(place + width)].allSatisfy { $0 == 0 }
    }
    let raw = bytes[..<(end ?? bytes.endIndex)]
    guard raw.count.isMultiple(of: width) else { return nil }
    let form: String.Encoding
    switch encoding {
    case 0: form = .isoLatin1
    case 1: form = raw.starts(with: [0xFE, 0xFF]) ? .utf16BigEndian : .utf16LittleEndian
    case 2: form = .utf16BigEndian
    case 3: form = .utf8
    default: return nil
    }
    guard var text = String(bytes: raw, encoding: form) else { return nil }
    if text.unicodeScalars.first == "\u{FEFF}" { text.unicodeScalars.removeFirst() }
    return (text, bytes[(end.map { $0 + width } ?? bytes.endIndex)...])
}

/// The size of the tag header, of the footer, and of a frame header.
private let headerSize = 10

/// The flags in byte 5 of the tag header. v2.3 has no footer.
private enum HeaderFlag {
    static let unsynchronisation: UInt8 = 0x80
    static let extended: UInt8 = 0x40
    static let experimental: UInt8 = 0x20
    static let footer: UInt8 = 0x10
    static let all = unsynchronisation | extended | experimental | footer
}

/// The format flags in the second flag byte of a v2.3 frame.
private enum V3Flag {
    static let compression: UInt8 = 0x80
    static let encryption: UInt8 = 0x40
    static let grouping: UInt8 = 0x20
}

/// The format flags in the second flag byte of a v2.4 frame.
private enum V4Flag {
    static let grouping: UInt8 = 0x40
    static let compression: UInt8 = 0x08
    static let encryption: UInt8 = 0x04
    static let unsynchronisation: UInt8 = 0x02
    static let dataLength: UInt8 = 0x01
}

/// The size of the extended header at the start of `body`, its own size bytes too.
private func extendedHeaderSize(_ body: [UInt8], _ version: ID3Version) throws(TagWriteError) -> Int {
    guard body.count >= 4 else { throw .damagedTag }
    let size: Int?
    switch version {
    // The v2.3 size leaves out its own 4 bytes.
    case .v3: size = plainSize(body[..<4]) + 4
    case .v4: size = syncsafeSize(body[..<4])
    }
    guard let size, (4...body.count).contains(size) else { throw .damagedTag }
    return size
}

/// The frames of `bytes`, then padding of only zero bytes.
private func readFrames(_ bytes: ArraySlice<UInt8>, _ version: ID3Version) throws(TagWriteError) -> [ID3Frame] {
    var frames: [ID3Frame] = []
    var rest = bytes
    while let first = rest.first, first != 0 {
        let header = Array(rest.prefix(headerSize))
        guard header.count == headerSize,
            header[..<4].allSatisfy({ (0x41...0x5A).contains($0) || (0x30...0x39).contains($0) }),
            let size = version == .v4 ? syncsafeSize(header[4..<8]) : plainSize(header[4..<8]),
            size <= rest.count - headerSize
        else { throw .damagedTag }
        let body = rest.dropFirst(headerSize).prefix(size)
        frames.append(
            ID3Frame(id: String(decoding: header[..<4], as: UTF8.self), flags: Array(header[8...]), body: Array(body)))
        rest = rest[body.endIndex...]
    }
    guard rest.allSatisfy({ $0 == 0 }) else { throw .damagedTag }
    return frames
}

/// `FF 00` in the file is `FF` in the data.
private func removingUnsynchronisation(_ bytes: ArraySlice<UInt8>) -> [UInt8] {
    var result: [UInt8] = []
    result.reserveCapacity(bytes.count)
    var last: UInt8 = 0
    for byte in bytes {
        if last != 0xFF || byte != 0 { result.append(byte) }
        last = byte
    }
    return result
}

private func plainSize(_ bytes: ArraySlice<UInt8>) -> Int { bytes.reduce(0) { $0 << 8 | Int($1) } }

/// Nil when a byte has its high bit.
private func syncsafeSize(_ bytes: ArraySlice<UInt8>) -> Int? {
    guard bytes.allSatisfy({ $0 < 0x80 }) else { return nil }
    return bytes.reduce(0) { $0 << 7 | Int($1) }
}
