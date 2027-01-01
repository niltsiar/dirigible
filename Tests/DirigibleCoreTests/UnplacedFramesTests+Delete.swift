import Testing

@testable import DirigibleCore

extension UnplacedFramesTests {
    enum Delete: CaseIterable {
        case neighborAtStart, partOfNeighborAtStart, longerNeighborAtStart, shorterNeighborAtStart, trimAtStart
        case neighborAtEnd, partOfNeighborAtEnd, longerNeighborAtEnd, shorterNeighborAtEnd, trimAtEnd

        var isAtEnd: Bool {
            [.neighborAtEnd, .partOfNeighborAtEnd, .longerNeighborAtEnd, .shorterNeighborAtEnd, .trimAtEnd].contains(
                self)
        }

        /// The linked clip after the delete, and the counts, the clips, and the length of reading 1 in the list.
        var result: (linked: [Frames], counts: [Frames], parts: [[Frames]], length: Frames) {
            switch self {
            case .neighborAtStart: ([100, 107, 3], [3, 0], [[0, 20, 3], [3, 23, 7]], 10)
            case .partOfNeighborAtStart: ([101, 106, 3], [3, 0], [[0, 20, 3], [3, 25, 5]], 8)
            case .longerNeighborAtStart: ([100, 105, 3], [3, 0], [[0, 20, 3], [3, 25, 5]], 8)
            case .shorterNeighborAtStart: ([100, 107, 2], [2, 0], [[0, 20, 2], [2, 23, 7]], 9)
            case .trimAtStart: ([100, 107, 5], [5, 0], [[2, 20, 3], [5, 23, 7]], 12)
            case .neighborAtEnd: ([100, 107, 0], [0, 3], [[0, 20, 7], [7, 27, 3]], 10)
            case .partOfNeighborAtEnd, .longerNeighborAtEnd: ([100, 105, 0], [0, 3], [[0, 20, 5], [5, 27, 3]], 8)
            case .shorterNeighborAtEnd: ([100, 107, 0], [0, 2], [[0, 20, 7], [7, 28, 2]], 9)
            case .trimAtEnd: ([100, 107, 0], [0, 5], [[0, 20, 7], [7, 27, 3]], 12)
            }
        }

        /// "Z" covers the first 3 frames of the passage, or the last 3.
        func apply(to session: inout Session) throws {
            let second = Clip(id: "Z2", file: "g", start: isAtEnd ? 105 : 103, offset: 300, length: 2)
            let range: Range<Frames>
            switch self {
            case .neighborAtStart: range = 100..<103
            case .partOfNeighborAtStart: range = 101..<105
            case .longerNeighborAtStart:
                try session.place(second, on: "t")
                range = 100..<105
            case .shorterNeighborAtStart:
                try session.trim("Z", to: 100..<102)
                range = 100..<103
            case .trimAtStart:
                try session.place(second, on: "t")
                try ripple(&session, edge: .start, by: -2)
                range = 100..<105
            case .neighborAtEnd: range = 107..<110
            case .partOfNeighborAtEnd: range = 105..<109
            case .longerNeighborAtEnd:
                try session.place(second, on: "t")
                range = 105..<110
            case .shorterNeighborAtEnd:
                try session.trim("Z", to: 108..<110)
                range = 107..<110
            case .trimAtEnd:
                try session.place(second, on: "t")
                try ripple(&session, edge: .end, by: 2)
                range = 107..<112
            }
            try session.rippleDelete(range, on: ["t", "u"], naming: [])
        }

        private func ripple(_ session: inout Session, edge: Fades.Edge, by delta: Frames) throws {
            let clip = try #require(ReadingUseTests.clips(session, linked: true).first)
            try session.rippleTrim(clip.id, edge: edge, by: delta, on: ["t", "u"], naming: [])
        }
    }

    /// A delete cuts the frames that the last swap placed or that have no cover. The other frames come back when the
    /// audio beside the passage goes. Controls: a delete cuts the full range, only the visible range, or only the
    /// placed frames, and a ripple trim under a neighbor changes no count.
    @Test(arguments: Delete.allCases) func aRippleDeleteKeepsTheUnplacedFramesUnderANeighbor(delete: Delete) throws {
        var session = try Self.session()
        try Self.cover(delete.isAtEnd ? 107..<110 : 100..<103, in: &session)
        try session.useReading(1, of: "p")
        try delete.apply(to: &session)
        let (before, result) = (session, delete.result)
        let reading = try PassageRippleTests.listed(session)
        #expect(PassageRippleTests.linked(session) == [result.linked])
        #expect(Self.counts(session) == result.counts)
        #expect(Self.frames(reading.clips) == Self.frames(result.parts))
        #expect(reading.length == result.length)
        _ = try session.checkedData()

        let use = try session.useReading(2, of: "p")
        #expect(use.moved == 10 - result.length)
        try session.useReading(1, of: "p")
        #expect(session.tracks == before.tracks)

        try session.removeClips(ReadingUseTests.clips(session, linked: false).map(\.id))
        try session.useReading(2, of: "p")
        try session.useReading(1, of: "p")
        let start = result.linked[0] - result.linked[2]
        #expect(Self.placed(session) == Self.frames(result.parts).map { [start.count + $0[0], $0[1]] })
    }

    /// The place and the file frame of each frame of `parts`: a start, a file frame, and a length.
    private static func frames(_ parts: [[Frames]]) -> [[Int]] {
        parts.flatMap { part in (0..<part[2].count).map { [part[0].count + $0, part[1].count + $0] } }
    }
}
