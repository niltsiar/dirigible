import CoreGraphics
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The gain envelope on the lanes (decision 0060, run 2026-10-18-envelope-ducking C9). A clip of
/// 400 pt (102,400 frames at 256 frames per point), scale 1, lanes of 100 px.
extension LaneRendererTests {
    static let envelopeLength = 102_400

    /// The lanes with the clip `c1` on `t1` and the envelope `points` of (file frame, dB).
    static func envelopeSession(_ points: [(Int, Double)]) throws -> Session {
        var session = try Self.session(length: envelopeLength)
        let envelope = try #require(
            GainEnvelope(points.map { GainEnvelope.Point(frame: Frames($0.0), gain: Gain(dB: $0.1)!) }))
        try session.setEnvelopes(["c1": envelope])
        return session
    }

    static func fullPeaks() -> [PeakColumn] { Array(repeating: PeakColumn(peak16: 65535, rms16: 0), count: 400) }

    /// The rows of `column` in lane 0 that hold the waveform or the gain line.
    static func drawn(_ pixels: OwnedPixels, column: Int) -> Int {
        (0..<100).filter { [LanePalette.light.peak, LanePalette.light.label].contains(pixels.pixel(column, $0)) }.count
    }

    /// A ridden clip at 100 pt that plays its file from frame 51,200: column c reads the file frame
    /// 51,200 + (c - 100) x 256. The ride is -6 dB on the first 100 pt of the window and -2 dB after,
    /// so the line and the waveform of column 150 are at -6 dB and of column 250 at -2 dB. A walk
    /// that drops the start or adds it reads -2 dB at column 150.
    @Test func aRiddenClipWithAnOffsetDrawsTheGainOfItsFileFrames() throws {
        let (offset, start, length) = (51_200, 25_600, Self.envelopeLength)
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: Frames(offset + length)))
        try session.addTrack("t1", name: "T1", layout: .mono)
        try session.place(
            Clip(id: "c1", file: "f1", start: Frames(start), offset: Frames(offset), length: Frames(length)), on: "t1")
        let ride = try #require(
            GainEnvelope(
                [(0, -6.0), (25_599, -6), (25_601, -2), (length, -2)].map {
                    GainEnvelope.Point(frame: Frames(offset + $0.0), gain: Gain(dB: $0.1)!)
                }))
        try session.setRides(["c1": ride])
        let peaks = Array(repeating: PeakColumn(peak16: 65535, rms16: 0), count: (offset + length) / 256)
        let pixels = try Self.render(Self.inputs(session, peaks: peaks), width: 520)

        for (column, dB) in [(150, -6.0), (250, -2.0)] {
            #expect(Self.rows(pixels, column: column, LanePalette.light.label) == [100 - Self.height(dB: dB)])
            let drawn = Self.drawn(pixels, column: column)
            #expect(abs(drawn - Self.height(dB: dB)) <= 1, "column \(column): \(drawn) rows, not \(dB) dB")
        }
    }

    /// One renderer keeps the layer gains of a clip between draws. After each change of the ride,
    /// the envelope, the clip start, the zoom, or the window, its pixels equal those of a new
    /// renderer, and each change of the inputs moves pixels. The ride steps at the middle of the
    /// file, so a kept gain of other inputs draws the line and the waveform at the wrong height.
    @Test func eachDrawAfterAChangeOfTheGainInputsEqualsANewRenderer() throws {
        let length = Self.envelopeLength
        func session(start: Int = 0, high: Double = -2, envelope: Double? = nil) throws -> Session {
            var session = Session(sampleRate: 48_000)
            try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: Frames(length)))
            try session.addTrack("t1", name: "T1", layout: .mono)
            try session.place(
                Clip(id: "c1", file: "f1", start: Frames(start), offset: 0, length: Frames(length)), on: "t1")
            func layer(_ points: [(Int, Double)]) throws -> GainEnvelope {
                try #require(
                    GainEnvelope(points.map { GainEnvelope.Point(frame: Frames($0.0), gain: Gain(dB: $0.1)!) }))
            }
            try session.setRides(["c1": layer([(0, -6), (length / 2, -6), (length / 2 + 1, high), (length, high)])])
            if let envelope { try session.setEnvelopes(["c1": layer([(0, envelope), (length, envelope)])]) }
            return session
        }
        var zoomed = Self.inputs(try session(start: 25_600, high: 4, envelope: -8), peaks: Self.fullPeaks())
        zoomed.scale = TimelineScale(framesPerPoint: 128)
        let steps: [(String, LaneInputs, x: Double)] = [
            ("first draw", Self.inputs(try session(), peaks: Self.fullPeaks()), 0),
            ("ride", Self.inputs(try session(high: 4), peaks: Self.fullPeaks()), 0),
            ("envelope", Self.inputs(try session(high: 4, envelope: -8), peaks: Self.fullPeaks()), 0),
            ("start", Self.inputs(try session(start: 25_600, high: 4, envelope: -8), peaks: Self.fullPeaks()), 0),
            ("zoom", zoomed, 0), ("scroll", zoomed, 60), ("scroll in the kept columns", zoomed, 300),
        ]
        let renderer = LaneRenderer()
        var previous: LaneInputs?
        for (name, inputs, x) in steps {
            let window = try #require(laneWindow(inputs, x: x, width: 400))
            func draw(_ renderer: LaneRenderer, _ inputs: LaneInputs) -> [[UInt32]] {
                let pixels = OwnedPixels(window)
                pixels.draw { renderer.draw(inputs, .light, into: $0) }
                return window.pixels.rows.map { pixels.row($0) }
            }
            let fresh = draw(LaneRenderer(), inputs)
            #expect(draw(renderer, inputs) == fresh, "\(name): the kept renderer draws other pixels")
            if let previous, previous != inputs {
                #expect(draw(LaneRenderer(), previous) != fresh, "\(name): the change moves no pixel")
            }
            previous = inputs
        }
    }
}
