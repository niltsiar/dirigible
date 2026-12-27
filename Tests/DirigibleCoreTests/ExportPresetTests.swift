import Foundation
import Testing

@testable import DirigibleCore

/// The export preset values and the edits of the preset list (decision 0080, E2 and E3).
struct ExportPresetTests {
    static let mp3 = try! PresetOptions(format: .mp3(.k128), layout: .mono, rate: .hz44100, loudness: .podcast)
    static let wav = try! PresetOptions(format: .wav(.bits16), layout: .stereo, rate: .session, loudness: nil)

    static func preset(_ name: String, _ options: PresetOptions = mp3) throws(SessionError) -> ExportPreset {
        ExportPreset(name: try PresetName(name), options: options)
    }

    static func names(_ session: Session) -> [String] { session.exportPresets.map(\.name.text) }

    /// A session read from a file whose `<exportPresets>` holds `presets`: the only way to a stored
    /// name that the edits refuse.
    static func stored(_ presets: String, version: Int = presetSessionVersion) throws -> Session {
        let list = "<exportPresets>\(presets)</exportPresets>"
        return try Session(xml: Data(document(version: String(version), recording: list).utf8))
    }

    static func element(_ name: String) -> String {
        #"<preset name="\#(name)" format="mp3" bitRate="128" channels="mono" rate="44100" loudness="podcast"/>"#
    }

    /// E3: an undo of an add, an edit, and a remove gives the list before each.
    @Test func undoRestoresTheList() throws {
        var history = History(Session(sampleRate: 48_000))
        try history.edit { (session: inout Session) throws(SessionError) in
            try session.setExportPreset(Self.preset("A"))
        }
        try history.edit { (session: inout Session) throws(SessionError) in
            try session.setExportPreset(Self.preset("B", Self.wav))
        }
        try history.edit { (session: inout Session) throws(SessionError) in
            try session.setExportPreset(Self.preset("A", Self.wav), replacing: PresetName("A"))
        }
        try history.edit { (session: inout Session) throws(SessionError) in
            try session.removeExportPreset(PresetName("B"))
        }
        #expect(history.session.exportPresets == [try Self.preset("A", Self.wav)])

        try history.undo()
        #expect(history.session.exportPresets == [try Self.preset("A", Self.wav), try Self.preset("B", Self.wav)])
        try history.undo()
        #expect(history.session.exportPresets == [try Self.preset("A"), try Self.preset("B", Self.wav)])
        try history.undo()
        #expect(history.session.exportPresets == [try Self.preset("A")])
        try history.undo()
        #expect(history.session.exportPresets.isEmpty)
    }

    /// E3: the list is the built-ins, then the session presets. The lookup folds the case and takes
    /// the first match with the session presets first, so a stored "Master" hides the built-in.
    @Test func theSessionPresetWinsTheLookup() throws {
        let session = try Self.stored(Self.element("Master") + Self.element("Show") + Self.element("show"))
        let master = try PresetName("Master")

        #expect(
            session.allExportPresets.map { $0.ref } == [
                .builtIn(.master), .builtIn(.podcast), .session(master), .session(try PresetName("Show")),
                .session(try PresetName("show")),
            ])
        #expect(session.exportPreset(named: "MASTER")?.ref == .session(master))
        #expect(session.exportPreset(named: "master")?.options == Self.mp3)
        #expect(session.exportPreset(named: "Podcast")?.ref == .builtIn(.podcast))
        #expect(session.exportPreset(named: "SHOW")?.ref == .session(try PresetName("Show")))
        #expect(session.exportPreset(named: "Feed") == nil)
        #expect(Session(sampleRate: 48_000).exportPreset(named: "master")?.ref == .builtIn(.master))
    }
}
