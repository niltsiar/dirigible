import DirigibleCore
import Foundation

/// The time grid of the timeline (decision 0020): the label ticks of the ruler, the lines that
/// View > Grid shows, and the snap targets of a drag. The step is the first of `steps` with 80 pt or
/// more between two lines at the zoom. Line k is at frame `(k * step * rate + 500) / 1000`, in
/// integer math, so a line is a whole frame at each zoom.
public struct TimeGrid: Equatable, Sendable {
    /// The steps in whole milliseconds. Past the last, the step is `pastTheList`.
    static let steps = [
        100, 500, 1_000, 2_000, 5_000, 10_000, 15_000, 30_000, 60_000, 120_000, 300_000, 600_000, 900_000, 1_800_000,
        3_600_000,
    ]
    static let pastTheList = 7_200_000
    /// The least distance between two lines (points).
    static let spacing = 80.0

    /// The step in whole milliseconds.
    public let step: Int
    let rate: Int

    public init(scale: TimelineScale, rate: Int) {
        let rate = max(1, rate)
        self.rate = rate
        // `step * rate / 1000` frames per line, at least `spacing` points apart, with no division.
        step =
            Self.steps.first { Double($0 * rate) >= 1000 * Self.spacing * scale.framesPerPoint }
            ?? Self.pastTheList
    }

    /// The frame of line `index`.
    func line(_ index: Int) -> Frames { Frames((index * step * rate + 500) / 1000) }

    /// The number of the last line at or before `frame`, for a frame of 0 or more.
    private func index(atOrBefore frame: Frames) -> Int {
        var index = frame.count * 1000 / (step * rate)
        while line(index) > frame { index -= 1 }
        while line(index + 1) <= frame { index += 1 }
        return index
    }

    /// The frame of each line in `range`, the ends included. No line is before frame 0.
    public func lines(in range: ClosedRange<Frames>) -> [Frames] {
        guard range.upperBound >= .zero else { return [] }
        var index = index(atOrBefore: max(.zero, range.lowerBound))
        if line(index) < range.lowerBound { index += 1 }
        var lines: [Frames] = []
        while line(index) <= range.upperBound {
            lines.append(line(index))
            index += 1
        }
        return lines
    }

    /// The line nearest to `frame`; the earlier one at an equal distance.
    public func nearest(to frame: Frames) -> Frames {
        let before = index(atOrBefore: max(.zero, frame))
        let (earlier, later) = (line(before), line(before + 1))
        return frame - earlier <= later - frame ? earlier : later
    }
}
