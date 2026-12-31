import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

#if DEBUG
    /// The end of a job of the window (decision 0065): the banner, what VoiceOver says, and the bounce in the Dock.
    extension TranscribeWindowTests {
        @MainActor final class Bounces { var count = 0 }

        /// What the user does while the engine holds.
        enum Step: Sendable {
            case cancel, close
            case remove([TrackID])
        }

        /// One end of the job over Host, Producer, Room, and Guest.
        struct End: Sendable, CustomTestStringConvertible {
            let testDescription: String
            /// Three tracks have words and a take stopped the job, so the last job is Transcribe Again on Guest.
            var again = false
            /// The results of the engine calls of the last job. A call with no result gives words.
            var results: EngineResults = [:]
            /// The engine call of the last job that holds while the user does `step`.
            var hold = Int.max
            var step: Step?
            var shows = false
            var front = false
            /// The banner of the result, in English. Empty: no banner.
            var lines: [String] = []
            /// The keys of each announcement.
            var heard: [[L10n]] = []
            var bounces = 1
            var alerts = false
            /// The last line of an alert that has one.
            var stopLine: String?
        }

        nonisolated static let ends: [End] = {
            let done = "Transcription finished."
            let some = "3 of 4 tracks transcribed."
            let guest = "No words found on Guest."
            let kept = "Finished tracks keep their words. Not transcribed: "
            let fault = TranscribeError.engine(code: 7)
            let noWords = Result<[TimedWord], TranscribeError>.success([])
            return [
                End(testDescription: "all tracks", lines: [done], heard: [[.transcribeDone]]),
                End(testDescription: "all tracks, the tab in view", shows: true, heard: [[.transcribeDone]]),
                End(
                    testDescription: "all tracks, the app in front", front: true, lines: [done],
                    heard: [[.transcribeDone]], bounces: 0),
                End(
                    testDescription: "some tracks", results: [4: noWords], lines: [some, guest],
                    heard: [[.transcribeDoneSome, .transcribeNoWordsTracks]]),
                End(
                    testDescription: "no track", results: [1: noWords, 2: noWords, 3: noWords, 4: noWords],
                    lines: ["No words found on Host, Producer, Room, and Guest."], heard: [[.transcribeNoWordsTracks]]),
                End(
                    testDescription: "cancel", hold: 2, step: .cancel, heard: [[.transcribeCanceledTracks]], bounces: 0),
                End(
                    testDescription: "cancel after a track with no words", results: [1: noWords], hold: 2,
                    step: .cancel, lines: ["No words found on Host."],
                    heard: [[.transcribeCanceledTracks], [.transcribeNoWordsTracks]], bounces: 0),
                End(
                    testDescription: "a file fault", results: [4: .failure(.audioRead(file: "f4.wav", errno: 5))],
                    lines: [some], heard: [[.transcribeDoneSome]], alerts: true),
                End(
                    testDescription: "a fault that stops the job", results: [2: .failure(fault)], alerts: true,
                    stopLine: kept + "Producer, Room, and Guest"),
                End(testDescription: "the window closes", hold: 2, step: .close, bounces: 0),
                End(
                    testDescription: "a waiting track goes", hold: 1, step: .remove(["t4"]), lines: [done],
                    heard: [[.transcribeDone]]),
                End(
                    testDescription: "the track of the engine goes", results: [1: noWords], hold: 1,
                    step: .remove(["t1"]), lines: [done], heard: [[.transcribeDone]]),
                End(
                    testDescription: "each track goes", hold: 1, step: .remove(["t1", "t2", "t3", "t4"]), bounces: 0),
                End(
                    testDescription: "Transcribe Again", again: true, results: [1: noWords], lines: [some, guest],
                    heard: [[.transcribeDoneSome, .transcribeNoWordsTracks]]),
                End(
                    testDescription: "Transcribe Again, cancel", again: true, hold: 1, step: .cancel,
                    heard: [[.transcribeCanceledTracks]], bounces: 0),
                End(
                    testDescription: "Transcribe Again, a fault", again: true, results: [1: .failure(fault)],
                    alerts: true, stopLine: kept + "Guest"),
            ]
        }()

        /// Four tracks, each with a file of its own.
        nonisolated static func fourTracks(_ package: URL) throws {
            var session = try Session(contentsOf: package)
            try session.removeClips(["c2"])
            for n in 2...4 {
                let (track, file) = (TrackID("t\(n)"), FileID("f\(n)"))
                try writeClip("f\(n).wav", Array(repeating: 0, count: 144_000), in: package)
                try session.addFile(AudioFile(id: file, path: "f\(n).wav", layout: .mono, length: 144_000))
                if n > 2 { try session.addTrack(track, name: "T\(n)", layout: .mono) }
                try session.place(
                    Clip(id: ClipID("c\(n)"), file: file, start: 0, offset: 0, length: 144_000), on: track)
            }
            try session.write(to: package)
        }

        static let fourRequest = TranscribeRequest(
            tracks: [("t1", "Host"), ("t2", "Producer"), ("t3", "Room"), ("t4", "Guest")].map {
                TranscribeRequest.Item(id: TrackID($0.0), name: $0.1)
            }, replace: [], language: .code("es"), choice: .code("es"), model: .catalog(.base))

        @Test(arguments: Self.ends) func eachEndSaysWhatHappened(_ end: End) async throws {
            let (model, studio) = try await open(change: Self.fourTracks)
            if end.shows { model.showTranscript() }
            let (bounces, heard) = (Bounces(), Heard())
            model.attention = ConsentAttention(
                isActive: { end.front }, request: { 0 }, cancel: { _ in }, inform: { bounces.count += 1 })
            model.chrome?.announce = { text, _ in heard.texts.append(text) }
            if end.again { try await stopAtGuest(model, studio, bounces: bounces, heard: heard) }

            let hold = Gate(at: end.hold)
            defer { hold.open() }
            studio.environment.transcribe = Self.engine(
                calls: EngineCalls(initialState: []), results: end.results, hold: hold)
            if end.again { model.transcribeAgain() } else { model.start(Self.fourRequest) }
            var closing: Task<Void, Never>?
            if let step = end.step {
                await until("the engine holds") { hold.isHeld }
                switch step {
                case .cancel: model.cancelTranscribe()
                case .remove(let tracks):
                    try studio.edit(ripple: false) { session throws(SessionError) in
                        for track in tracks { try session.removeTrack(track) }
                    }
                case .close:
                    closing = Task { await model.close() }
                    await until("the close starts") { if case .open = model.phase { false } else { true } }
                }
                hold.open()
            }
            await jobEnds(model)
            await closing?.value
            await until("the window shows the banners") { model.chrome == nil || model.shown.banners == banners(model) }

            let table = try stringsTable("en")
            var lines: [String] = []
            if case .result(let result, _, _)? = model.transcribe.notice {
                lines = result.lines(locale: Locale(identifier: "en_US")) { table[$0.rawValue] ?? $0.rawValue }
            }
            #expect(lines == end.lines)
            #expect(
                (closing == nil ? banners(model).map(\.kind) : [])
                    == (end.lines.isEmpty ? [] : [WindowBanner.Kind.info]))
            #expect(heard.texts == end.heard.map { $0.map(\.text).joined(separator: " ") })
            #expect(bounces.count == end.bounces)
            var stopLine: String?
            if case .transcribeTracks(_, let rest, let kept?)? = model.alert {
                stopLine = rest.stopLine(kept: kept, locale: Locale(identifier: "en_US")) {
                    table[$0.rawValue] ?? $0.rawValue
                }
            }
            #expect((model.alert != nil) == end.alerts && stopLine == end.stopLine)
            await model.close()
        }

        /// The first job of Transcribe Again: three tracks get words, and a take stops the job at Guest, which
        /// gives the stop banner and no bounce.
        private func stopAtGuest(
            _ model: SessionWindow, _ studio: Studio, bounces: Bounces, heard: Heard
        ) async throws {
            let hold = Gate(at: 4)
            defer { hold.open() }
            studio.environment.transcribe = Self.engine(calls: EngineCalls(initialState: []), hold: hold)
            model.start(Self.fourRequest)
            await until("the engine holds at Guest") { hold.isHeld }
            studio.endReads(.take)
            hold.open()
            await jobEnds(model)
            await until("VoiceOver reads the stop") { heard.texts.contains(L10n.transcribeStopped.text) }
            #expect(banners(model).map(\.kind) == [WindowBanner.Kind.warning] && bounces.count == 0)
            heard.texts = []
        }
    }
#endif
