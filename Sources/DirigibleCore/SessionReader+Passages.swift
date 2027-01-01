import Foundation

/// A `<passage>` of `<passages>` (decision 0090) as the file holds it. `Session.addPassages` makes the
/// passage, because its check needs the pool.
struct ParsedPassage {
    let id: PassageID
    let layout: ChannelLayout
    let playing: Int
    let readings: [Reading]
    let unplacedAtStart: Frames
    let unplacedAtEnd: Frames

    /// The passages of `<passages>`, from `passageSessionVersion` on, in file order. Empty with no
    /// element. The call comes before `RideLists.checkAllNamed`, so a list that only a clip of a reading
    /// names counts.
    static func list(in root: XMLElement, version: Int, rides: inout RideLists) throws(SessionFileError)
        -> [ParsedPassage]
    {
        let elements = root.sessionElements("passages")
        guard elements.count <= 1 else { throw .invalidValue(element: "passages", attribute: "count") }
        guard let list = elements.first else { return [] }
        guard version >= passageSessionVersion else {
            throw .invalidValue(element: "passages", attribute: "version")
        }
        var passages: [ParsedPassage] = []
        for node in list.sessionElements("passage") {
            passages.append(try ParsedPassage(node, version: version, rides: &rides))
        }
        return passages
    }

    /// `<passage id layout playing>` with its `<reading number length>` children. `unplacedStart` and
    /// `unplacedEnd` are 0 when they are absent.
    private init(_ node: XMLElement, version: Int, rides: inout RideLists) throws(SessionFileError) {
        guard let layout = ChannelLayout(rawValue: try node.string("layout")) else {
            throw .invalidValue(element: "passage", attribute: "layout")
        }
        var readings: [Reading] = []
        for reading in node.sessionElements("reading") {
            var clips: [Clip] = []
            for clip in reading.sessionElements("clip") {
                clips.append(try Clip(clip, version: version, rides: &rides))
            }
            readings.append(
                Reading(number: try reading.value("number"), length: try reading.frames("length"), clips: clips))
        }
        self.id = PassageID(try node.string("id"))
        self.layout = layout
        self.playing = try node.value("playing")
        self.readings = readings
        unplacedAtStart = try node.optionalString("unplacedStart") == nil ? .zero : node.frames("unplacedStart")
        unplacedAtEnd = try node.optionalString("unplacedEnd") == nil ? .zero : node.frames("unplacedEnd")
    }
}

extension XMLElement {
    /// `passage` and `at` of a clip, from `passageSessionVersion` on. Nil with neither. `at` is in
    /// `-Frames.limit...Frames.limit`, so its sum with a clip start or a length cannot overflow.
    func passageLink(version: Int) throws(SessionFileError) -> PassageLink? {
        guard let passage = optionalString("passage") else {
            guard optionalString("at") == nil else { throw .missingAttribute(element: "clip", attribute: "passage") }
            return nil
        }
        guard version >= passageSessionVersion else {
            throw .invalidValue(element: "clip", attribute: "passage")
        }
        let position = try frames("at")
        guard position >= .zero - .limit, position <= .limit else {
            throw .invalidValue(element: "clip", attribute: "at")
        }
        return PassageLink(passage: PassageID(passage), position: position)
    }
}

extension Session {
    /// Adds the read passages, after the files.
    mutating func addPassages(_ parsed: [ParsedPassage]) throws(SessionError) {
        for item in parsed {
            guard !passages.contains(where: { $0.id == item.id }) else { throw .duplicateID(item.id.rawValue) }
            passages.append(
                try Passage(
                    id: item.id, layout: item.layout, playing: item.playing, readings: item.readings,
                    unplacedAtStart: item.unplacedAtStart, unplacedAtEnd: item.unplacedAtEnd, files: files))
        }
    }

    /// Refuses a clip of a track that links to an unknown passage or to a passage of another layout.
    func checkLinks() throws(SessionError) {
        let layouts = Dictionary(uniqueKeysWithValues: passages.map { ($0.id, $0.layout) })
        for track in tracks {
            for link in track.clips.lazy.compactMap(\.link) {
                guard let layout = layouts[link.passage] else { throw .unknownPassage(link.passage) }
                guard layout == track.layout else { throw .layoutMismatch(track.id, .passage(link.passage)) }
            }
        }
    }
}
