import Foundation

/// The byte rules of a package XML file (decision 0003): after an optional UTF-8 BOM, `<`; UTF-8 with no NUL
/// and no `<!DOCTYPE`; a declaration `encoding` of `UTF-8` in any case. libxml2 also reads UTF-16, UTF-7, and
/// EBCDIC, where a DTD has no `<!DOCTYPE` bytes.
func isPlainPackageXML(_ data: Data) -> Bool {
    var bytes = [UInt8](data)
    bytes.append(0)
    let body = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
    let isPlainUTF8 = bytes.withUnsafeBufferPointer { buffer in
        let start = buffer.baseAddress!
        return memchr(start, 0, data.count) == nil && memmem(start, data.count, "<!DOCTYPE", 9) == nil
            && start.withMemoryRebound(to: CChar.self, capacity: buffer.count) { String(validatingCString: $0) != nil }
    }
    return bytes.dropFirst(body).first == UInt8(ascii: "<") && isPlainUTF8 && declaresOnlyUTF8(bytes.dropFirst(body))
}

/// False for a declaration with an `encoding` whose value is not `UTF-8` in any case or does not parse.
private func declaresOnlyUTF8(_ text: ArraySlice<UInt8>) -> Bool {
    guard text.starts(with: Array("<?xml".utf8)) else { return true }
    guard let end = text.firstRange(of: Array("?>".utf8)) else { return false }
    let isSpace = { (byte: UInt8) in byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D }
    var rest = text[..<end.lowerBound]
    while let name = rest.firstRange(of: Array("encoding".utf8)) {
        let equals = rest[name.upperBound...].drop(while: isSpace)
        let value = equals.dropFirst().drop(while: isSpace)
        guard equals.first == UInt8(ascii: "="), let quote = value.first, quote == 0x22 || quote == 0x27,
            let close = value.dropFirst().firstIndex(of: quote),
            String(decoding: value.dropFirst()[..<close], as: UTF8.self).lowercased() == "utf-8"
        else { return false }
        rest = value[close...].dropFirst()
    }
    return true
}

/// The parse of a package XML file (`session.xml`, a backup, a transcript file), or nil when it breaks
/// `isPlainPackageXML`, fails `isShallowPackageXML`, or has a DTD.
func packageXML(_ data: Data) -> XMLDocument? {
    guard isPlainPackageXML(data), isShallowPackageXML(data),
        let document = try? XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever), document.dtd == nil
    else { return nil }
    return document
}

/// The deepest element nesting of a package XML file, the root counted as 1. The writer nests 6 deep.
private let packageXMLDepthLimit = 64

/// False on an element depth over `packageXMLDepthLimit`, or on any other stop of the parser, for example
/// libxml2 `XML_ERR_USER_STOP` (111) on a name of 60,000 bytes.
private func isShallowPackageXML(_ data: Data) -> Bool {
    let parser = XMLParser(data: data)
    let depth = DepthCount()
    parser.delegate = depth
    return isShallowParse(parsed: parser.parse(), stopCode: (parser.parserError as NSError?)?.code)
}

/// True only for a parse to the end with no error. The pass reads no byte after a stop, and `XMLDocument`
/// overflows the stack on deep nesting after it, so a stop with any code refuses the file.
func isShallowParse(parsed: Bool, stopCode: Int?) -> Bool {
    parsed && stopCode == nil
}

private final class DepthCount: NSObject, XMLParserDelegate {
    private var depth = 0

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        depth += 1
        if depth > packageXMLDepthLimit { parser.abortParsing() }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        depth -= 1
    }
}

extension Session {
    func xmlDocument() -> XMLDocument {
        let root = element("session", ("version", String(fileVersion)), ("sampleRate", String(sampleRate)))
        if let archive { add(("archive", archive.rawValue), to: root) }
        let namespace = XMLNode(kind: .namespace)
        namespace.name = ""
        namespace.stringValue = sessionNamespace
        root.addNamespace(namespace)

        let captureList = element("captures")
        for capture in captures.values.sorted(by: { $0.id < $1.id }) {
            let node = element(
                "capture", ("id", capture.id.rawValue), ("deviceUID", capture.deviceUID),
                ("deviceName", capture.deviceName), ("hostTimeNanos", String(capture.hostTimeNanos)),
                ("sampleTime", text(capture.sampleTime)), ("nominalSampleRate", text(capture.nominalSampleRate)),
                ("measuredSampleRate", text(capture.measuredSampleRate)), ("latency", String(capture.latency)))
            if let rate = capture.resampledFromRate { add(("resampledFromRate", text(rate)), to: node) }
            if !capture.driftCorrected { add(("driftCorrected", "false"), to: node) }
            captureList.addChild(node)
        }
        root.addChild(captureList)

        let fileList = element("files")
        for file in files.values.sorted(by: { $0.id < $1.id }) {
            let node = element(
                "file", ("id", file.id.rawValue), ("path", file.path), ("channels", String(file.layout.channelCount)),
                ("length", file.length.description))
            if let capture = file.capture { add(("capture", capture.rawValue), to: node) }
            if let origin = file.origin { node.addChild(originElement(origin)) }
            if let drift = file.drift {
                // The shortest text that reads back to the same Double (decision 0077 D4).
                node.addChild(
                    element(
                        "drift", ("source", drift.source.rawValue), ("offset", drift.offset.description),
                        ("ratio", String(describing: drift.ratio.value)), ("gain", text(drift.addedGain.dB))))
            }
            fileList.addChild(node)
        }
        root.addChild(fileList)
        let rides = rideLists()
        if rides.element.childCount > 0 { root.addChild(rides.element) }

        let trackList = element("tracks")
        for track in tracks {
            let node = element(
                "track", ("id", track.id.rawValue), ("name", track.name), ("gain", text(track.gain.dB)),
                ("layout", track.layout.rawValue))
            // A flag is written only when on, so a track with none keeps its old text (0039).
            if track.isMuted { add(("muted", "true"), to: node) }
            if track.isSoloed { add(("soloed", "true"), to: node) }
            if track.isFollowTrack { add(("follow", "true"), to: node) }
            if let role = track.role { add(("role", role.rawValue), to: node) }
            switch track.route {
            case nil: break
            case .device(let uid, let channels):
                node.addChild(
                    element(
                        "route", ("device", uid), ("channels", channels.numbers.map(String.init).joined(separator: " "))
                    ))
            case .app(let bundleID): node.addChild(element("route", ("app", bundleID)))
            }
            if let match = track.match { node.addChild(matchElement(match)) }
            if track.eq != .flat { node.addChild(eqElement(track.eq)) }
            for clip in track.clips { node.addChild(clipElement(clip, ride: rides.lists[clip.id])) }
            trackList.addChild(node)
        }
        root.addChild(trackList)

        let markerList = element("markers")
        for marker in sortedMarkers {
            let node = element(
                "marker", ("id", marker.id.rawValue), ("name", marker.name),
                ("position", marker.position.description), ("kind", marker.kind.rawValue))
            // Each field is written only with a value, so a marker with neither keeps its old text.
            if let url = marker.url { add(("url", url.text), to: node) }
            if let image = marker.image { add(("image", image.name), to: node) }
            markerList.addChild(node)
        }
        root.addChild(markerList)
        if !episode.isEmpty { root.addChild(episodeElement(episode)) }
        if !transcripts.isEmpty { root.addChild(transcriptsElement()) }
        if !exportPresets.isEmpty { root.addChild(exportPresetsElement()) }
        if !bins.isEmpty { root.addChild(binsElement(rides: rides.byValue)) }

        if let recording {
            let node = element(
                "recording", ("take", String(recording.take)), ("playheadFrame", recording.playheadFrame.description),
                ("takeStartHostTimeNanos", String(recording.takeStartHostTimeNanos)))
            if recording.isPreRoll { add(("preRoll", "true"), to: node) }
            for track in recording.armedTracks { node.addChild(element("arm", ("track", track.rawValue))) }
            root.addChild(node)
        }

        let document = XMLDocument(rootElement: root)
        document.characterEncoding = "UTF-8"
        document.version = "1.0"
        return document
    }
}

extension Session {
    /// `<transcripts>` (decision 0055): one reference per transcript, loaded or not. The words
    /// are in `Transcripts/<file>.xml`.
    fileprivate func transcriptsElement() -> XMLElement {
        let list = element("transcripts")
        for transcript in transcripts.values.sorted(by: { $0.id < $1.id }) {
            list.addChild(
                element(
                    "transcript", ("id", transcript.id.description), ("name", transcript.name),
                    ("file", transcript.file.description)))
        }
        return list
    }

    /// `<exportPresets>` (decision 0080): one `<preset>` for each session preset, in list order,
    /// with `bits` or `bitRate` by format and `loudness` only with a target.
    fileprivate func exportPresetsElement() -> XMLElement {
        let list = element("exportPresets")
        for preset in exportPresets {
            let options = preset.options
            let node = element("preset", ("name", preset.name.text), ("format", options.format.fileToken))
            switch options.format {
            case .wav(let bits), .flac(let bits): add(("bits", String(bits.rawValue)), to: node)
            case .aac(let rate), .mp3(let rate): add(("bitRate", String(rate.rawValue)), to: node)
            case .floatCAF: preconditionFailure("PresetOptions refuses .floatCAF")
            }
            add(("channels", options.layout.rawValue), to: node)
            add(("rate", options.rate.fileToken), to: node)
            if let loudness = options.loudness { add(("loudness", loudness.rawValue), to: node) }
            list.addChild(node)
        }
        return list
    }
}

extension Session {
    /// `<rides>` (decision 0060): one `<ride id="r<n>">` for each distinct ride list, numbered from 1 in
    /// track and clip order, then in bin, item, lane, and clip order, and the number of the list of each
    /// track clip with a ride point. A bin clip keeps the ID of its source clip, so `byValue` gives the
    /// number of the list of a bin clip by its ride. The text is the `<frame> <gain>` pairs with one
    /// space between numbers, each gain in `text(_:)`.
    fileprivate func rideLists() -> (lists: [ClipID: Int], byValue: [GainEnvelope: Int], element: XMLElement) {
        var distinct: [GainEnvelope] = []
        var lists: [ClipID: Int] = [:]
        for track in tracks {
            for clip in track.clips where !clip.ride.isEmpty {
                if let index = distinct.lastIndex(of: clip.ride) {
                    lists[clip.id] = index + 1
                } else {
                    distinct.append(clip.ride)
                    lists[clip.id] = distinct.count
                }
            }
        }
        var byValue: [GainEnvelope: Int] = [:]
        for lane in bins.lazy.flatMap(\.items).flatMap(\.lanes) {
            for clip in lane.clips where !clip.ride.isEmpty && byValue[clip.ride] == nil {
                if let index = distinct.firstIndex(of: clip.ride) {
                    byValue[clip.ride] = index + 1
                } else {
                    distinct.append(clip.ride)
                    byValue[clip.ride] = distinct.count
                }
            }
        }
        let node = element("rides")
        for (index, ride) in distinct.enumerated() {
            var bytes: [UInt8] = []
            bytes.reserveCapacity(ride.points.count * 16)
            for point in ride.points {
                if !bytes.isEmpty { bytes.append(32) }
                bytes += point.frame.description.utf8
                bytes.append(32)
                bytes += text(point.gain.dB).utf8
            }
            let list = XMLElement(name: "ride", stringValue: String(decoding: bytes, as: UTF8.self))
            add(("id", "r\(index + 1)"), to: list)
            node.addChild(list)
        }
        return (lists, byValue, node)
    }
}

/// The `<clip>` of a track clip or of a bin clip, with `ride="r<ride>"` when `ride` is not nil.
func clipElement(_ clip: Clip, ride: Int?) -> XMLElement {
    let node = element(
        "clip", ("id", clip.id.rawValue), ("file", clip.file.rawValue), ("start", clip.start.description),
        ("offset", clip.offset.description), ("length", clip.length.description), ("gain", text(clip.gain.dB)))
    // A fade of 0 is not written, so a clip with no fade keeps its version 1 text (0035).
    if clip.fades.fadeIn != .zero { add(("fadeIn", clip.fades.fadeIn.description), to: node) }
    if clip.fades.fadeOut != .zero { add(("fadeOut", clip.fades.fadeOut.description), to: node) }
    // A crossfade of 0 is not written either, so a clip with none keeps its old text (0036).
    if clip.crossfades.start != .zero { add(("crossfadeIn", clip.crossfades.start.description), to: node) }
    if clip.crossfades.end != .zero { add(("crossfadeOut", clip.crossfades.end.description), to: node) }
    if let ride { add(("ride", "r\(ride)"), to: node) }
    if !clip.envelope.isEmpty {
        let envelope = element("envelope")
        for point in clip.envelope.points {
            envelope.addChild(element("point", ("frame", point.frame.description), ("gain", text(point.gain.dB))))
        }
        node.addChild(envelope)
    }
    return node
}

/// `<match amount reference curve target>` (decision 0074 D4), each list number in `Double.description`,
/// and `bypassed="true"` only on a bypassed match.
private func matchElement(_ match: VoiceMatch) -> XMLElement {
    let list = { (values: [Double]) in values.map(\.description).joined(separator: " ") }
    let node = element(
        "match", ("amount", String(match.amount.percent)), ("reference", match.reference),
        ("curve", list(match.curve.decibels)), ("target", list(match.targetPowers)))
    if match.isBypassed { add(("bypassed", "true"), to: node) }
    return node
}

/// `<eq highPass low mid high>` (decision 0083 D6): a band is its shape word, whole Hz, and the gain in
/// tenths, then the Q in hundredths for a peak. `highPass` is written only when on, and
/// `bypassed="true"` only on a bypassed EQ.
private func eqElement(_ eq: TrackEQ) -> XMLElement {
    func band(_ band: TrackEQ.Band) -> String {
        let common = "\(band.hertz) \(decimal(band.gain.tenths, places: 1))"
        switch band.shape {
        case .shelf: return "shelf \(common)"
        case .peak(let q): return "peak \(common) \(decimal(q.hundredths, places: 2))"
        }
    }
    let node = element("eq")
    if let highPass = eq.highPass { add(("highPass", String(highPass.hertz)), to: node) }
    let mid = eq.mid
    let midText = "\(mid.hertz) \(decimal(mid.gain.tenths, places: 1)) \(decimal(mid.q.hundredths, places: 2))"
    add(("low", band(eq.low)), to: node)
    add(("mid", midText), to: node)
    add(("high", band(eq.high)), to: node)
    if eq.isBypassed { add(("bypassed", "true"), to: node) }
    return node
}

/// `steps` with `places` decimals, from the digits of the whole number: -5 and 1 place give "-0.5",
/// 70 and 2 places give "0.70".
private func decimal(_ steps: Int, places: Int) -> String {
    var digits = String(steps.magnitude)
    if digits.count <= places { digits = String(repeating: "0", count: places + 1 - digits.count) + digits }
    digits.insert(".", at: digits.index(digits.endIndex, offsetBy: -places))
    return steps < 0 ? "-" + digits : digits
}

/// `<origin source offset gain>` (decision 0057), with one element for each effect, in chain order.
private func originElement(_ origin: RenderOrigin) -> XMLElement {
    let node = element(
        "origin", ("source", origin.source.rawValue), ("offset", origin.offset.description),
        ("gain", text(origin.addedGain.dB)))
    for effect in origin.treatment.effects {
        switch effect {
        case .declip(let declip): node.addChild(element("declip", ("percent", String(declip.percent))))
        case .rumble(let rumble): node.addChild(element("rumble", ("hz", String(rumble.hertz))))
        case .hum(let hertz): node.addChild(element("hum", ("hz", String(hertz.rawValue))))
        case .noise(let amount): node.addChild(element("noise", ("decibels", String(amount.decibels))))
        case .deess(let deess):
            node.addChild(element("deess", ("hz", String(deess.hertz)), ("decibels", String(deess.decibels))))
        }
    }
    return node
}

/// `<episode>` (decision 0045): each set field as an attribute, and `summary` and `notes` as
/// element text, which keeps line breaks and tabs.
private func episodeElement(_ episode: Episode) -> XMLElement {
    let node = element("episode")
    let attributes: [(String, String?)] = [
        ("title", episode.title?.text), ("show", episode.show?.text), ("author", episode.author?.text),
        ("number", episode.number?.description), ("season", episode.season?.description),
        ("date", episode.date?.description), ("language", episode.language?.code),
        ("copyright", episode.copyright?.text), ("explicit", episode.explicit ? "true" : nil),
        ("episodeURL", episode.episodeURL?.text), ("feedURL", episode.feedURL?.text), ("guid", episode.guid?.text),
        ("artwork", episode.artwork?.name),
    ]
    for case (let name, let value?) in attributes { add((name, value), to: node) }
    for (name, value) in [("summary", episode.summary?.text), ("notes", episode.notes?.text)] {
        if let value { node.addChild(XMLElement(name: name, stringValue: value)) }
    }
    return node
}

func element(_ name: String, _ attributes: (String, String)...) -> XMLElement {
    let node = XMLElement(name: name)
    for attribute in attributes { add(attribute, to: node) }
    return node
}

private func add(_ attribute: (name: String, value: String), to element: XMLElement) {
    let node = XMLNode(kind: .attribute)
    node.name = attribute.name
    node.stringValue = attribute.value
    element.addAttribute(node)
}

/// Whole numbers without a decimal point ("0", "48000"); other values in the shortest text that
/// reads back to the same `Double` ("48000.37").
private func text(_ value: Double) -> String {
    if value == value.rounded(), abs(value) < 1e15 { return String(Int(value)) }
    return String(value)
}
