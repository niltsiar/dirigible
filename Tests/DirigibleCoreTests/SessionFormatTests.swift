import Foundation
import Testing

@testable import DirigibleCore

/// The `<debleed track decibels>` element of an `<origin>`, with one `<file id>` child for each
/// reference take file (decision 0087 D7, criterion C11 of run bleed-removal).
struct SessionFormatTests {
    /// A session with the track "t1", the mic take file "mic", the reference take files "ref 2" and
    /// "ref 1", and "mic RB", a debleed render of "mic" against them, in take order. No track has the
    /// reference ID "t2".
    static func debleeded(decibels: Int = 10, files: [FileID] = ["ref 2", "ref 1"]) throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        for id in ["mic", "ref 2", "ref 1"] as [FileID] {
            try session.addFile(AudioFile(id: id, path: "\(id.rawValue).wav", layout: .mono, length: 1_000_000))
        }
        let debleed = try #require(Debleed(reference: "t2", decibels: decibels, files: files))
        let origin = RenderOrigin(source: "mic", offset: 0, treatment: Treatment(.debleed(debleed)), addedGain: .zero)
        try session.addFile(
            AudioFile(id: "mic RB", path: "mic RB.wav", layout: .mono, length: 1_000_000, origin: origin))
        return session
    }
}
