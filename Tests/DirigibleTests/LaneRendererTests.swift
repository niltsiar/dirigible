import CoreGraphics
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The lane pixels of decision 0017 (timeline-view criteria 9 and 23). Each test draws at 256
/// frames per point and scale 1, so pixel column c is level-0 bin c. Lanes are 100 px high.
struct LaneRendererTests {
    static let zero = PeakColumn(peak16: 0, rms16: 0)

    /// Peaks with the level-0 bins `bins` (256 frames each); the upper levels hold the maximum.
    static func peaks(_ bins: [PeakColumn]) -> Peaks {
        let top = PeakColumn(peak: bins.map(\.peak).max() ?? 0, rms: bins.map(\.rms).max() ?? 0)
        return Peaks(
            frames: Frames(bins.count * 256), stamp: FileStamp(size: 0, seconds: 0, nanoseconds: 0), channels: 1,
            sampleRate: 48_000, levels: [bins, [top], [top]])
    }

    /// Tracks `t1` and `t2`, each with one clip of `length` frames of its own file at 0.
    static func session(length: Int = 1024, clipGain: Double = 0, trackGain: Double = 0) throws -> Session {
        var session = Session(sampleRate: 48_000)
        for n in 1...2 {
            let file = FileID("f\(n)")
            try session.addFile(AudioFile(id: file, path: "f\(n).wav", layout: .mono, length: Frames(length)))
            try session.addTrack(TrackID("t\(n)"), name: "T\(n)", layout: .mono)
            try session.place(
                Clip(
                    id: ClipID("c\(n)"), file: file, start: 0, offset: 0, length: Frames(length),
                    gain: Gain(dB: clipGain)!), on: TrackID("t\(n)"))
            try session.setGain(Gain(dB: trackGain)!, track: TrackID("t\(n)"))
        }
        return session
    }

    static func inputs(
        _ session: Session, peaks: [PeakColumn] = [], missing: [FileID: MediaFault] = [:], marks: Marks = Marks()
    ) -> LaneInputs {
        LaneInputs(
            session: session, peaks: ["f1": .ready(Self.peaks(peaks)), "f2": .ready(Self.peaks(peaks))],
            missingMedia: missing, selection: .range(marks), scale: TimelineScale(framesPerPoint: 256), laneHeight: 100,
            range: .standard)
    }

    /// The pixels of a draw of the document points 0 ..< `width` of all lanes at `scale`.
    static func render(_ inputs: LaneInputs, _ palette: LanePalette = .light, width: Double, scale: Double = 1) throws
        -> OwnedPixels
    {
        let pixels = OwnedPixels(try #require(laneWindow(inputs, width: width, scale: scale)))
        pixels.draw { LaneRenderer().draw(inputs, palette, into: $0) }
        return pixels
    }

    /// The rows of `column` in lane 0 that have `color`.
    static func rows(_ pixels: OwnedPixels, column: Int, lane: Int = 0, _ color: UInt32) -> [Int] {
        (lane * 100..<(lane + 1) * 100).filter { pixels.pixel(column, $0) == color }
    }

    /// The lane color fills the gaps before, between, and after the clips, also where the last
    /// draw into the same pixels had a clip.
    @Test func theGapsBetweenClipsHaveTheLaneColor() throws {
        func session(_ clips: [(start: Int, length: Int)]) throws -> Session {
            var session = Session(sampleRate: 48_000)
            try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: 2560))
            try session.addTrack("t1", name: "T1", layout: .mono)
            for (n, clip) in clips.enumerated() {
                try session.place(
                    Clip(
                        id: ClipID("c\(n)"), file: "f1", start: Frames(clip.start * 256), offset: 0,
                        length: Frames(clip.length * 256)), on: "t1")
            }
            return session
        }
        let pixels = try Self.render(Self.inputs(try session([(0, 10)])), width: 10)
        let next = Self.inputs(try session([(2, 2), (5, 2)]))

        pixels.draw { LaneRenderer().draw(next, .light, into: $0) }

        let colors = (0..<10).map { pixels.pixel($0, 50) }
        let (lane, clip) = (LanePalette.light.lane, LanePalette.light.clip)
        #expect(colors == [lane, lane, clip, clip, lane, clip, clip, lane, lane, lane])
    }

    /// Plan gate 1 item 1: a draw writes every pixel of its rect and no pixel outside it. The rect
    /// is columns 3 ..< 9 of lane 2, in pixels that start as a sentinel. Clip c2 covers it, the
    /// band of the selected t1 and t2 passes it on both sides (columns 2 ..< 11), and the lines of
    /// a marker (column 5) and of the in and out points (columns 2 and 11) cross every lane. A
    /// second draw of the same rect over the first gives the same pixels: the band halves each
    /// pixel once.
    @Test func aDrawWritesOnlyInsideItsRect() throws {
        var session = try Self.session(length: 4096)
        try session.setMarker(Marker(id: "m1", name: "M", position: Frames(256 * 5), kind: .marker))
        let loud = PeakColumn(peak16: 65535, rms16: 32768)
        let inputs = Self.inputs(
            session, peaks: Array(repeating: loud, count: 16),
            marks: Marks(inPoint: Frames(256 * 2), outPoint: Frames(256 * 11), tracks: ["t1", "t2"]))
        let sentinel: UInt32 = 0xFF12_3456
        let pixels = OwnedPixels(try #require(laneWindow(inputs, width: 12)), fill: sentinel)
        let rect = PixelRect(columns: 3..<9, rows: 100..<200)

        pixels.draw(rect) { LaneRenderer().draw(inputs, .light, into: $0) }

        let outside = pixels.window.pixels.rows.flatMap { row in
            pixels.window.pixels.columns.filter { !(rect.rows.contains(row) && rect.columns.contains($0)) }
                .map { pixels.pixel($0, row) }
        }
        #expect(outside.allSatisfy { $0 == sentinel }, "\(Set(outside).map { String($0, radix: 16) })")
        let inside = rect.rows.flatMap { row in rect.columns.map { pixels.pixel($0, row) } }
        #expect(!inside.contains(sentinel), "every pixel of the rect")
        #expect(pixels.pixel(5, 150) == LanePalette.light.marker, "the marker line")
        #expect(pixels.pixel(6, 105) == LanePalette.light.selected(LanePalette.light.peak), "the band")
        pixels.draw(rect) { LaneRenderer().draw(inputs, .light, into: $0) }
        #expect(rect.rows.flatMap { row in rect.columns.map { pixels.pixel($0, row) } } == inside)
    }

    /// Plan gate 1 item 1 and the fractional-origin seam of the timeline-scroll run: at scale 2 and
    /// an origin of 2666 px (1333 pt), a draw of columns 0 ..< k and one of k ..< n (k odd: the
    /// second draw starts at a half point) give the pixels of one draw of 0 ..< n. The pixels start
    /// as a garbage color, and none of it shows. The zoom is not a power of two, so the clip edges,
    /// the band, and the lines fall at fractions of a pixel.
    @Test func twoPartialDrawsEqualOneFullDraw() throws {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: 2_000_000))
        for n in 1...3 { try session.addTrack(TrackID("t\(n)"), name: "T\(n)", layout: .mono) }
        var random = SplitMix(seed: 5)
        for n in 0..<120 {
            let start = 1_700_000 + Int(random.next() % 400_000)
            try session.place(
                Clip(
                    id: ClipID("c\(n)"), file: "f1", start: Frames(start), offset: Frames(Int(random.next() % 1000)),
                    length: Frames(300 + Int(random.next() % 20_000))), on: TrackID("t\(n % 3 + 1)"))
        }
        try session.setMarker(Marker(id: "m1", name: "M", position: 1_781_234, kind: .marker))
        let inputs = LaneInputs(
            session: session, peaks: ["f1": .ready(randomPeaks(frames: 2_000_000))],
            missingMedia: ["f1": .short(12_345)],
            selection: .range(Marks(inPoint: 1_780_001, outPoint: 1_830_777, tracks: ["t2"])),
            scale: TimelineScale(framesPerPoint: 1333.37), laneHeight: 100, range: .standard)
        let window = try #require(laneWindow(inputs, x: 1333, width: 100, scale: 2))
        #expect(window.pixels.columns == 2666..<2866)
        let one = OwnedPixels(window, fill: 0xFFAB_CDEF)
        one.draw { LaneRenderer().draw(inputs, .light, into: $0) }
        let (k, rows) = (2666 + 77, window.pixels.rows)

        let two = OwnedPixels(window, fill: 0xFFAB_CDEF)
        two.draw(PixelRect(columns: 2666..<k, rows: rows)) { LaneRenderer().draw(inputs, .light, into: $0) }
        two.draw(PixelRect(columns: k..<2866, rows: rows)) { LaneRenderer().draw(inputs, .light, into: $0) }

        let wrong = rows.flatMap { row in window.pixels.columns.filter { one.pixel($0, row) != two.pixel($0, row) } }
        #expect(wrong.isEmpty, "\(wrong.count) pixels differ, the first at column \(wrong.first ?? 0)")
        #expect(!rows.contains { one.row($0).contains(0xFFAB_CDEF) }, "the garbage color shows")
    }

    // MARK: Fades (decision 0035)

    /// A 0 dBFS DC clip of 400 pt (102,400 frames) on t1 with a fade-in of 100 pt and a fade-out of
    /// 50 pt.
    static func fadedSession() throws -> Session {
        var session = try Self.session(length: 102_400)
        try session.setFades(["c1": #require(Fades(fadeIn: 25_600, fadeOut: 12_800))])
        return session
    }

    /// The column-max fade factor of the C23 closed form, for a column of 256 frames from `k`.
    static func factor(_ k: Int) -> Double {
        var factor = 1.0
        if k < 25_600 { factor *= sin(.pi / 2 * Double(min(k + 256, 25_600)) / 25_600) }
        if k + 256 > 89_600 { factor *= sin(.pi / 2 * Double(102_400 - max(k, 89_600)) / 12_800) }
        return factor
    }

    /// The waveform height in a 100 px lane of a 0 dBFS signal at `dB`.
    static func height(dB: Double) -> Int {
        let fraction = (dB + 60) / 60
        return fraction <= 0 ? 0 : Int((min(fraction, 1) * 100).rounded())
    }

    /// Fades C23: each column has the dB height of the maximum fade factor over its frames, and full
    /// height past the fades. At fit zoom a 0.5 s fade under one column keeps the column full.
    @Test func aFadeShapesTheWaveform() throws {
        let full = Array(repeating: PeakColumn(peak16: 65535, rms16: 0), count: 400)
        let pixels = try Self.render(Self.inputs(Self.fadedSession(), peaks: full), width: 400)
        let palette = LanePalette.light
        let misses = (0..<400).filter { column in
            let drawn = (0..<100).filter { [palette.peak, palette.label].contains(pixels.pixel(column, $0)) }.count
            return abs(drawn - Self.height(dB: 20 * log10(Self.factor(column * 256)))) > 1
        }
        #expect(misses.isEmpty, "columns off the dB map of the fade: \(misses)")
        #expect(Self.rows(pixels, column: 0, palette.peak).count < 50, "column 0 is not full height")

        var fit = try Self.session(length: 480_000)
        try fit.setFades(["c1": #require(Fades(fadeIn: 24_000, fadeOut: 24_000))])
        var inputs = Self.inputs(fit, peaks: Array(repeating: PeakColumn(peak16: 65535, rms16: 0), count: 1875))
        inputs.scale = TimelineScale(framesPerPoint: 96_000)
        let fitPixels = try Self.render(inputs, width: 5)
        let first = (0..<100).filter { [palette.peak, palette.label].contains(fitPixels.pixel(0, $0)) }.count
        #expect(first >= 99, "fit zoom: the first column keeps full height (\(first) px)")
    }
}
