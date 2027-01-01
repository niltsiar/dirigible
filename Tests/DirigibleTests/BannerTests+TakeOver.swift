import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The line of the take banner that names the tracks that a take replaces (run first-episode,
/// C1 and C2). Each track of `open(tracks:)` has a clip from 0 to 480,000.
extension BannerTests {
    /// Starts a take of `armed` from `start`, and waits until it records.
    private func startTake(
        _ model: SessionWindow, armed: [TrackID], from start: Frames, timed: TimedTake? = nil
    ) async {
        _ = await model.startTake(armed: armed, playhead: start, timed: timed)
        await until("no take of \(armed) from \(start.count)") { model.canStop }
    }

    private func stopTake(_ model: SessionWindow) async {
        await model.stop()
        await until("the take did not end") { model.idleStudio != nil }
    }

    /// Controls: a take from the clip end, and a take of a track with no clip next to a track with one.
    @Test func aTakeOverAudioNamesItsTracks() async throws {
        let (model, studio, _, _) = try await open(tracks: 2)
        #expect(model.takeReplaces.isEmpty, "no take runs")

        await startTake(model, armed: ["t1"], from: 0)
        #expect(model.takeReplaces == ["T1"])
        #expect(model.takeReplacesText == "consent.record.over")
        await stopTake(model)

        await startTake(model, armed: ["t1"], from: 480_000)
        #expect(model.takeReplaces.isEmpty, "a take from the clip end")
        #expect(model.takeReplacesText == nil)
        await stopTake(model)

        try studio.edit(ripple: false) { s throws(SessionError) in try s.removeClips(["c2"]) }
        await startTake(model, armed: ["t2"], from: 0)
        #expect(model.takeReplaces.isEmpty, "only t1 has audio, and it is not armed")
        await stopTake(model)
        await model.close()
    }

    /// Control: a track with audio only after the range.
    @Test func aTakeOverARangeNamesItsTwoEnds() async throws {
        let (model, studio, _, _) = try await open(tracks: 2, seconds: 20)
        try studio.edit(ripple: false) { s throws(SessionError) in try s.clear(0..<480_000, on: ["t2"]) }

        await startTake(model, armed: ["t1"], from: 0, timed: .fixed(until: 480_000))
        #expect(model.takeReplaces == ["T1"] && model.takeReplacesText == "take.replaces.range")
        await stopTake(model)

        await startTake(model, armed: ["t2"], from: 0, timed: .fixed(until: 480_000))
        #expect(model.takeReplaces.isEmpty && model.takeReplacesText == nil)
        await stopTake(model)
        await model.close()
    }

    /// Hours and tenths show only when they are not zero. The start rounds down and the end up, so the text names each
    /// frame of the range.
    @Test(
        arguments: [
            (48_000, 96_000, "0:01 to 0:02"), (48_000, 120_000, "0:01 to 0:02.5"),
            (48_000, 172_800_000, "0:01 to 1:00:00"),
            (52_799, 96_001, "0:01 to 0:02.1"),
        ])
    func aRangeHasShortTimes(start: Int, end: Int, times: String) throws {
        let table = try stringsTable("en")

        let text = recordOverText(["Host"], from: Frames(start), to: Frames(end), rate: 48_000) {
            table[$0.rawValue] ?? $0.rawValue
        }

        #expect(text == "Recording replaces audio on Host from \(times).")
    }

    /// The report of a range comes with the finalize, after the result of the take. Its row is announced once.
    @Test func aLateStartInARangeIsAnnouncedOnce() async throws {
        let (model, studio, _, chrome) = try await open()
        var heard: [String] = []
        chrome.announce = { text, _ in heard.append(text) }

        await startTake(model, armed: ["t1"], from: 0, timed: .fixed(until: 480_000))
        // The first sound comes after the take start.
        await hal.feed(seconds: 0.5)
        await stopTake(model)

        try #require(studio.rangeReports.first?.late != nil, "the input was not late")
        await until("the end of the take is not announced") { heard.contains("take.ended") }
        #expect(heard.filter { $0.contains("take.late.start") }.count == 1, "\(heard)")
        await model.close()
    }

    /// Control: a take that appends announces nothing.
    @Test func aTakeOverAudioIsAnnouncedOnce() async throws {
        let (model, _, _, chrome) = try await open()
        var heard: [(text: String, priority: NSAccessibilityPriorityLevel)] = []
        chrome.announce = { heard.append(($0, $1)) }
        func over() -> [NSAccessibilityPriorityLevel] {
            heard.filter { $0.text == "consent.record.over" }.map { $0.priority }
        }
        /// Two more turns of the chrome loop, which runs each 100 ms in a take.
        func twoTurns() async {
            let turns = chrome.turns
            await until("the chrome loop stopped") { chrome.turns >= turns + 2 }
        }

        await startTake(model, armed: ["t1"], from: 0)
        await until("the take over audio is not announced") { !over().isEmpty }
        await twoTurns()
        #expect(over() == [.medium])
        await stopTake(model)
        await until("the end of the take is not announced") { heard.contains { $0.text == "take.ended" } }

        await startTake(model, armed: ["t1"], from: 480_000)
        await twoTurns()
        #expect(over() == [.medium], "a take that appends")
        await stopTake(model)
        await model.close()
    }
}
