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

    /// The compressor is a stage as the EQ is: it alone turns the button on, and a bypassed one with
    /// no other stage that plays gives bypassed. The value of each argument is the bypass of that
    /// stage; nil is no stage.
    @Test func theCompressorSetsTheButtonState() throws {
        let cases: [(match: Bool?, eq: Bool?, compressor: Bool?, state: FXState)] = [
            (nil, nil, false, .on), (nil, nil, true, .bypassed), (nil, true, false, .on), (nil, false, true, .on),
            (true, true, true, .bypassed), (true, nil, true, .bypassed), (true, nil, false, .on),
        ]
        for item in cases {
            let track = try track(match: item.match, eq: item.eq, compressor: item.compressor)
            let name = "match \(String(describing: item.match)), EQ \(String(describing: item.eq))"
            #expect(
                FXState(track, sampleRate: 48_000) == item.state,
                "\(name), compressor \(String(describing: item.compressor))")
        }
    }

    /// The tooltip has a line for the compressor after the EQ line, with a stage that plays and with
    /// a bypassed one, in English and Spanish. A track with no compressor has no such line.
    @Test func theHelpNamesTheCompressor() throws {
        let (en, es) = (try stringsTable("en"), try stringsTable("es"))
        func help(_ track: Track, _ table: [String: String]) -> String {
            FXState.help(track, sampleRate: 48_000) { table[$0.rawValue] ?? $0.rawValue }
        }
        let option = "Option-click to bypass or restore all effects."
        let on = help(try track(match: nil, eq: nil, compressor: false), en)
        #expect(on == "EQ off\nCompressor on\n" + option)
        let bypassed = help(try track(match: nil, eq: false, compressor: true), en)
        #expect(bypassed == "EQ on\nCompressor bypassed\n" + option)
        let spanish = help(try track(match: nil, eq: nil, compressor: false), es)
        #expect(spanish == "EQ desactivado\nCompresor activado\nOpción-clic para omitir o restaurar todos los efectos.")
        let none = help(try track(match: nil, eq: false), en)
        #expect(!none.contains("Compressor"), "no compressor, no line")
    }

    /// The tooltip has a line for the noise gate between the de-ess and the compressor lines (the
    /// signal order), on and bypassed, in English and Spanish. A track with no noise gate has no such
    /// line.
    @Test func theHelpNamesTheNoiseGate() throws {
        let (en, es) = (try stringsTable("en"), try stringsTable("es"))
        func help(_ track: Track, _ table: [String: String]) -> String {
            FXState.help(track, sampleRate: 48_000) { table[$0.rawValue] ?? $0.rawValue }
        }
        func track(bypassed: Bool, deess: Bool = false, compressor: Bool = false) throws -> Track {
            var session = Session(sampleRate: 48_000)
            try session.addTrack("t1", name: "Host", layout: .mono)
            try session.setNoiseGate(["t1": TrackNoiseGate(.standard, isBypassed: bypassed)])
            if deess { try session.setDeEss(["t1": TrackDeEss(.standard)]) }
            if compressor { try session.setCompressor(["t1": TrackCompressor(amount: try .init(50))]) }
            return try #require(session.track("t1"))
        }
        let option = "Option-click to bypass or restore all effects."
        #expect(help(try track(bypassed: false), en) == "EQ off\nNoise gate on\n" + option)
        #expect(help(try track(bypassed: true), en) == "EQ off\nNoise gate bypassed\n" + option)
        #expect(
            help(try track(bypassed: false, deess: true, compressor: true), en)
                == "EQ off\nDe-ess on\nNoise gate on\nCompressor on\n" + option)
        #expect(
            help(try track(bypassed: false), es)
                == "EQ desactivado\nPuerta de ruido activada\nOpción-clic para omitir o restaurar todos los efectos.")
        #expect(!help(try self.track(match: nil, eq: false), en).contains("Noise gate"), "no noise gate, no line")
    }

    /// VoiceOver reads the state, and the tooltip names the state of each stage, in English and
    /// Spanish.
    @Test func theValueAndTheHelpNameEachStage() throws {
        let (en, es) = (try stringsTable("en"), try stringsTable("es"))
        func value(_ state: FXState, _ table: [String: String]) -> String {
            state.value { table[$0.rawValue] ?? $0.rawValue }
        }
        #expect(value(.off, en) == "Off" && value(.on, en) == "On" && value(.bypassed, en) == "Bypassed")
        #expect(value(.off, es) == "Desactivados" && value(.on, es) == "Activados")
        #expect(value(.bypassed, es) == "Omitidos")
        func help(_ track: Track, _ table: [String: String]) -> String {
            FXState.help(track, sampleRate: 48_000) { table[$0.rawValue] ?? $0.rawValue }
        }
        let none = help(try track(match: nil, eq: nil), en)
        #expect(none == "No effects. Click to add an EQ, a de-ess, a noise gate, or a compressor.")
        let matched = help(try track(match: false, eq: nil), en)
        let option = "Option-click to bypass or restore all effects."
        #expect(matched == "Voice matched to take4-1-1 interview studio mics, 75%\nEQ off\n" + option)
        let both = help(try track(match: true, eq: true), en)
        #expect(both == "Voice matched to take4-1-1 interview studio mics, off\nEQ bypassed\n" + option)
        let equalized = help(try track(match: nil, eq: false), es)
        #expect(equalized == "EQ activado\nOpción-clic para omitir o restaurar todos los efectos.")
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

    /// The name of a row keeps a minimum width of 0 or more with each set of glyphs: a role, the
    /// follow glyph, and the pan dial, on one line or two. The `FX` button takes 26 pt of the 54 or
    /// 60 pt in each row.
    @Test func theNameMinimumIsNeverNegative() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        let plain = try #require(session.track("t1"))
        let lines = [false, true].map {
            HeaderGlyphs(plain, secondLine: $0, followFits: true, pan: false).nameMinWidth
        }
        #expect(lines == [28, 34], "a row with no glyph")
        try session.setRole(.dialogue, tracks: ["t1"])
        try session.setFollowTrack(true, tracks: ["t1"])
        let track = try #require(session.track("t1"))
        for secondLine in [false, true] {
            for (followFits, pan) in [(false, false), (false, true), (true, false), (true, true)] {
                let glyphs = HeaderGlyphs(track, secondLine: secondLine, followFits: followFits, pan: pan)
                #expect(glyphs.nameMinWidth >= 0, "two lines \(secondLine), follow fits \(followFits), pan \(pan)")
            }
        }
    }

    /// The button draws each state in its own pixels, and the rows of the other tracks stay as they
    /// were.
    @Test func eachStateDrawsItsOwnButton() async throws {
        let (model, studio) = try await model(tracks: 3)
        let off = try await rowPixels(model, studio)
        let eq = try midBoost()
        try studio.edit(ripple: false) { session throws(SessionError) in try session.setEQ(["t2": eq]) }
        let on = try await rowPixels(model, studio)
        model.setEQPower(false, track: "t2")
        let bypassed = try await rowPixels(model, studio)

        func changed(_ a: [[UInt32]], _ b: [[UInt32]], _ row: Int) -> Int {
            zip(a[row], b[row]).filter { $0 != $1 }.count
        }
        let (offOn, onBypassed) = (changed(off, on, 1), changed(on, bypassed, 1))
        let offBypassed = changed(off, bypassed, 1)
        #expect(offOn > 20 && onBypassed > 20, "on against off \(offOn), bypassed against on \(onBypassed) pixels")
        #expect(offBypassed > 10, "the outline of bypassed: \(offBypassed) pixels")
        let others = changed(off, bypassed, 0) + changed(off, bypassed, 2)
        #expect(others == 0, "the other rows stay: \(others) pixels")
        await model.close()
    }

    /// Ruling 9: each state has its own shape, so a state does not depend on a color. The off button
    /// has the box of M and S, 18 x 16 pt. A bypassed box has a line through it, and a pressed one is
    /// filled. The test reads the alpha of a box with no background.
    @Test func eachStateHasItsOwnShape() throws {
        func alpha(_ state: FXState, pressed: Bool = false) throws -> (NSSize, (Double, Double) -> Double) {
            let renderer = ImageRenderer(content: FXBox(state: state, pressed: pressed) { Image(systemName: "fx") })
            renderer.scale = 2
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            return (
                NSSize(width: Double(bitmap.pixelsWide) / 2, height: Double(bitmap.pixelsHigh) / 2),
                { x, y in Double(bitmap.colorAt(x: Int(x * 2), y: Int(y * 2))?.alphaComponent ?? 0) }
            )
        }
        let (size, off) = try alpha(.off)
        #expect(size == NSSize(width: 18, height: 16), "the size of the box: \(size)")
        // The middle of the left edge, the two ends of the line, and a free point over the glyph.
        let (edge, line, free) = ((0.5, 8.0), [(3.5, 12.6), (14.5, 3.4)], (9.0, 2.5))
        #expect(off(edge.0, edge.1) > 0.3, "off has a border: \(off(edge.0, edge.1))")
        #expect(line.allSatisfy { off($0.0, $0.1) < 0.1 } && off(free.0, free.1) < 0.1, "off has no line and no fill")
        let bypassed = try alpha(.bypassed).1
        #expect(line.allSatisfy { bypassed($0.0, $0.1) > 0.5 }, "bypassed has a line from corner to corner")
        #expect(bypassed(edge.0, edge.1) > 0.5 && bypassed(free.0, free.1) < 0.1, "bypassed has a border and no fill")
        #expect(try alpha(.on).1(free.0, free.1) > 0.9, "on is filled")
        #expect(try alpha(.off, pressed: true).1(free.0, free.1) > 0.1, "a pressed box has a fill")
    }

    /// C17: at each header width, on one line and on two, with and without a take, each row shows the
    /// `FX` box of 18 x 16 pt after the boxes of its width: with no stage, with an EQ that plays, and with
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
                    let isFX = line.count == flags + 1 && line.last?.size == NSSize(width: 18, height: 16)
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
