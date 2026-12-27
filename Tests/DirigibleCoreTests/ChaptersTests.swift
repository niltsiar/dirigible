import Foundation
import Testing

@testable import DirigibleCore

/// The Podcasting 2.0 JSON Chapters 1.2.0 file of the chapter markers in a range (run
/// 2026-10-09-chapters-export, criteria C1 to C8).
struct ChaptersTests {
    /// The chapters of the JSON as plain objects, through `JSONSerialization`.
    static func chapters(_ data: Data) throws -> [[String: Any]] {
        let file = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(file["chapters"] as? [[String: Any]])
    }

    static func startTimes(_ data: Data) throws -> [Double] {
        try chapters(data).map { try #require($0["startTime"] as? Double) }
    }

    static func session(rate: Int = 48_000, _ markers: [(String, Frames, Marker.Kind)]) throws -> Session {
        var session = Session(sampleRate: rate)
        for (name, position, kind) in markers {
            try session.setMarker(Marker(id: MarkerID(name), name: name, position: position, kind: kind))
        }
        return session
    }

    /// C5. The fields and types of JSON Chapters 1.2.0; the spec has no official JSON Schema (U11).
    /// Control: a `startTime` written as a string fails.
    @Test func fieldsAndTypesFollowSpec120() throws {
        let session = try Self.session([("one", 0, .chapter), ("two", 48_000, .chapter), ("three", 100_001, .chapter)])
        let data = try session.chaptersJSON(in: 0..<480_000, imageStem: "")
        let file = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(file.keys) == ["version", "chapters"])
        #expect(file["version"] as? String == "1.2.0")
        let chapters = try #require(file["chapters"] as? [[String: Any]])
        let allowed: Set = ["startTime", "endTime", "title", "img", "url", "toc", "location"]
        var last = -1.0
        for chapter in chapters {
            #expect(Set(chapter.keys).isSubset(of: allowed))
            let start = try #require(chapter["startTime"] as? NSNumber)
            #expect(CFGetTypeID(start) != CFBooleanGetTypeID(), "startTime is a number, not a boolean")
            #expect(start.doubleValue >= 0 && start.doubleValue >= last, "startTime is 0 or more and does not go down")
            last = start.doubleValue
            #expect(chapter["title"] is String)
            if let toc = chapter["toc"] { #expect(CFGetTypeID(toc as CFTypeRef) == CFBooleanGetTypeID()) }
            if let end = chapter["endTime"] { #expect(end is NSNumber) }
        }
        #expect(chapters.count == 3)
    }

    /// C8. A ripple delete of 2 s on the speech track "a" only; the music on "s" is out of scope.
    /// The chapter at 10 s moves to 8 s (Rule M of decision 0037).
    @Test func chaptersFollowARippleWithTheMusicOutOfScope() throws {
        var session = try editFixture()
        try session.place(Clip(id: "speech", file: "f", start: 0, offset: 0, length: 480_000), on: "a")
        try session.place(Clip(id: "music", file: "g", start: 0, offset: 0, length: 480_000), on: "s")
        try session.setMarker(Marker(id: "c", name: "c", position: 480_000, kind: .chapter))
        try session.rippleDelete(96_000..<192_000, on: ["a"], naming: [])
        #expect(session.markers["c"]?.position == 384_000)
        #expect(try Self.startTimes(session.chaptersJSON(in: 0..<session.end, imageStem: "")) == [8])
    }
}
