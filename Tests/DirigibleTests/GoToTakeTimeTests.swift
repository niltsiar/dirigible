import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Transport > Go to Take Time... (decision 0061, C15): the sheet takes a time from the record
/// start of a take and moves the playhead to the first timeline place of that take time.
@Suite(.serialized) @MainActor struct GoToTakeTimeTests {
    typealias Take = TakeSyncBannerTests.Take
    let sync: TakeSyncBannerTests
    static let second = 48_000

    init() throws { sync = try TakeSyncBannerTests() }

    /// Opens the sheet, types `text`, and clicks OK.
    func go(_ model: SessionWindow, _ text: String, take: Int? = nil) async throws {
        model.startTakeTime()
        try #require(model.takeTimeDraft != nil, "the sheet opens")
        model.takeTimeDraft?.text = text
        if let take { model.takeTimeDraft?.take = take }
        await model.goToTakeTime()
    }

    /// A time that a cold open copies is in two places: the playhead goes to the first, the copy
    /// at the head of the session, not to the take at 10 s.
    @Test func aTimeInTwoPlacesGoesToTheFirst() async throws {
        let url = try sync.package([
            Take(number: 1, playhead: 10, clips: [("t1", 10, 0, 60), ("t2", 10, 0, 60), ("t1", 0, 30, 1)])
        ])
        let (model, studio) = try await sync.open(url)
        #expect(studio.takeMap.map.sync[1] == .inSync(offset: 10 * Self.second), "the cold open is a copy")

        try await go(model, "30.5")

        #expect(studio.playhead == Frames(Self.second / 2))
        await model.close()
    }

    /// Cancel (Esc) closes the sheet and keeps the playhead and the session.
    @Test func cancelChangesNothing() async throws {
        let (model, studio) = try await sync.open(try sync.oneTake())
        let (playhead, revision) = (studio.playhead, studio.sessionRevision)
        model.startTakeTime()
        model.takeTimeDraft?.text = "0:00:10"

        model.takeTimeDraft = nil

        #expect(studio.playhead == playhead && studio.sessionRevision == revision)
        await model.close()
    }

    /// One row for each branch of the parser. The field rounds to the frame, half away from zero:
    /// 1:02.345 is take frame 2749414.5 at 44.1 kHz.
    @Test func theFieldRoundsToTheFrame() {
        let frames: [(text: String, rate: Int, frame: Int)] = [
            ("1:02:03.345", 48_000, 178_720_560), ("1:02.345", 44_100, 2_749_415), ("-1:02.345", 44_100, -2_749_415),
            ("7", 48_000, 336_000), (" 10,5 ", 48_000, 504_000), ("0.25", 48_000, 12_000),
        ]
        for (text, rate, frame) in frames { #expect(takeFrame(text, rate: rate) == frame, "\(text)") }
        let refused = [
            ("", "no digit"), ("1e3", "not a digit"), ("1234567890", "ten digits"), ("1:60", "60 s"),
            ("1:2:3:4", "four fields"), ("1.2345", "four fraction digits"), ("1,2.3", "two decimal marks"),
            ("999999999:00:00", "an overflow"), ("999999999", "after the last take frame"),
        ]
        for (text, cause) in refused { #expect(takeFrame(text, rate: 48_000) == nil, "\(cause): \(text)") }
    }
}
