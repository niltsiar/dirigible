import Foundation

extension Passage {
    /// The passages of `<passages>`, from `passageSessionVersion` on, in file order. Empty with no
    /// element. The call comes before `RideLists.checkAllNamed`, so a list that only a clip of a reading
    /// names counts.
    static func list(in root: XMLElement, version: Int, rides: inout RideLists) throws(SessionFileError)
        -> [Passage]
    {
        guard let list = root.sessionElements("passages").first else { return [] }
        guard version >= passageSessionVersion else {
            throw .invalidValue(element: "passages", attribute: "version")
        }
        var passages: [Passage] = []
        for node in list.sessionElements("passage") {
            passages.append(try Passage(node, version: version, rides: &rides))
        }
        return passages
    }

    /// `<passage id layout playing>` with its `<reading number length>` children.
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
        self.init(
            id: PassageID(try node.string("id")), layout: layout, playing: try node.value("playing"),
            readings: readings)
    }
}

extension XMLElement {
    /// `passage` and `at` of a clip, from `passageSessionVersion` on. Nil with no `passage`.
    func passageLink(version: Int) throws(SessionFileError) -> PassageLink? {
        guard let passage = optionalString("passage") else { return nil }
        guard version >= passageSessionVersion else {
            throw .invalidValue(element: "clip", attribute: "passage")
        }
        return PassageLink(passage: PassageID(passage), position: try frames("at"))
    }
}
