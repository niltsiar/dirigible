import Foundation

extension RenderOrigin {
    /// `<origin source offset gain>` from version 12 on (decision 0057 D9), with one element for
    /// each effect: `<hum hz>` from version 13 on, 50 or 60, `<noise decibels>`, and from version 14
    /// on `<declip percent>`, `<rumble hz>`, and `<deess hz decibels>` (decision 0064 D7), and from
    /// `debleedSessionVersion` on `<debleed track decibels>` with its `<file id>` children (decision
    /// 0087 D7). It refuses an unknown element, a value outside its type, no effect, a repeated kind,
    /// and debleed with another kind. `Session.check(_:of:)` refuses a reference file outside the pool.
    init(_ node: XMLElement, version: Int) throws(SessionFileError) {
        guard version >= 12 else { throw .invalidValue(element: "origin", attribute: "version") }
        var effects: [Effect] = []
        for case let child as XMLElement in node.children ?? [] {
            guard child.uri == sessionNamespace else {
                throw .invalidValue(element: child.localName ?? "", attribute: "namespace")
            }
            switch child.localName {
            case "hum":
                guard version >= 13 else { throw .invalidValue(element: "hum", attribute: "version") }
                guard let hertz = Hum(rawValue: try child.value("hz")) else {
                    throw .invalidValue(element: "hum", attribute: "hz")
                }
                effects.append(.hum(hertz))
            case "noise":
                guard let amount = NoiseReduction(decibels: try child.value("decibels")) else {
                    throw .invalidValue(element: "noise", attribute: "decibels")
                }
                effects.append(.noise(amount))
            case "declip":
                guard version >= 14 else { throw .invalidValue(element: "declip", attribute: "version") }
                guard let declip = Declip(percent: try child.value("percent")) else {
                    throw .invalidValue(element: "declip", attribute: "percent")
                }
                effects.append(.declip(declip))
            case "debleed": effects.append(.debleed(try Debleed(child, version: version)))
            case "rumble":
                guard version >= 14 else { throw .invalidValue(element: "rumble", attribute: "version") }
                guard let rumble = Rumble(hertz: try child.value("hz")) else {
                    throw .invalidValue(element: "rumble", attribute: "hz")
                }
                effects.append(.rumble(rumble))
            case "deess":
                guard version >= 14 else { throw .invalidValue(element: "deess", attribute: "version") }
                let (hertz, decibels): (Int, Int) = (try child.value("hz"), try child.value("decibels"))
                guard DeEss.hertzRange.contains(hertz) else { throw .invalidValue(element: "deess", attribute: "hz") }
                guard let deess = DeEss(hertz: hertz, decibels: decibels) else {
                    throw .invalidValue(element: "deess", attribute: "decibels")
                }
                effects.append(.deess(deess))
            default: throw .invalidValue(element: child.localName ?? "", attribute: "element")
            }
        }
        guard let treatment = Treatment(effects) else { throw .invalidValue(element: "origin", attribute: "effects") }
        guard let gain = Gain(dB: try node.value("gain")) else {
            throw .invalidValue(element: "origin", attribute: "gain")
        }
        self.init(
            source: FileID(try node.string("source")), offset: try node.frames("offset"), treatment: treatment,
            addedGain: gain)
    }
}

extension Debleed {
    /// `<debleed track decibels>` with one or more `<file id>` children, from `debleedSessionVersion` on.
    init(_ node: XMLElement, version: Int) throws(SessionFileError) {
        guard version >= debleedSessionVersion else { throw .invalidValue(element: "debleed", attribute: "version") }
        let decibels: Int = try node.value("decibels")
        guard Self.strengths.contains(decibels) else { throw .invalidValue(element: "debleed", attribute: "decibels") }
        var files: [FileID] = []
        for case let file as XMLElement in node.children ?? [] {
            guard file.uri == sessionNamespace, file.localName == "file" else {
                throw .invalidValue(element: "debleed", attribute: "file")
            }
            files.append(FileID(try file.string("id")))
        }
        guard !files.isEmpty else { throw .invalidValue(element: "debleed", attribute: "file") }
        guard let debleed = Debleed(reference: TrackID(try node.string("track")), decibels: decibels, files: files)
        else { throw .invalidValue(element: "debleed", attribute: "track") }
        self = debleed
    }
}

extension DriftOrigin {
    /// The `<drift source offset ratio gain/>` element of the `<file>` element `file` from
    /// `driftSessionVersion` on (decision 0077 D4), or nil when the file has none. It refuses two
    /// elements, and a ratio or a gain outside its type. `Session.setDriftLinks` checks each other rule.
    init?(file: XMLElement, version: Int) throws(SessionFileError) {
        let list = file.sessionElements("drift")
        guard let node = list.first else { return nil }
        guard list.count == 1 else { throw .invalidValue(element: "drift", attribute: "count") }
        guard version >= driftSessionVersion else { throw .invalidValue(element: "drift", attribute: "version") }
        guard let ratio = DriftRatio(try node.value("ratio")) else {
            throw .invalidValue(element: "drift", attribute: "ratio")
        }
        guard let gain = Gain(dB: try node.value("gain")) else {
            throw .invalidValue(element: "drift", attribute: "gain")
        }
        self.init(
            source: FileID(try node.string("source")), offset: try node.frames("offset"), ratio: ratio,
            addedGain: gain)
    }
}
