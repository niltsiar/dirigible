import DirigibleCore
import Foundation
import Testing

/// Golden tests of the two views of `info`. The JSON view is a contract with scripts and agents
/// (decision 0011). The session is written through the library, not the CLI.
struct InfoCommandTests {
    let package: TemporaryPackage

    init() throws {
        var session = Session(sampleRate: 48_000)
        try session.addCapture(
            Capture(
                id: "k1", deviceUID: "usb-1", deviceName: "USB Mic", hostTimeNanos: 123_456_789, sampleTime: 1234.5,
                nominalSampleRate: 48_000, measuredSampleRate: 48_000.1, latency: 12, resampledFromRate: 44_100,
                driftCorrected: false))
        try session.addFile(AudioFile(id: "f1", path: "host-1.wav", layout: .mono, length: 480_000, capture: "k1"))
        try session.addFile(AudioFile(id: "f2", path: "guest.wav", layout: .stereo, length: 1000))
        try session.addTrack("host", name: "Host", layout: .mono)
        try session.setGain(Gain(dB: -3.5)!, track: "host")
        try session.setRoute(Route.device(uid: "BuiltIn", channels: .mono(1)), track: "host")
        try session.place(Clip(id: "c1", file: "f1", start: 0, offset: 0, length: 480_000), on: "host")
        try session.split("c1", at: 96_000)
        try session.setGain(Gain(dB: -6)!, clip: "c1@96000")
        try session.addTrack("guest", name: "Guest", layout: .stereo)
        try session.place(Clip(id: "c3", file: "f2", start: 0, offset: 0, length: 1000), on: "guest")
        try session.setMarker(Marker(id: "m1", name: "Note", position: 96_000, kind: .marker))
        try session.setMarker(Marker(id: "m2", name: "Intro", position: 48_000, kind: .chapter))
        try session.setRecording(
            Recording(take: 2, playheadFrame: 0, takeStartHostTimeNanos: 987_654_321, armedTracks: ["host"]))
        package = try TemporaryPackage(session)
    }

    @Test func infoPrintsTheText() async throws {
        let expected = """
            Show.dirigible: 48000 Hz
            track host "Host" mono -3.5 dB route "BuiltIn" 1
              clip c1 file f1 start 0 offset 0 length 96000 0.0 dB
              clip c1@96000 file f1 start 96000 offset 96000 length 384000 -6.0 dB
            track guest "Guest" stereo 0.0 dB
              clip c3 file f2 start 0 offset 0 length 1000 0.0 dB
            file f1 "host-1.wav" mono length 480000 capture k1 media missing
            file f2 "guest.wav" stereo length 1000 media missing
            capture k1 "USB Mic" device "usb-1" host time 123456789 sample time 1234.5 rate 48000.0 \
            measured 48000.1 latency 12 resampled from 44100.0 drift not corrected
            marker m2 "Intro" chapter at 48000
            marker m1 "Note" marker at 96000
            recording take 2 at 0 host time 987654321 armed host

            """
        #expect(try await dirigible("info", package.path) == CLIResult(status: 0, stdout: expected, stderr: ""))
    }

    @Test func infoPrintsTheJSON() async throws {
        let expected = """
            {
              "captures" : [
                {
                  "deviceName" : "USB Mic",
                  "deviceUID" : "usb-1",
                  "driftCorrected" : false,
                  "hostTimeNanos" : 123456789,
                  "id" : "k1",
                  "latency" : 12,
                  "measuredSampleRate" : 48000.1,
                  "nominalSampleRate" : 48000,
                  "resampledFromRate" : 44100,
                  "sampleTime" : 1234.5
                }
              ],
              "files" : [
                {
                  "capture" : "k1",
                  "id" : "f1",
                  "layout" : "mono",
                  "length" : 480000,
                  "media" : "missing",
                  "path" : "host-1.wav"
                },
                {
                  "id" : "f2",
                  "layout" : "stereo",
                  "length" : 1000,
                  "media" : "missing",
                  "path" : "guest.wav"
                }
              ],
              "markers" : [
                {
                  "id" : "m2",
                  "kind" : "chapter",
                  "name" : "Intro",
                  "position" : 48000
                },
                {
                  "id" : "m1",
                  "kind" : "marker",
                  "name" : "Note",
                  "position" : 96000
                }
              ],
              "recording" : {
                "armedTracks" : [
                  "host"
                ],
                "playheadFrame" : 0,
                "take" : 2,
                "takeStartHostTimeNanos" : 987654321
              },
              "sampleRate" : 48000,
              "tracks" : [
                {
                  "clips" : [
                    {
                      "file" : "f1",
                      "gain" : 0,
                      "id" : "c1",
                      "length" : 96000,
                      "offset" : 0,
                      "start" : 0
                    },
                    {
                      "file" : "f1",
                      "gain" : -6,
                      "id" : "c1@96000",
                      "length" : 384000,
                      "offset" : 96000,
                      "start" : 96000
                    }
                  ],
                  "gain" : -3.5,
                  "id" : "host",
                  "layout" : "mono",
                  "name" : "Host",
                  "pan" : 0,
                  "route" : {
                    "channels" : [
                      1
                    ],
                    "device" : "BuiltIn"
                  }
                },
                {
                  "clips" : [
                    {
                      "file" : "f2",
                      "gain" : 0,
                      "id" : "c3",
                      "length" : 1000,
                      "offset" : 0,
                      "start" : 0
                    }
                  ],
                  "gain" : 0,
                  "id" : "guest",
                  "layout" : "stereo",
                  "name" : "Guest",
                  "pan" : 0
                }
              ],
              "version" : 1
            }

            """
        #expect(
            try await dirigible("info", package.path, "--json") == CLIResult(status: 0, stdout: expected, stderr: ""))
    }

    /// `--compact` keeps `markers`, `sampleRate`, and `tracks`; it needs `--json`.
    @Test func infoJSONCompact() async throws {
        let expected = """
            {
              "markers" : [
                {
                  "id" : "m2",
                  "kind" : "chapter",
                  "name" : "Intro",
                  "position" : 48000
                },
                {
                  "id" : "m1",
                  "kind" : "marker",
                  "name" : "Note",
                  "position" : 96000
                }
              ],
              "sampleRate" : 48000,
              "tracks" : [
                {
                  "clips" : [
                    {
                      "file" : "f1",
                      "gain" : 0,
                      "id" : "c1",
                      "length" : 96000,
                      "offset" : 0,
                      "start" : 0
                    },
                    {
                      "file" : "f1",
                      "gain" : -6,
                      "id" : "c1@96000",
                      "length" : 384000,
                      "offset" : 96000,
                      "start" : 96000
                    }
                  ],
                  "gain" : -3.5,
                  "id" : "host",
                  "layout" : "mono",
                  "name" : "Host",
                  "pan" : 0,
                  "route" : {
                    "channels" : [
                      1
                    ],
                    "device" : "BuiltIn"
                  }
                },
                {
                  "clips" : [
                    {
                      "file" : "f2",
                      "gain" : 0,
                      "id" : "c3",
                      "length" : 1000,
                      "offset" : 0,
                      "start" : 0
                    }
                  ],
                  "gain" : 0,
                  "id" : "guest",
                  "layout" : "stereo",
                  "name" : "Guest",
                  "pan" : 0
                }
              ]
            }

            """
        #expect(
            try await dirigible("info", package.path, "--json", "--compact")
                == CLIResult(status: 0, stdout: expected, stderr: ""))
        let text = try await dirigible("info", package.path, "--compact")
        #expect(text.status == 64 && text.stdout.isEmpty && text.stderr.contains("--compact"), "\(text)")
    }

    /// A2: `info` shows an app route, and `info --json` shows the session version.
    @Test func infoShowsAnAppRouteAndVersion2() async throws {
        try package.edit { try $0.setRoute(.app(bundleID: "us.zoom.xos"), track: "guest") }
        let json = try await dirigible("info", package.path, "--json")
        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.stdout.utf8)) as? [String: Any])
        #expect(object["version"] as? Int == 2, "the session version")
        let tracks = try #require(object["tracks"] as? [[String: Any]])
        #expect(tracks.last?["route"] as? [String: String] == ["app": "us.zoom.xos"], "the app route")
        let text = try await dirigible("info", package.path)
        #expect(text.stdout.contains("track guest \"Guest\" stereo 0.0 dB route app \"us.zoom.xos\"\n"), "text")
    }

    /// Run 2026-10-11-chapters-in-file, C8: the text and the JSON show the URL and the image of a
    /// marker; a marker with neither has no new key.
    @Test func infoShowsAMarkerURLAndImage() async throws {
        let image = try ArtworkName("0B3C5B2E-6F1A-4D2B-9E57-1C8F2A9D4E60.jpg")
        try package.edit { session in
            try session.setMarker(
                Marker(
                    id: "m2", name: "Intro", position: 48_000, kind: .chapter, url: try WebURL("https://example.com/i"),
                    image: image))
        }
        let text = try await dirigible("info", package.path)
        #expect(
            text.stdout.contains(
                "marker m2 \"Intro\" chapter at 48000 url \"https://example.com/i\" image \"\(image.path)\"\n"),
            "\(text.stdout)")
        #expect(text.stdout.contains("marker m1 \"Note\" marker at 96000\n"))
        let json = try await dirigible("info", package.path, "--json")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(json.stdout.utf8)) as? [String: Any])
        let markers = try #require(root["markers"] as? [[String: Any]])
        #expect(markers[0]["url"] as? String == "https://example.com/i" && markers[0]["image"] as? String == image.path)
        #expect(markers[1]["url"] == nil && markers[1]["image"] == nil)
    }
}

/// The sync state in `info`, `info --json`, and `info --json --compact` (decision 0061, C6).
struct SessionViewTests {
    /// The keys of the sync state in the JSON of `info`.
    struct SyncView: Decodable, Equatable {
        struct Take: Decodable, Equatable {
            let take: Int
            let state: String
            let offset: Int?
            let from: Int?
            let shifts: Int?
        }
        struct Fault: Decodable, Equatable {
            let file: String
            let errno: Int32
        }
        let takeSync: [Take]?
        let takeSyncFaults: [Fault]?
    }

    func json(_ package: TemporaryPackage, _ flags: String...) async throws -> SyncView {
        let result = try await package.run(["info", "PKG", "--json"] + flags)
        try #require(result.status == 0, "\(result)")
        return try JSONDecoder().decode(SyncView.self, from: Data(result.stdout.utf8))
    }

    func syncLines(_ package: TemporaryPackage) async throws -> [String] {
        let result = try await package.run("info", "PKG")
        try #require(result.status == 0, "\(result)")
        return result.stdout.split(separator: "\n").map(String.init).filter { $0.hasPrefix("sync ") }
    }

    @Test func takeSyncKeyAndInfoLine() async throws {
        let package = try TakeMapCommandTests.twoTakes()
        let inSync = SyncView(
            takeSync: [
                .init(take: 1, state: "inSync", offset: 0, from: nil, shifts: nil),
                .init(take: 2, state: "inSync", offset: 480_000, from: nil, shifts: nil),
            ], takeSyncFaults: nil)

        #expect(
            try await syncLines(package) == [
                "sync take 1 in sync, offset 0.000 s (0 frames)",
                "sync take 2 in sync, offset 10.000 s (480000 frames)",
            ])
        #expect(try await json(package) == inSync)
        #expect(try await json(package, "--compact") == inSync)

        // A second clip of the take 1 file at 100 000 on t2: shift 100 000 against 0.
        var session = try package.read()
        try session.place(Clip(id: "copy", file: "take1-1-1", start: 100_000, offset: 0, length: 1000), on: "t2")
        try session.write(to: package.url)
        #expect(
            try await syncLines(package) == [
                "sync take 1 broken from 0:00:02.083 (100000), 2 shifts",
                "sync take 2 in sync, offset 10.000 s (480000 frames)",
            ])
        #expect(
            try await json(package).takeSync?.first
                == .init(take: 1, state: "broken", offset: nil, from: 100_000, shifts: 2))
    }

    /// C2: `info` still answers with anchors that do not read (take 2 and a pruned take 3), says
    /// which ones, and keeps the state of each take whose anchor reads.
    @Test func eachAnchorFaultIsALineAndAnEntry() async throws {
        let package = try TakeMapCommandTests.twoTakes()
        let pruned = package.url.appending(path: "Capture/take3.anchor")
        try Data().write(to: pruned)
        let anchors = [package.url.appending(path: "Capture/take2.anchor"), pruned]
        for anchor in anchors { chmod(anchor.path, 0o000) }
        defer { for anchor in anchors { chmod(anchor.path, 0o644) } }

        #expect(
            try await syncLines(package) == [
                "sync take 1 in sync, offset 0.000 s (0 frames)",
                "sync anchor file unreadable: Capture/take2.anchor (errno 13)",
                "sync anchor file unreadable: Capture/take3.anchor (errno 13)",
            ])
        let faults = SyncView(
            takeSync: [.init(take: 1, state: "inSync", offset: 0, from: nil, shifts: nil)],
            takeSyncFaults: [2, 3].map { .init(file: "Capture/take\($0).anchor", errno: EACCES) })
        #expect(try await json(package) == faults)
        #expect(try await json(package, "--compact") == faults)
    }

    /// A `Capture/` that does not list stops the open: the item check of the open cannot see its
    /// entries. The text names `Capture`, because `session.xml` reads.
    @Test func anUnreadableCaptureFolderStopsInfo() async throws {
        let package = try TakeMapCommandTests.twoTakes()
        let capture = package.url.appending(path: "Capture")
        chmod(capture.path, 0o000)
        defer { chmod(capture.path, 0o755) }

        #expect(
            try await package.run("info", "PKG")
                == CLIResult(
                    status: 2, stdout: "",
                    stderr: "Error: cannot read \(package.path)/Capture: Permission denied.\n"))
    }

    /// No take file, so no sync key and no line, also with an anchor that does not read.
    @Test func noTakeAudioGivesNoSyncLine() async throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        let package = try TemporaryPackage(session)
        let capture = package.url.appending(path: "Capture")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        let anchor = capture.appending(path: "take1.anchor")
        try Data("anchor".utf8).write(to: anchor)
        chmod(anchor.path, 0o000)
        defer { chmod(anchor.path, 0o644) }

        #expect(try await syncLines(package) == [])
        #expect(try await json(package) == SyncView(takeSync: nil, takeSyncFaults: nil))
    }
}
