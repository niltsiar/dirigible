import AppKit
import DirigibleCore
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The `FX` button of a header row (record 0083 D7, criterion C14 b). The test process builds no
/// SwiftUI accessibility tree for a hosted view, so the label and the value are checked through
/// `FXState` and on screen.
extension HeaderRowTests {
    /// An EQ with the mid band at +3.0 dB: not flat, so it is a stage.
    func midBoost(bypassed: Bool = false) throws -> TrackEQ {
        let gain = try #require(TrackEQ.Gain(tenths: 30))
        let mid = TrackEQ.Peak(hertz: 1_000, gain: gain, q: TrackEQ.flat.mid.q)
        return try TrackEQ(
            highPass: nil, low: TrackEQ.flat.low, mid: mid, high: TrackEQ.flat.high, isBypassed: bypassed)
    }

    /// A one-track session whose track has the stages of a case.
    func track(match: Bool?, eq: Bool?, compressor: Bool? = nil) throws -> Track {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        if let match {
            try session.setMatch(["t1": try matchOf()])
            try session.setMatchBypassed(match, tracks: ["t1"])
        }
        if let eq {
            let value = try midBoost(bypassed: eq)
            try session.setEQ(["t1": value])
        }
        if let compressor {
            let amount = try TrackCompressor.Amount(50)
            try session.setCompressor(["t1": TrackCompressor(amount: amount, isBypassed: compressor)])
        }
        return try #require(session.track("t1"))
    }

    /// Off with no stage, on with a stage that plays, bypassed with each stage bypassed. The value
    /// of each argument is the bypass of that stage; nil is no stage.
    @Test func eachStageSetsTheButtonState() throws {
        let cases: [(match: Bool?, eq: Bool?, state: FXState)] = [
            (nil, nil, .off), (false, nil, .on), (true, nil, .bypassed), (nil, false, .on), (nil, true, .bypassed),
            (false, true, .on), (true, false, .on), (true, true, .bypassed),
        ]
        for item in cases {
            let state = FXState(try track(match: item.match, eq: item.eq), sampleRate: 48_000)
            #expect(state == item.state, "match \(String(describing: item.match)), EQ \(String(describing: item.eq))")
        }
    }

    /// The Option-click bypasses each stage that plays as one undo step, and the next one turns each
    /// stage on again. A stage that was bypassed alone joins the bypass. A track with no stage makes
    /// no edit.
    @Test func optionClickBypassesEachStageThenRestoresEach() async throws {
        let (model, studio) = try await model(tracks: 2)
        let (match, eq) = (try matchOf(), try midBoost())
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setMatch(["t1": match])
            try session.setEQ(["t1": eq])
        }
        let playing = studio.session
        let revision = studio.sessionRevision

        model.toggleFXBypass("t1")
        let bypassed = try #require(studio.session.track("t1"))
        let matchOff = bypassed.match?.isBypassed == true
        #expect(matchOff && bypassed.eq.isBypassed, "Option-click bypasses each stage")
        #expect(studio.sessionRevision == revision + 1, "one edit")
        model.toggleFXBypass("t1")
        #expect(studio.session == playing && studio.sessionRevision == revision + 2, "each stage plays again")
        try studio.undo()
        let undone = try #require(studio.session.track("t1"))
        #expect(FXState(undone, sampleRate: 48_000) == .bypassed, "one undo step")

        try studio.undo()
        model.setEQPower(false, track: "t1")
        model.toggleFXBypass("t1")
        let joined = try #require(studio.session.track("t1"))
        #expect(
            FXState(joined, sampleRate: 48_000) == .bypassed && joined.match?.isBypassed == true,
            "the match joins the bypass")
        model.toggleFXBypass("t1")
        let restored = try #require(studio.session.track("t1"))
        #expect(restored.match == match && restored.eq == eq, "Option-click turns each stage on")

        let before = studio.sessionRevision
        model.toggleFXBypass("t2")
        #expect(studio.sessionRevision == before && model.alert == nil, "no stage: no edit")
        await model.close()
    }

    /// The Option-click bypasses the compressor with the other stages as one undo step, and the next
    /// one restores each stage. A compressor that was bypassed alone joins the bypass. A track with
    /// only a compressor bypasses it.
    @Test func optionClickBypassesTheCompressorWithTheOtherStages() async throws {
        let (model, studio) = try await model(tracks: 2)
        let (eq, amount) = (try midBoost(), try TrackCompressor.Amount(70))
        let compressor = TrackCompressor(amount: amount)
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setEQ(["t1": eq])
            try session.setCompressor(["t1": compressor, "t2": compressor])
        }
        let playing = studio.session
        let revision = studio.sessionRevision

        model.toggleFXBypass("t1")
        let bypassed = try #require(studio.session.track("t1"))
        #expect(bypassed.eq.isBypassed && bypassed.compressor.isBypassed, "the compressor joins the bypass")
        #expect(bypassed.compressor.amount == amount && studio.sessionRevision == revision + 1, "one edit")
        model.toggleFXBypass("t1")
        #expect(studio.session == playing && studio.sessionRevision == revision + 2, "each stage plays again")
        try studio.undo()
        #expect(FXState(try #require(studio.session.track("t1")), sampleRate: 48_000) == .bypassed, "one undo step")

        try studio.undo()
        model.setCompressorPower(false, track: "t1")
        model.toggleFXBypass("t1")
        let joined = try #require(studio.session.track("t1"))
        #expect(FXState(joined, sampleRate: 48_000) == .bypassed && joined.eq.isBypassed, "the EQ joins the bypass")
        model.toggleFXBypass("t1")
        #expect(studio.session.track("t1")?.compressor == compressor, "Option-click turns the compressor on")

        model.toggleFXBypass("t2")
        #expect(studio.session.track("t2")?.compressor == TrackCompressor(amount: amount, isBypassed: true))
        await model.close()
    }

    /// C17: at each header width, on one line and on two, with and without a take, each row shows the
    /// `FX` box of 18 x 18 pt after the boxes of its width: with no stage, with an EQ that plays, and with
    /// a bypassed one. Between two gates only the free width of the name changes, so the widths are the
    /// ends, each gate, and one point under it.
    @Test func everyRowShowsTheFXButtonAtEachWidth() async throws {
        let (model, studio) = try await model(tracks: 3)
        let (on, bypassed) = (try midBoost(), try midBoost(bypassed: true))
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setEQ(["t2": on, "t3": bypassed])
        }
        let oneLine = [
            TrackHeaders.followMatchWidth, TrackHeaders.panWidth, TrackHeaders.compactLoudnessWidth,
            TrackHeaders.layoutWidth, TrackHeaders.monitorWidth, TrackHeaders.muteSoloWidth,
        ]
        let twoLines = [
            TrackHeaders.monitorTwoLineWidth, TrackHeaders.muteSoloTwoLineWidth, TrackHeaders.faderTwoLineWidth,
            TrackHeaders.layoutTwoLineWidth, TrackHeaders.faderLiveWidth,
        ]
        for (lane, gates, take) in [
            (50.0, oneLine, false), (50, oneLine, true), (100, twoLines, false), (100, twoLines, true),
        ] {
            studio.transport = take ? .recording(take: 1) : .idle
            studio.liveTracks = take ? ["t1": LiveTrack(state: .recording, droppedFrames: 0, peak: 0.1)] : [:]
            var missing: [String] = []
            for width in [180, 480] + gates + gates.map({ $0 - 1 }) {
                let (window, host) = rows(model, studio, laneHeight: lane, width: width)
                let boxes = viewFrames("FocusRingView", under: host, in: host)
                let shown = TrackHeaders.boxes(width: width, twoLines: lane >= 56)
                let flags = shown == .all ? 4 : shown == .armMonitor ? 2 : 1
                for row in 0..<3 {
                    let line = boxes.filter { Int($0.midY / lane) == row }.sorted { $0.minX < $1.minX }
                    let isFX = line.count == flags + 1 && line.last?.size == NSSize(width: 18, height: 18)
                    if !isFX || (line.last?.maxX ?? 0) > width - 8 { missing.append("row \(row) at \(width)") }
                }
                window.close()
            }
            #expect(missing.isEmpty, "\(lane) pt lanes, take \(take): no FX box: \(missing.joined(separator: ", "))")
        }
        studio.transport = .idle
        await model.close()
    }

    /// C17: the gates of the pan dial and of the layout text are the narrowest widths with room for the
    /// part, so the layout text hides first, then the dial. One line: a row with a role, the follow
    /// glyph, `FX`, and a fault state. Two lines: a plain row that keeps a name of 60 pt. The layout text
    /// is its key in this process, so the test hides the text and reads its room from the name, which
    /// takes the free width. The failure text has each measured width.
    @Test func theLayoutTextHidesBeforeThePanDial() async throws {
        // A small control draws its text at 11 pt.
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        var text = 0.0
        for language in AppLanguage.allCases {
            let table = try stringsTable(language.rawValue)
            for key in [L10n.trackLayoutMono, .trackLayoutStereo] {
                let title = NSString(string: try #require(table[key.rawValue]))
                text = max(text, Double(title.size(withAttributes: [.font: font]).width))
            }
        }
        func name(_ host: NSView) -> Double {
            controls(host, in: host).first { $0.kind == "name" }.map { Double($0.frame.width) } ?? 0
        }
        let (model, studio) = try await model(tracks: 3)
        /// The narrowest whole width from `start` to the Monitor gate of one line where `fits` is true, by
        /// halves: no box changes in that range, so a wider row has more room.
        func narrowest(
            lane: Double, from start: Double, _ gates: HeaderGates, _ fits: (NSView, Double) -> Bool
        ) -> Double {
            var (low, high) = (start, TrackHeaders.monitorWidth)
            while low < high {
                let width = ((low + high) / 2).rounded(.down)
                let (window, host) = rows(model, studio, laneHeight: lane, width: width, gates: gates)
                if fits(host, width) { high = width } else { low = width + 1 }
                window.close()
            }
            return low
        }
        let hidden = HeaderGates(layoutTwoLines: .infinity)
        let twoLines = narrowest(lane: 100, from: TrackHeaders.muteSoloTwoLineWidth, hidden) { host, _ in
            name(host) >= 60 + 8 + text
        }
        try addFourMarks(model, studio)
        let forced = HeaderGates(follow: 0, pan: 0, layout: .infinity)
        let dial = narrowest(lane: 50, from: 180, forced) { host, width in outside(host, width: width).isEmpty }
        let oneLine = narrowest(lane: 50, from: 180, forced) { host, _ in name(host) >= 8 + text }
        await model.close()

        let measured = "pan dial \(dial), layout text \(oneLine) on one line and \(twoLines) on two (text \(text) pt)"
        #expect(TrackHeaders.panWidth == dial, "narrowest measured widths: \(measured)")
        #expect(TrackHeaders.layoutWidth == oneLine, "narrowest measured widths: \(measured)")
        #expect(TrackHeaders.layoutTwoLineWidth == twoLines, "narrowest measured widths: \(measured)")
        #expect(TrackHeaders.panWidth < TrackHeaders.layoutWidth, "the layout text hides first: \(measured)")
    }
}
