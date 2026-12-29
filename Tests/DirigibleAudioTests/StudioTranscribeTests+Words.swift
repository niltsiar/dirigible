import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

#if DEBUG
    /// Undo and other words during a job over a list of tracks (decision 0065 D5): C6, C17, and C18.
    @MainActor
    struct StudioTranscribeWordsTests {
        typealias T = StudioTranscribeTests
        typealias Tracks = StudioTranscribeTracksTests

        enum Exit: CaseIterable { case cancel, take, fault }

        /// One gate for each engine call of `record`: call n holds at its end turn until gate n opens.
        static func hold(_ studio: Studio, _ record: EngineRecord, _ gates: [AsyncGate]) {
            studio.environment.transcribeWorkDone = {
                let call = record.calls
                if call <= gates.count { await gates[call - 1].wait() }
            }
        }

        static func rename(_ studio: Studio, to name: String) throws {
            try studio.edit(ripple: false) { session throws(SessionError) in try session.renameTrack("t1", to: name) }
        }

        /// Adds the word "cue" at 0.5 s of the timeline to `track`.
        static func importCue(_ studio: Studio, on track: TrackID) throws {
            let file = try TranscriptFile(data: Data(#"{"words":[{"word":"cue","start":0.5,"end":0.6}]}"#.utf8))
            try studio.edit(ripple: false) { session throws(SessionError) in
                _ = try session.importTranscript(file, name: "import", track: track, at: 0)
            }
        }

        static func texts(_ studio: Studio, _ track: TrackID) -> [String] {
            studio.session.words(on: [track]).map(\.text)
        }

        /// C17: at the entry of track 1, Undo is off. An edit after it can be undone and made again. After the
        /// job, Undo takes back each entry.
        @Test func noUndoRemovesAFinishedTrack() async throws {
            let fixture = try await Tracks.make()
            let (record, gates) = (EngineRecord(), [AsyncGate(), AsyncGate()])
            defer { for gate in gates { gate.open() } }
            let studio = try await T.open(fixture.package, engine: Tracks.engine(record: record))
            Self.hold(studio, record, gates)
            let name = { studio.session.track("t1")?.name }
            let job = Tracks.job(studio, ["t1", "t2"])
            await gates[0].entered()
            try Self.rename(studio, to: "first")
            gates[0].open()
            await gates[1].entered()

            #expect(!studio.canUndo)
            try studio.undo()
            #expect(Tracks.spoken(studio.session) == ["t1"] && name() == "first")
            try Self.rename(studio, to: "second")
            try studio.undo()
            #expect(name() == "first" && !studio.canUndo)
            try studio.redo()
            #expect(name() == "second" && studio.canUndo)
            gates[1].open()

            #expect(try await job.value.get().done.map(\.track) == ["t1", "t2"])
            #expect(Tracks.spoken(studio.session) == ["t1", "t2"])
            try studio.undo()
            #expect(Tracks.spoken(studio.session) == ["t1"] && name() == "second")
            try studio.undo()
            #expect(name() == "first")
            try studio.undo()
            #expect(Tracks.spoken(studio.session).isEmpty && name() == "first")
            try studio.undo()
            #expect(name() == "t1" && !studio.canUndo)
            await studio.settle()
        }

        /// C17: after each end of the job in track 2, Undo takes back track 1 and then the edit before it.
        @Test(arguments: Exit.allCases) func eachExitGivesUndoBack(exit: Exit) async throws {
            let fixture = try await Tracks.make()
            let hal = TestHAL([fixture.mic])
            let (record, gates) = (EngineRecord(), [AsyncGate(), AsyncGate()])
            defer { for gate in gates { gate.open() } }
            let engine =
                exit == .fault
                ? Tracks.engine(record: record, second: .failure(.engine(code: 1))) : Tracks.engine(record: record)
            let studio = try await T.open(fixture.package, hal: hal, engine: engine)
            Self.hold(studio, record, gates)
            let job = Tracks.job(studio)
            await gates[0].entered()
            try Self.rename(studio, to: "first")
            gates[0].open()
            await gates[1].entered()

            var host: UInt64?
            let end: StudioError
            switch exit {
            case .cancel:
                studio.cancelTranscription()
                end = .transcriptionCancelled
            case .take:
                host = try await StudioExportTests().start(.startTake, studio, fixture)
                end = .transcriptionYielded
            case .fault: end = .transcription(.engine(code: 1))
            }
            gates[1].open()

            #expect(try await job.value.get().end == end)
            if let host {
                try await StudioExportTests().recordAndStop(studio, hal, from: host)
                // The entries of the take and of its level.
                while studio.session.track("t1")?.clips.count == 2, studio.canUndo { try studio.undo() }
            }
            #expect(Tracks.spoken(studio.session) == ["t1"])
            try studio.undo()
            #expect(Tracks.spoken(studio.session).isEmpty && studio.session.track("t1")?.name == "first")
            try studio.undo()
            #expect(studio.session.track("t1")?.name == "t1" && !studio.canUndo)
            await studio.settle()
        }

        /// C17: track 2 keeps no word, so Undo in track 3 takes back an edit from track 2.
        @Test func aTrackWithNoWordMovesNoFloor() async throws {
            let fixture = try await Tracks.make()
            let (record, gates) = (EngineRecord(), [AsyncGate(), AsyncGate(), AsyncGate()])
            defer { for gate in gates { gate.open() } }
            let studio = try await T.open(
                fixture.package, engine: Tracks.engine(record: record, second: .success([])))
            Self.hold(studio, record, gates)
            let job = Tracks.job(studio)
            gates[0].open()
            await gates[1].entered()
            try Self.rename(studio, to: "second")
            gates[1].open()
            await gates[2].entered()

            #expect(studio.canUndo)
            try studio.undo()
            #expect(studio.session.track("t1")?.name == "t1" && !studio.canUndo)
            gates[2].open()

            #expect(try await job.value.get().done.map(\.kept) == [1, 0, 1])
            #expect(Tracks.spoken(studio.session) == ["t1", "t3"])
            await studio.settle()
        }

        /// C18: the revert takes the transcript of track 1 away, and the import on `t3` gets its ID. The words
        /// of the import stay, and the engine does not run `t3`.
        @Test func aRevertAndAnImportDuringTheJobStay() async throws {
            let fixture = try await Tracks.make()
            let (record, gates) = (EngineRecord(), [AsyncGate(), AsyncGate()])
            defer { for gate in gates { gate.open() } }
            let studio = try await T.open(fixture.package, engine: Tracks.engine(record: record))
            Self.hold(studio, record, gates)
            let job = Tracks.job(studio)
            gates[0].open()
            await gates[1].entered()
            let written = Set(studio.session.transcripts.keys)
            await until("the save of track 1 kept no backup") { !studio.backups.isEmpty }

            try await studio.revert(to: try #require(studio.backups.first))
            #expect(Tracks.spoken(studio.session).isEmpty)
            try Self.importCue(studio, on: "t3")
            #expect(Set(studio.session.transcripts.keys) == written, "the import has the freed ID")
            gates[1].open()

            let outcome = try await job.value.get()
            #expect(outcome.done.map(\.track) == ["t1", "t2"] && outcome.end == nil)
            #expect(outcome.skipped == [SkippedTrack(track: "t3", reason: .hasWords)])
            #expect(record.calls == 2)
            #expect(Self.texts(studio, "t2") == ["uno"] && Self.texts(studio, "t3") == ["cue"])
            await studio.settle()
        }

        /// C18: words that come to track 2 while track 1 runs (call 1), or while it runs itself (call 2), stay.
        /// In the first case, the engine does not run track 2.
        func wordsOnTheSecondTrackStay(call: Int) async throws {
            let fixture = try await Tracks.make()
            let (record, gates) = (EngineRecord(), [AsyncGate(), AsyncGate()])
            defer { for gate in gates { gate.open() } }
            let studio = try await T.open(fixture.package, engine: Tracks.engine(record: record))
            Self.hold(studio, record, gates)
            let job = Tracks.job(studio, ["t1", "t2"])
            for gate in gates.prefix(call - 1) { gate.open() }
            await gates[call - 1].entered()
            try Self.importCue(studio, on: "t2")
            for gate in gates { gate.open() }

            let outcome = try await job.value.get()
            #expect(outcome.done.map(\.track) == ["t1"] && outcome.end == nil)
            #expect(outcome.skipped == [SkippedTrack(track: "t2", reason: .hasWords)])
            #expect(record.calls == call)
            #expect(Self.texts(studio, "t1") == ["uno"] && Self.texts(studio, "t2") == ["cue"])
            await studio.settle()
        }

        @Test func wordsOnAWaitingTrackStay() async throws { try await wordsOnTheSecondTrackStay(call: 1) }

        @Test func wordsOnTheRunningTrackStay() async throws { try await wordsOnTheSecondTrackStay(call: 2) }

        /// C18: the user agreed to replace the words of track 2. Track 3 gets its first words during track 1.
        @Test func replaceLeavesTheNewWordsOfAnotherTrack() async throws {
            let fixture = try await Tracks.make()
            let (record, gates) = (EngineRecord(), [AsyncGate()])
            defer { for gate in gates { gate.open() } }
            let studio = try await T.open(fixture.package, engine: Tracks.engine(record: record))
            Self.hold(studio, record, gates)
            try Self.importCue(studio, on: "t2")
            let job = Tracks.job(studio, replace: ["t2"])
            await gates[0].entered()
            try Self.importCue(studio, on: "t3")
            gates[0].open()

            let outcome = try await job.value.get()
            #expect(outcome.done.map(\.track) == ["t1", "t2"])
            #expect(outcome.skipped == [SkippedTrack(track: "t3", reason: .hasWords)])
            #expect(Self.texts(studio, "t2") == ["uno"] && Self.texts(studio, "t3") == ["cue"])
            await studio.settle()
        }

        /// C18: two tracks play the same clip. The words of the first do not stop the second.
        @Test func wordsOfThisJobDoNotStopATrack() async throws {
            let fixture = try await ExportStudioFixture.make { package in
                try package.addTrack("t2", clip: "c2", file: "f1", start: 0, offset: 0, length: 480_000)
            }
            let record = EngineRecord()
            let studio = try await T.open(fixture.package, engine: Tracks.engine(record: record))

            let outcome = try await Tracks.job(studio, ["t1", "t2"]).value.get()

            #expect(outcome.done.map(\.track) == ["t1", "t2"] && outcome.skipped.isEmpty)
            #expect(record.calls == 2)
            #expect(Self.texts(studio, "t1") == ["uno"] && Self.texts(studio, "t2") == ["uno"])
            await studio.settle()
        }

        /// C18: the job did not read the clip that the user moves to track 2 during its run.
        @Test func aMovedClipWithWordsDoesNotDropTheResult() async throws {
            let fixture = try await Tracks.make()
            let (record, gates) = (EngineRecord(), [AsyncGate(), AsyncGate()])
            defer { for gate in gates { gate.open() } }
            let studio = try await T.open(fixture.package, engine: Tracks.engine(record: record))
            Self.hold(studio, record, gates)
            try Self.importCue(studio, on: "t3")
            let job = Tracks.job(studio, ["t1", "t2"])
            gates[0].open()
            await gates[1].entered()

            try studio.edit(ripple: false) { session throws(SessionError) in
                try session.move("c3", to: "t2", start: 48_000)
            }
            gates[1].open()

            #expect(try await job.value.get().done.map(\.track) == ["t1", "t2"])
            #expect(Self.texts(studio, "t2") == ["uno", "cue"])
            await studio.settle()
        }

        /// C6: a split of the stereo track 2 during track 1 leaves it with no clip, so the job passes over it.
        @Test func aSplitTrackIsPassedOver() async throws {
            let fixture = try await ExportStudioFixture.make { package in
                try package.addFile("s1", channels: [ramp(frames: 48_000), ramp(frames: 48_000, channel: 1)])
                try package.addTrack(
                    "t2", layout: .stereo, clip: "c2", file: "s1", start: 0, offset: 0, length: 48_000)
            }
            let (record, gates) = (EngineRecord(), [AsyncGate()])
            defer { for gate in gates { gate.open() } }
            let studio = try await T.open(fixture.package, engine: Tracks.engine(record: record))
            Self.hold(studio, record, gates)
            let job = Tracks.job(studio, ["t1", "t2"])
            await gates[0].entered()

            _ = try await studio.splitStereo(["c2"], names: ("L", "R")) { _ in }
            gates[0].open()

            let outcome = try await job.value.get()
            #expect(outcome.done.map(\.track) == ["t1"] && outcome.end == nil)
            #expect(outcome.skipped == [SkippedTrack(track: "t2", reason: .noClip)])
            #expect(record.calls == 1)
            await studio.settle()
        }

        /// C6: a list of one with no clip gives a report with no words, as a track with no speech does.
        @Test func aListOfOneWithNoClipGivesNoWords() async throws {
            let fixture = try await Tracks.make()
            let studio = try await T.open(fixture.package) { _, _, count, _, _, _, _ throws(TranscribeError) in
                Transcription(pieces: Array(repeating: [], count: count), language: "es")
            }
            try studio.edit(ripple: false) { session throws(SessionError) in try session.removeClips(["c2"]) }

            let outcome = try await Tracks.job(studio, ["t2"]).value.get()

            #expect(outcome.done.map(\.track) == ["t2"] && outcome.done.first?.id == nil)
            #expect(outcome.skipped.isEmpty && outcome.end == nil)
            await studio.settle()
        }

        /// C6: a solo of track 1 to listen, during its run.
        @Test func aSoloDuringTheJobLeavesOutNoTrack() async throws {
            let fixture = try await Tracks.make()
            let (record, gates) = (EngineRecord(), [AsyncGate()])
            defer { for gate in gates { gate.open() } }
            let studio = try await T.open(fixture.package, engine: Tracks.engine(record: record))
            Self.hold(studio, record, gates)
            let job = Tracks.job(studio)
            await gates[0].entered()

            try studio.edit(ripple: false) { session throws(SessionError) in
                try session.setSoloed(true, tracks: ["t1"])
            }
            gates[0].open()

            #expect(try await job.value.get().done.map(\.track) == ["t1", "t2", "t3"])
            await studio.settle()
        }
    }
#endif
