import Accelerate
import Foundation

/// Moves the word ends of one piece to the pauses of its audio (decision 0065, D7): the token end
/// times of whisper.cpp miss C24. Times are ticks of 10 ms, and tick k is the frame of the 160
/// samples from k * 160 at 16 kHz.
enum WordEnds {
    static let samplesPerTick = 160
    /// A pause is at least 0.20 s under the floor.
    static let shortestGap = 20
    /// A word may take only a gap within 1.0 s of its token end, and an empty-interval word ends at
    /// most 1.0 s after its start.
    static let bandTicks = 100
    static let missCost = 30
    static let punctuatedMissCost = 100
    /// A spoken word holds no pause of 0.70 s or more, so a word over one has too much time.
    static let longPause = 70
    /// In a word of 2.50 s or less, the only edge with voice stays.
    static let shortWord = 250
    static let shortestVoice = 10

    /// Each word with start < end, never a zero length, and each end at or before the next start.
    /// A word that takes a gap ends at the gap start; the word after it starts at the gap end. A
    /// word whose end is then not after its start keeps its token times and gives its gap back.
    /// Then, in time order, a word that starts before the end of the word before it starts at that
    /// end, and an end after the next start moves to the next start. A word that still has
    /// end <= start (an empty token interval) ends at the first quiet frame after its start, capped
    /// at the next word start, at its start + 1.0 s, and at the piece end, or one tick after its
    /// start when that cap is not after it. Last, `oneEdge` shortens each word over a long pause.
    /// In a language with no spaces, a word of whisper is a phrase, so that step does not run.
    static func place(_ words: [TimedWord], samples: [Float], language: String) -> [TimedWord] {
        let levels = levels(of: samples)
        let floor = floor(of: levels)
        let gaps = gaps(in: levels, floor: floor)
        let taken = alignment(of: words, to: gaps)
        var placed: [TimedWord] = []
        var previousGap: Int?
        for (word, gap) in zip(words, taken) {
            var out = word
            var gap = gap
            if let previousGap { out.start = gaps[previousGap].upperBound }
            if let gap { out.end = gaps[gap].lowerBound }
            if out.end <= out.start {
                out = word
                gap = nil
            }
            placed.append(out)
            previousGap = gap
        }
        for k in placed.indices {
            if k > 0 { placed[k].start = max(placed[k].start, placed[k - 1].end) }
            let next = k + 1 < placed.count ? placed[k + 1].start : Int.max
            placed[k].end = min(placed[k].end, next)
            guard placed[k].end <= placed[k].start else { continue }
            let start = placed[k].start
            let cap = min(levels.count, start + bandTicks, next)
            if cap > start {
                let quiet = levels.indices.dropFirst(max(start + 1, 0)).first { levels[$0] <= floor } ?? levels.count
                placed[k].end = min(quiet, cap)
            } else {
                placed[k].end = start + 1
            }
        }
        guard !ThinSegments.unspacedLanguages.contains(language) else { return placed }
        let pauses = [0..<(levels.firstIndex { $0 > floor } ?? levels.count)] + gaps
        return placed.indices.map { k in
            oneEdge(
                placed[k], after: k > 0 ? placed[k - 1].end : nil,
                before: k + 1 < placed.count ? placed[k + 1].start : nil, pauses: pauses)
        }
    }

    /// The part of `word` at one edge, from 0.1 s to 1.0 s long, when the word holds a long pause.
    /// With VAD, whisper decodes the speech with the silence cut out, so a small error of a token time
    /// moves an edge over a whole pause. The levels do not tell which edge is right, so the end stays
    /// unless the start is over 1.0 s nearer to its neighbour (decision 0065, D7). A number can hold a
    /// real pause between its groups, so it changes only when long pauses take more than half of it.
    private static func oneEdge(
        _ word: TimedWord, after previousEnd: Int?, before nextStart: Int?, pauses: [Range<Int>]
    ) -> TimedWord {
        let span = word.start..<word.end
        let long = pauses.map { $0.clamped(to: span) }.filter { $0.count >= longPause }
        guard let first = long.first, let last = long.last else { return word }
        let isNumber = word.text.contains { $0.isNumber }
        if isNumber && long.map(\.count).reduce(0, +) * 2 <= span.count { return word }
        let startVoice = first.lowerBound - word.start
        let endVoice = word.end - last.upperBound
        let keepsStart: Bool
        if span.count <= shortWord && (startVoice >= shortestVoice) != (endVoice >= shortestVoice) {
            keepsStart = startVoice >= shortestVoice
        } else if previousEnd == nil && startVoice == 0 {
            keepsStart = false
        } else {
            let before = word.start - (previousEnd ?? 0)
            keepsStart = nextStart.map { $0 - word.end > before + bandTicks } ?? (before <= bandTicks)
        }
        var out = word
        if keepsStart {
            out.end = word.start + min(max(startVoice, shortestVoice), bandTicks)
        } else {
            out.start = word.end - min(max(endVoice, shortestVoice), bandTicks)
        }
        return out
    }

    /// The peak of each frame in dBFS, and -200 for a frame of zeros.
    static func levels(of samples: [Float]) -> [Double] {
        samples.withUnsafeBufferPointer { all in
            stride(from: 0, to: all.count, by: samplesPerTick).map { first in
                var peak: Float = 0
                vDSP_maxmgv(all.baseAddress! + first, 1, &peak, vDSP_Length(min(samplesPerTick, all.count - first)))
                return peak > 0 ? 20 * log10(Double(peak)) : -200
            }
        }
    }

    /// max(-40 dBFS, the 20th percentile of the frame peaks + 6 dB).
    static func floor(of levels: [Double]) -> Double {
        guard !levels.isEmpty else { return -40 }
        return max(-40, levels.sorted()[levels.count / 5] + 6)
    }

    /// Runs of frames at or under the floor of at least 0.20 s, after the first loud frame.
    static func gaps(in levels: [Double], floor: Double) -> [Range<Int>] {
        var gaps: [Range<Int>] = []
        var k = 0
        while k < levels.count {
            guard levels[k] <= floor else {
                k += 1
                continue
            }
            var j = k
            while j < levels.count && levels[j] <= floor { j += 1 }
            if j - k >= shortestGap && k > 0 { gaps.append(k..<j) }
            k = j
        }
        return gaps
    }

    static func distance(_ tick: Int, _ gap: Range<Int>) -> Int {
        tick < gap.lowerBound ? gap.lowerBound - tick : max(0, tick - gap.upperBound)
    }

    /// The gap index that each word takes, or nil: dynamic programming over the words and the gaps,
    /// both in time order, each gap to at most one word. A word that takes a gap costs the distance
    /// from its token end to the gap; a word with no gap costs 0.3 s, or 1.0 s when its text ends in
    /// punctuation (whisper.cpp writes one at a pause it hears). A trailing mark after a space does not
    /// count: French writes it at each question. A gap farther than 1.0 s from the token end is not allowed.
    static func alignment(of words: [TimedWord], to gaps: [Range<Int>]) -> [Int?] {
        enum Step { case miss, gap, carry }
        let n = words.count
        let m = gaps.count
        let width = m + 1
        var best = [Int](repeating: .max, count: (n + 1) * width)
        var back = [Step](repeating: .miss, count: (n + 1) * width)
        for j in 0...m { best[j] = 0 }
        for i in 1..<(n + 1) {
            let word = words[i - 1]
            let spoken = word.text.split(separator: " ").last { !$0.isTrailingMark }
            let miss = ",.?!;:".contains(spoken?.last ?? " ") ? punctuatedMissCost : missCost
            for j in 0...m {
                let cell = i * width + j
                best[cell] = best[cell - width] + miss
                back[cell] = .miss
                guard j >= 1 else { continue }
                let d = distance(word.end, gaps[j - 1])
                if d <= bandTicks, best[cell - width - 1] + d < best[cell] {
                    best[cell] = best[cell - width - 1] + d
                    back[cell] = .gap
                }
                if best[cell - 1] < best[cell] {
                    best[cell] = best[cell - 1]
                    back[cell] = .carry
                }
            }
        }
        var taken = [Int?](repeating: nil, count: n)
        var i = n
        var j = m
        while i > 0 {
            switch back[i * width + j] {
            case .carry:
                j -= 1
                continue
            case .gap:
                taken[i - 1] = j - 1
                j -= 1
            case .miss: break
            }
            i -= 1
        }
        return taken
    }
}
