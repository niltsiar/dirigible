import Accelerate
import DirigibleCore
import Foundation

/// The lag of the bleed of a reference in a mic, for one segment pair (decision 0087 D4). The lag
/// is the mic frame minus the reference frame of one sound: the bleed of reference frame k is at
/// mic frame k + lag. The pair is cut in 60 s cells; each cell searches the reference speech runs,
/// because the host talks over the bleed elsewhere.
enum BleedLag {
    /// The capture of a reference take file, which sets the earliest lag of the search.
    enum ReferenceKind: Hashable, Sendable {
        /// An app tap: it records the call before the speaker plays it.
        case app
        /// A device: a co-host mic, which can hold the host voice before the mic does.
        case device

        var earliestMilliseconds: Int {
            switch self {
            case .app: -10
            case .device: -50
            }
        }
    }

    /// The search of one cell.
    enum Cell: Hashable, Sendable {
        /// The reference has no speech run in the cell, or the cell is too short for the lag range.
        case noSpeech
        case noMatch(MatchScore)
        case match(lag: Frames, score: MatchScore)
    }

    /// The lag of a pair.
    enum Outcome: Hashable, Sendable {
        case lag(Frames)
        case noLag
        /// A device reference with a pair lag under 0: its path leads the mic, so it holds the host.
        case deviceLead(Frames)
    }

    /// The bleed match rule: an absolute peak of 0.08 or more and a ratio of 1.5 or more. The bleed is
    /// a room copy 20 dB or more under the host, so the sync rule of `MatchScore.isMatch` misses it.
    static func isMatch(_ score: MatchScore) -> Bool { abs(score.peak) >= 0.08 && score.ratio >= 1.5 }

    /// The lag of the pair of `mic` and `reference`, which have one frame count.
    static func find(
        mic: some BleedBlockSource, reference: some BleedBlockSource, sampleRate: Int, kind: ReferenceKind
    ) throws(POSIXError) -> Outcome {
        pairLag(
            try cells(mic: mic, reference: reference, sampleRate: sampleRate, kind: kind), sampleRate: sampleRate,
            kind: kind)
    }

    /// The lag of a pair from its cells. With 10 or more cells with reference speech, the lag is the
    /// lower median of the matched cells with another matched cell 20 ms or less away, and needs two
    /// such cells; with fewer, it is the lower median of the matched cells.
    static func pairLag(_ cells: [Cell], sampleRate: Int, kind: ReferenceKind) -> Outcome {
        let lags = cells.compactMap { cell -> Int? in
            guard case .match(let lag, _) = cell else { return nil }
            return lag.count
        }
        let window = sampleRate * 20 / 1000
        let kept =
            cells.filter { $0 != .noSpeech }.count < 10
            ? lags
            : lags.indices.filter { i in lags.indices.contains { j in j != i && abs(lags[i] - lags[j]) <= window } }
                .map { lags[$0] }
        guard !kept.isEmpty else { return .noLag }
        let lag = Frames(kept.sorted()[(kept.count - 1) / 2])
        return kind == .device && lag < .zero ? .deviceLead(lag) : .lag(lag)
    }

    /// The cells of the pair: 60 s from frame 0, and the last part as its own cell when it is 30 s or
    /// more, else in the cell before it. A pair under 90 s is one cell. `step` gets the frames done
    /// before each cell, and a false stops the search with the cells done.
    static func cells(
        mic: some BleedBlockSource, reference: some BleedBlockSource, sampleRate: Int, kind: ReferenceKind,
        step: (_ frames: Int) -> Bool = { _ in true }
    ) throws(POSIXError) -> [Cell] {
        precondition(mic.frames == reference.frames, "the reference spans the pair")
        var result: [Cell] = []
        for range in cellRanges(frames: mic.frames, sampleRate: sampleRate) {
            guard step(range.lowerBound) else { break }
            result.append(try search(range, mic: mic, reference: reference, sampleRate: sampleRate, kind: kind))
        }
        return result
    }

    /// The frames of each cell of a pair of `frames`, as `cells` cuts them.
    static func cellRanges(frames: Int, sampleRate: Int) -> [Range<Int>] {
        var starts = Array(stride(from: 0, to: frames, by: 60 * sampleRate))
        if starts.count > 1 && frames - starts[starts.count - 1] < 30 * sampleRate { starts.removeLast() }
        return starts.indices.map { starts[$0]..<($0 + 1 < starts.count ? starts[$0 + 1] : frames) }
    }

    /// The frame where the pair lag `lag` of `cells` holds: the middle of the first cell that matched
    /// at it. With drift, the lag of each cell is the lag near its middle.
    static func anchor(of lag: Frames, in cells: [Cell], frames: Int, sampleRate: Int) -> Int {
        let index = cells.firstIndex { if case .match(lag, _) = $0 { true } else { false } }!
        let range = cellRanges(frames: frames, sampleRate: sampleRate)[index]
        return (range.lowerBound + range.upperBound) / 2
    }

    /// One cell. The excerpt is the mic in the 50 ms windows of the reference over -40 dBFS, widened
    /// by 1 s on each side, and 0 elsewhere. Its coarse lag is the absolute peak of the normalized
    /// correlation at the decimated rate of `waveformMatch`, from the earliest lag of `kind` to
    /// +1 s; a match refines it at the session rate within 2 coarse frames.
    private static func search(
        _ range: Range<Int>, mic: some BleedBlockSource, reference: some BleedBlockSource, sampleRate: Int,
        kind: ReferenceKind
    ) throws(POSIXError) -> Cell {
        let (latest, earliest) = (sampleRate, -kind.earliestMilliseconds * sampleRate / 1000)
        let (first, end) = (max(range.lowerBound, latest), min(range.upperBound, mic.frames - earliest))
        guard first < end else { return .noSpeech }
        let cell = first..<end
        let windowRange = cell.lowerBound - latest..<cell.upperBound + earliest
        let window = read(reference, windowRange)
        let speech = window[latest..<latest + cell.count]
        guard var excerpt = speechExcerpt(read(mic, cell), speech: speech, sampleRate: sampleRate) else {
            return .noSpeech
        }
        let factor = matchFactor(rate: sampleRate)
        let (excerpt2k, window2k) = (decimated(excerpt, factor), decimated(window, factor))
        guard vDSP.sumOfSquares(excerpt2k) > 0 else { return .noMatch(MatchScore(peak: 0, ratio: 0)) }
        let separation = matchSeparation(rate: sampleRate)
        guard let coarse = CoarseScores(reference: window2k, excerptLength: excerpt2k.count, separation: separation)
        else { throw POSIXError(.ENOMEM) }
        _ = coarse.match(excerpt2k)
        let (position, score) = absolutePeak(coarse.scores, separation: separation)
        guard isMatch(score) else { return .noMatch(score) }
        let start = windowRange.lowerBound + position * factor
        let fine = max(0, start - 2 * factor)..<min(reference.frames, start + 2 * factor + excerpt.count)
        // The fine peak is the largest absolute score: the full band can flip the sign of the coarse peak.
        let fineWindow = read(reference, fine)
        let positive = fineShift(excerpt, in: fineWindow)
        vDSP.multiply(-1, excerpt, result: &excerpt)
        let negative = fineShift(excerpt, in: fineWindow)
        let shift = positive.peak >= negative.peak ? positive.shift : negative.shift
        return .match(lag: Frames(cell.lowerBound - fine.lowerBound - shift), score: score)
    }

    /// `mic` with each 50 ms window that is not within 20 windows of a speech window of `speech` set
    /// to 0; nil when `speech` has no speech window. A last partial window is no speech window.
    private static func speechExcerpt(_ mic: [Float], speech: ArraySlice<Float>, sampleRate: Int) -> [Float]? {
        let size = max(1, sampleRate / 20)
        let talks = stride(from: speech.startIndex, to: speech.endIndex - size + 1, by: size).map { start in
            vDSP.meanSquare(speech[start..<start + size]) > 1e-4
        }
        guard talks.contains(true) else { return nil }
        var excerpt = mic
        let windows = (mic.count + size - 1) / size
        for index in 0..<windows {
            let near = max(0, index - 20)..<min(talks.count, index + 21)
            guard !talks[near].contains(true) else { continue }
            excerpt.replaceSubrange(
                index * size..<min(mic.count, (index + 1) * size),
                with: repeatElement(0, count: min(size, mic.count - index * size)))
        }
        return excerpt
    }

    /// The largest absolute score and its position, with its ratio over the largest absolute score
    /// more than `separation` positions away.
    private static func absolutePeak(_ scores: ArraySlice<Float>, separation: Int) -> (Int, MatchScore) {
        guard let best = scores.indices.max(by: { abs(scores[$0]) < abs(scores[$1]) }) else {
            return (0, MatchScore(peak: 0, ratio: 0))
        }
        let second = scores.indices.lazy.filter { abs($0 - best) > separation }.map { abs(scores[$0]) }.max() ?? 0
        let peak = scores[best]
        return (best - scores.startIndex, MatchScore(peak: peak, ratio: second > 0 ? abs(peak) / second : .infinity))
    }

    private static func read(_ source: some BleedBlockSource, _ range: Range<Int>) -> [Float] {
        [Float](unsafeUninitializedCapacity: range.count) { buffer, count in
            source.read(range, into: buffer)
            count = range.count
        }
    }

    private static func decimated(_ samples: [Float], _ factor: Int) -> [Float] {
        var decimator = Decimator(factor: factor)
        return samples.withUnsafeBufferPointer { decimator.feed($0) }
    }
}
