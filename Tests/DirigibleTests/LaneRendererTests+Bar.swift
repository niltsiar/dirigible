import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The clip bar (timeline clarity C19, C20, C24, C25): a band at the top of each clip box of 60 pt
/// or wider in a lane of 60 pt or taller, with the clip name in it. One clip `c1` on `t1` from 0,
/// at 256 frames per point. A 100 pt box has its start handle at 0 to 8 pt and its end handle at
/// 92 to 100 pt, rows 0 to 8 pt, so the tests read the columns between them.
@MainActor struct LaneRendererBarTests {
    nonisolated static let palettes = [LanePalette.light, LanePalette.dark(accent: 0xFFFF_2D55)]
    static let quiet = PeakColumn(peak16: 0, rms16: 0)
    static let loud = PeakColumn(peak16: 65535, rms16: 0)

    /// `c1` of `frames` frames, with the fades and the envelope when given.
    static func session(
        frames: Int = 25_600, path: String = "f1.wav", fades: Fades? = nil, envelope: GainEnvelope? = nil
    ) throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f1", path: path, layout: .mono, length: Frames(frames)))
        try session.addTrack("t1", name: "T1", layout: .mono)
        try session.place(Clip(id: "c1", file: "f1", start: 0, offset: 0, length: Frames(frames)), on: "t1")
        if let fades { try session.setFades(["c1": fades]) }
        if let envelope { try session.setEnvelopes(["c1": envelope]) }
        return session
    }

    static func inputs(_ session: Session, _ column: PeakColumn = quiet, laneHeight: Double = 100) -> LaneInputs {
        var inputs = LaneRendererTests.inputs(session, peaks: Array(repeating: column, count: 400))
        inputs.selection = .none
        inputs.laneHeight = laneHeight
        return inputs
    }

    /// The lane pixels with no label.
    static func plain(_ inputs: LaneInputs, _ palette: LanePalette, scale: Double, width: Double = 120) throws
        -> OwnedPixels
    {
        try LaneRendererTests.render(inputs, palette, width: width, scale: scale)
    }

    /// The chip of the one clip label of `inputs`.
    static func chip(_ inputs: LaneInputs, scale: Double) throws -> NSRect {
        let pixels = OwnedPixels(try #require(laneWindow(inputs, width: 120, scale: scale)))
        var chip: NSRect?
        pixels.draw { chip = ClipLabel.labels(inputs, live: nil, in: $0).first?.chip }
        return try #require(chip, "the clip has a label")
    }

    @Test(arguments: palettes, [1.0, 2.0])
    func theClipBarDrawsOnlyOnWideBoxesInTallLanes(palette: LanePalette, scale: Double) throws {
        let s = Int(scale)
        let (column, rows, edge) = (30 * s, 4 * s..<14 * s, 15 * s - 1)
        func isBar(_ pixels: OwnedPixels) -> Bool { rows.allSatisfy { pixels.pixel(column, $0) == palette.bar } }
        func isClip(_ pixels: OwnedPixels) -> Bool { rows.allSatisfy { pixels.pixel(column, $0) == palette.clip } }

        let wide = try Self.plain(Self.inputs(try Self.session(frames: 15_360), laneHeight: 60), palette, scale: scale)
        #expect(isBar(wide), "a box of 60 pt in a lane of 60 pt has the bar")
        #expect(wide.pixel(column, edge) == palette.barEdge, "the edge in the bar bottom row")
        #expect(wide.pixel(column, edge + 1) == palette.clip, "the clip fill under the bar")

        let narrow = try Self.plain(
            Self.inputs(try Self.session(frames: 15_334), laneHeight: 60), palette, scale: scale)
        #expect(isClip(narrow), "a box of 59.9 pt has no bar")
        #expect(narrow.pixel(column, edge) == palette.clip, "and no edge")
        let short = try Self.plain(Self.inputs(try Self.session(), laneHeight: 59), palette, scale: scale)
        #expect(isClip(short), "a lane of 59 pt has no bar")

        let loud = try Self.plain(Self.inputs(try Self.session(), Self.loud), palette, scale: scale)
        #expect(loud.pixel(column, 4 * s) == palette.peak, "a full-scale column covers the bar")

        var missing = Self.inputs(try Self.session(frames: 15_360), laneHeight: 60)
        missing.missingMedia = ["f1": .missing]
        let red = try Self.plain(missing, palette, scale: scale)
        #expect(rows.allSatisfy { red.pixel(column, $0) == palette.missing }, "a missing-media box has no bar")
        #expect(red.pixel(column, edge) == palette.missing, "and no edge")

        // 7,680 frames of the file are real: the bar runs to the red column at 30 pt.
        var cut = Self.inputs(try Self.session(frames: 15_360), laneHeight: 60)
        cut.missingMedia = ["f1": .short(7_680)]
        let half = try Self.plain(cut, palette, scale: scale)
        for left in [20 * s, 30 * s - 1] {
            #expect(rows.allSatisfy { half.pixel(left, $0) == palette.bar }, "the bar left of the red column \(left)")
            #expect(half.pixel(left, edge) == palette.barEdge, "the edge left of it")
        }
        for right in [30 * s, 40 * s] {
            #expect(rows.allSatisfy { half.pixel(right, $0) == palette.missing }, "the red from column \(right)")
            #expect(half.pixel(right, edge) == palette.missing, "no edge in the red")
            #expect(half.pixel(right, 60 * s - 1) == palette.missingOutline, "the outline in the red")
        }

        var band = Self.inputs(try Self.session(frames: 15_360), laneHeight: 60)
        band.selection = .range(Marks(inPoint: 0, outPoint: 15_360, tracks: ["t1"]))
        #expect(
            try Self.plain(band, palette, scale: scale).pixel(column, 4 * s) == palette.selected(palette.bar),
            "the range band over the bar")
        var set = Self.inputs(try Self.session(frames: 15_360), laneHeight: 60)
        set.selection = .clips(try #require(ClipSet(["c1"])))
        #expect(
            try Self.plain(set, palette, scale: scale).pixel(column, 4 * s) == palette.tinted(palette.bar),
            "the clip set tint over the bar")

        // A partial draw of the bar columns gives the pixels of the full draw.
        let inputs = Self.inputs(try Self.session(frames: 15_360), laneHeight: 60)
        let full = try Self.plain(inputs, palette, scale: scale)
        let part = OwnedPixels(try #require(laneWindow(inputs, width: 120, scale: scale)))
        part.draw(PixelRect(columns: 20 * s..<40 * s, rows: 0..<60 * s)) {
            LaneRenderer().draw(inputs, palette, into: $0)
        }
        let same = (20 * s..<40 * s).allSatisfy { c in
            (0..<60 * s).allSatisfy { full.pixel(c, $0) == part.pixel(c, $0) }
        }
        #expect(same, "a partial draw")
    }
}

extension CGRect {
    fileprivate init(_ x: Double, _ y: Double, _ width: Double, _ height: Double) {
        self.init(x: x, y: y, width: width, height: height)
    }
}
