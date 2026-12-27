import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Criteria R1 to R4 and the G11 draw of run 11c-2: the X of a crossfade. At 256 frames per point,
/// 100 pt lanes, and scale 2, a lane has 200 rows and a column has 128 frames. On t1, clip A (file
/// f1, offset 0) is x 0 to 100 and clip B (file f2, offset 25,600) is x 100 to 200, both of a
/// 0 dBFS signal. The crossfade at J (column 200) has L = 10,240 frames, so L/2 is 20 pt (40
/// columns): A sounds to column 240, and B from column 160.
struct CrossfadeRendererTests {
    static let label = LanePalette.light.label

    /// The inputs with A and B of `points` pt each, at `gain` dB, and a crossfade of `length`.
    /// With `seamless`, B plays on in f1 at `seamless` dB.
    static func inputs(points: Double = 100, gain: Double = 0, length: Frames = 10_240, seamless: Double? = nil)
        throws -> LaneInputs
    {
        let frames = Frames(Int(points * 256))
        let (bFile, bOffset): (FileID, Frames) = seamless == nil ? ("f2", 25_600) : ("f1", frames)
        let bGain = try #require(Gain(dB: seamless ?? gain))
        var session = Session(sampleRate: 48_000)
        for file in ["f1", "f2"] as [FileID] {
            try session.addFile(AudioFile(id: file, path: "\(file).wav", layout: .mono, length: 102_400))
        }
        try session.addTrack("t1", name: "T1", layout: .mono)
        try session.addTrack("t2", name: "T2", layout: .mono)
        let clipGain = try #require(Gain(dB: gain))
        try session.place(Clip(id: "A", file: "f1", start: 0, offset: 0, length: frames, gain: clipGain), on: "t1")
        try session.place(
            Clip(id: "B", file: bFile, start: frames, offset: bOffset, length: frames, gain: bGain), on: "t1")
        try session.setCrossfades(["A": length])
        return LaneRendererTests.inputs(session, peaks: GainLineRendererTests.full(102_400))
    }

    /// The pixels of the document points `x ..< x + width`.
    static func render(_ inputs: LaneInputs, x: Double = 0, width: Double = 220) throws -> OwnedPixels {
        let pixels = OwnedPixels(try #require(laneWindow(inputs, x: x, width: width, scale: 2)))
        pixels.draw { LaneRenderer().draw(inputs, .light, into: $0) }
        return pixels
    }

    /// The rows of lane 0 in `column` that have the label color.
    static func labelRows(_ pixels: OwnedPixels, _ column: Int) -> [Int] {
        (0..<200).filter { pixels.pixel(column, $0) == label }
    }

    /// The row of a line at the fade factor `factor` with `gain` dB: 200 - the rows of a 0 dBFS signal.
    static func row(_ factor: Double, gain: Double = 0) -> Int {
        200 - Int((min(max((gain + 20 * log10(factor) + 60) / 60, 0), 1) * 200).rounded())
    }

    /// A's fade-out at its sounding frame `k` (sounding length 30,720), and B's fade-in at its
    /// sounding frame `k`.
    static func a(_ k: Int) -> Double { sin(.pi / 2 * Double(30_720 - k) / 10_240) }
    static func b(_ k: Int) -> Double { sin(.pi / 2 * Double(k) / 10_240) }
}
