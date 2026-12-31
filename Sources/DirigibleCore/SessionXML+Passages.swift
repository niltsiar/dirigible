import Foundation

extension Session {
    /// `<passages>` (decision 0090): one `<passage id layout playing>` for each passage in list order,
    /// with one `<reading number length>` for each reading, with the `<clip>` of each clip. `rides` gives
    /// the `<rides>` list of a clip by its ride.
    func passagesElement(rides: [GainEnvelope: Int]) -> XMLElement {
        let list = element("passages")
        for passage in passages {
            let passageNode = element(
                "passage", ("id", passage.id.rawValue), ("layout", passage.layout.rawValue),
                ("playing", String(passage.playing)))
            for reading in passage.readings {
                let readingNode = element(
                    "reading", ("number", String(reading.number)), ("length", reading.length.description))
                for clip in reading.clips { readingNode.addChild(clipElement(clip, ride: rides[clip.ride])) }
                passageNode.addChild(readingNode)
            }
            list.addChild(passageNode)
        }
        return list
    }
}
