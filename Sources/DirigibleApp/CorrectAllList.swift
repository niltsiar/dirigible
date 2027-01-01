import DirigibleAudio
import DirigibleCore
import Observation

/// The list of Correct All (decision 0023, Transcript pane: correct): a row for each place of a phrase, and the places
/// that the command corrects.
@Observable @MainActor final class CorrectAllList {
    /// A place as the list shows it. The texts are finished, so a row view reads no session.
    struct Row: Identifiable, Sendable {
        let id: CorrectionPlace.ID
        let time: String
        let track: String
        let before: String
        let place: String
        /// The text that the command gives the place, or nil when it cannot change.
        let newPlace: String?
        let after: String
        /// Why the place cannot change.
        let reason: SessionError?
    }

    let phrase: String
    let newText: String
    private let text: CorrectedText
    private(set) var rows: [Row] = []
    /// The places with their box on.
    private(set) var on: Set<CorrectionPlace.ID> = []
    /// The session revision of `rows`, or nil before the first load.
    private var revision: Int?
    /// The body runs of the rows, for the tests.
    @ObservationIgnored private(set) var rowRuns = 0

    init(_ phrase: String, to newText: String) throws(SessionError) {
        text = try CorrectedText(newText)
        (self.phrase, self.newText) = (phrase, newText)
    }

    /// Makes the rows of the session as it is now. The first load puts each box on. A later one keeps the boxes of the
    /// places that are still there, and a new or changed place starts off: the user has not seen it.
    func load(_ studio: Studio) async {
        let revision = studio.sessionRevision
        let rows = await Self.rows(of: phrase, to: text, in: studio.session)
        guard studio.sessionRevision == revision else { return }
        let able = Set(rows.filter { $0.reason == nil }.map(\.id))
        on = self.revision == nil ? able : on.intersection(able)
        (self.rows, self.revision) = (rows, revision)
    }

    func set(_ id: CorrectionPlace.ID, on isOn: Bool) {
        if isOn { on.insert(id) } else { on.remove(id) }
    }

    /// Gives the value of a key, so a test can read the English table.
    @ObservationIgnored var strings: (L10n) -> String = { $0.text }

    func countRow() { rowRuns += 1 }

    /// True while the rows are those of the session, a box is on, and the session takes an edit.
    func canApply(in studio: Studio) -> Bool {
        revision == studio.sessionRevision && !on.isEmpty && studio.isIdle
    }

    /// Corrects the places with their box on, as one undo entry, and returns their count. Nil after a refusal.
    func apply(in studio: Studio) -> Int? {
        guard canApply(in: studio) else { return nil }
        return try? studio.edit(ripple: false, name: .correctAllPlaces) { s throws(SessionError) in
            s.correctAll(phrase, to: text, only: on).corrected
        }
    }

    @concurrent nonisolated private static func rows(
        of phrase: String, to text: CorrectedText, in session: Session
    ) async -> [Row] {
        let places = session.correctionPlaces(of: phrase, to: text)
        let tracks = Set(places.map(\.place.track))
        let lanes = Dictionary(
            uniqueKeysWithValues: session.tracks.filter { tracks.contains($0.id) }
                .map { ($0.id, Lane($0, of: session)) })
        return places.map { place, reason in
            let lane = lanes[place.track]!
            let (before, after) = lane.words(around: place)
            return Row(
                id: place.id, time: SilenceReview.clock(place.range.lowerBound, rate: session.sampleRate),
                track: lane.name, before: before, place: place.text,
                newPlace: reason == nil ? place.newText : nil, after: after, reason: reason)
        }
    }
}

/// The shown words of a track, for the words around a place.
private struct Lane {
    /// The characters on each side of a place.
    private static let room = 40
    let name: String
    private let words: [SpokenWord]
    private let index: [WordOccurrence: Int]

    init(_ track: Track, of session: Session) {
        name = track.name
        words = session.words(on: [track.id])
        index = Dictionary(
            words.enumerated().map { ($1.occurrence, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The whole words next to `place` that fit in the room. A subtitle can hold words of each side.
    func words(around place: CorrectionPlace) -> (before: String, after: String) {
        let held = Self.parts(place.words[...])
        let (first, last) = (index[place.words[0].occurrence]!, index[place.words.last!.occurrence]!)
        let before = Self.parts(words[..<first].suffix(Self.room)) + held[..<place.parts.lowerBound]
        let after = held[place.parts.upperBound...] + Self.parts(words[(last + 1)...].prefix(Self.room))
        return (
            Self.fitting(before.reversed()).reversed().joined(separator: " "),
            Self.fitting(after).joined(separator: " ")
        )
    }

    private static func parts(_ words: ArraySlice<SpokenWord>) -> [Substring] {
        words.flatMap { $0.text.split(whereSeparator: \.isWhitespace) }
    }

    private static func fitting(_ parts: some Sequence<Substring>) -> [Substring] {
        var room = Self.room + 1
        return parts.prefix(while: { part in
            room -= part.count + 1
            return room >= 0
        })
    }
}
