import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C21 of run record-monitor-fader: each change of the voice match of `t1` reaches the record
/// monitor (decisions 0044 and 0074). The fixture is C7 b on `duo`: p7-older at 75 plays the 5 kHz
/// band at -5.40 dB, and at 25 at -1.56 dB, so a monitor at the wrong amount misses by 3.84 dB.
extension StudioListenMixTests {
    enum MatchStart: CaseIterable { case stopped, play, take }

    func setMatch(amount: Int, _ studio: Studio) throws {
        let match = try VoiceMatch(
            amount: #require(VoiceMatch.Amount(amount)), reference: "Host", curve: MatchCorpus.p7Older,
            targetPowers: MatchCorpus.targetPowers)
        try studio.edit(ripple: false) { session throws(SessionError) in try session.setMatch(["t1": match]) }
    }

    /// Waits until the monitor plays the 5 kHz sine of `feed` at `decibels` within `tolerance`.
    func untilTone(
        _ monitor: Monitor, _ feed: ToneFeed, _ decibels: Double, within tolerance: Double = 0.5, _ message: String
    ) async {
        await until(message) { abs(feed.play(monitor.input).decibels - decibels) <= tolerance }
    }

    func editMatch(_ studio: Studio, _ body: (inout Session) throws(SessionError) -> Void) throws {
        try studio.edit(ripple: false) { session throws(SessionError) in try body(&session) }
    }

    @Test func aMatchChangeReachesTheMonitorInEachStartState() async throws {
        let quarter = try #require(VoiceMatch.Amount(25))
        for start in MatchStart.allCases {
            let monitor = try await openMonitor(start == .play ? .play : .stopped)
            let studio = monitor.studio
            let feed = ToneFeed(rate: 48_000)
            try setMatch(amount: 75, studio)
            if start == .take {
                try await studio.startRecording(armed: ["t1"], playhead: 0)
                try #require(studio.transport == .recording(take: 1), "the take records")
            }
            await untilTone(monitor, feed, -5.40, "C21 b: \(start) the match edit plays amount 75")
            let attaches = monitor.hal.listenTries("duo").count

            if start == .take {
                #expect(throws: StudioError.busy, "C21 c: a drag step during a take") {
                    try studio.preview(.matchAmount(quarter), track: "t1")
                }
                #expect(throws: StudioError.busy, "C21 c: an amount edit during a take") {
                    try editMatch(studio) { session throws(SessionError) in
                        try session.setMatchAmount(quarter, tracks: ["t1"])
                    }
                }
                #expect(throws: StudioError.busy, "C21 c: a bypass during a take") {
                    try editMatch(studio) { session throws(SessionError) in
                        try session.setMatchBypassed(true, tracks: ["t1"])
                    }
                }
                #expect(throws: StudioError.busy, "C21 c: a removal during a take") {
                    try editMatch(studio) { session throws(SessionError) in try session.removeMatch(tracks: ["t1"]) }
                }
                let kept = feed.play(monitor.input).decibels
                #expect(abs(kept - -5.40) <= 0.5, "C21 c: the take keeps the match of its start: \(kept) dB")
                #expect(studio.transport == .recording(take: 1), "C21 c: the take goes on: \(studio.transport)")
            } else {
                try studio.preview(.matchAmount(quarter), track: "t1")
                await untilTone(monitor, feed, -1.56, "C21 a: \(start) a drag step plays amount 25")
                #expect(studio.session.track("t1")?.match?.amount.percent == 75, "C21 a: a drag step is no edit")
                studio.endPreview()
                await untilTone(monitor, feed, -5.40, "C21 a: \(start) the end of a drag plays the session amount")

                try editMatch(studio) { session throws(SessionError) in
                    try session.setMatchAmount(quarter, tracks: ["t1"])
                }
                await untilTone(monitor, feed, -1.56, "C21 b: \(start) an amount edit plays amount 25")
                try editMatch(studio) { session throws(SessionError) in
                    try session.setMatchBypassed(true, tracks: ["t1"])
                }
                await untilTone(monitor, feed, 0, within: 0.01, "C21 b: \(start) a bypass plays the dry input")
                try editMatch(studio) { session throws(SessionError) in
                    try session.setMatchBypassed(false, tracks: ["t1"])
                }
                await untilTone(monitor, feed, -1.56, "C21 b: \(start) an un-bypass plays amount 25")
                try editMatch(studio) { session throws(SessionError) in try session.removeMatch(tracks: ["t1"]) }
                await untilTone(monitor, feed, 0, within: 0.01, "C21 b: \(start) a removal plays the dry input")
            }
            #expect(monitor.hal.listenTries("duo").count == attaches, "C21 b: \(start) no new listen attach")
            await studio.settle()
        }
    }

    /// A drag step of the Amount of a bypassed match plays the match at the new amount. A step back to
    /// the session amount plays the session again, with its bypass.
    @Test func aDragOfABypassedAmountPlaysTheMatch() async throws {
        let quarter = try #require(VoiceMatch.Amount(25))
        let start = try #require(VoiceMatch.Amount(75))
        let monitor = try await openMonitor(.stopped)
        let studio = monitor.studio
        let feed = ToneFeed(rate: 48_000)
        try setMatch(amount: 75, studio)
        try editMatch(studio) { session throws(SessionError) in try session.setMatchBypassed(true, tracks: ["t1"]) }
        await untilTone(monitor, feed, 0, within: 0.01, "the bypassed match plays the dry input")
        let before = studio.session

        try studio.preview(.matchAmount(quarter), track: "t1")
        await untilTone(monitor, feed, -1.56, "a drag step plays amount 25")
        try studio.preview(.matchAmount(start), track: "t1")
        await untilTone(monitor, feed, 0, within: 0.01, "a step back to the start plays the bypass")

        #expect(studio.session == before, "a drag step is no edit")
        studio.endPreview()
        await studio.settle()
    }
}
