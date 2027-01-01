import Testing

@testable import DirigibleCore

extension ReadingUseTests {
    @Test func aRemovalKeepsTheReadingThatPlays() throws {
        var session = try Self.session()
        let third = Reading(number: 3, length: 10, clips: [Self.old])
        session.passages = [
            try Passage(
                id: "p", layout: .mono, playing: 2, readings: session.passages[0].readings + [third],
                files: session.files)
        ]
        let before = session
        #expect(throws: SessionError.readingRefused("p", .plays(2))) { try session.removeReading(2, of: "p") }
        #expect(throws: SessionError.readingRefused("p", .noReading(4))) { try session.removeReading(4, of: "p") }
        #expect(session == before)

        try session.removeReading(1, of: "p")
        #expect(session.passages[0].readings.map(\.number) == [2, 3] && session.passages[0].playing == 2)
        #expect(session.tracks == before.tracks)

        try session.removeReading(3, of: "p")
        #expect(session.passages.isEmpty && Self.clips(session, linked: true).isEmpty)
        #expect(Self.unlinked(session) == Self.unlinked(before))
        _ = try session.checkedData()
    }

    /// "q" is the first passage of the list, and its clip is on another track. Controls: a swap writes the first
    /// passage, and a removal changes or removes each passage, or takes each link.
    @Test func aSwapAndARemovalKeepTheOtherPassage() throws {
        var session = try UnplacedFramesTests.session()
        try PassageRippleTests.addPassage(on: "u", to: &session)
        session.passages.reverse()
        let other = session.passages[0]

        try session.useReading(1, of: "p")
        let isKept = session.passages[0] == other
        #expect(isKept, "q after the swap")
        try session.useReading(2, of: "p")
        for number in [3, 1] {
            try session.removeReading(number, of: "p")
            let isKept = session.passages.first == other
            #expect(isKept, "q without reading \(number) of p")
            #expect(PassageRippleTests.linked(session, "q") == [[110, 120, 0]])
        }
        #expect(session.passages.map(\.id) == ["q"])
        #expect(PassageRippleTests.linked(session, "p").isEmpty)
        _ = try session.checkedData()
    }
}
