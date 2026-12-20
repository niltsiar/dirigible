import AppKit
import DirigibleCore
import Foundation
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
        #expect(none == "No effects. Click to set the EQ.")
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
        model.setEQBypassed(true, track: "t1")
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
    /// follow glyph, the `FX` button, and the pan dial, on one line or two. A row with no glyph keeps
    /// 54 or 60 pt.
    @Test func theNameMinimumIsNeverNegative() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        let plain = try #require(session.track("t1"))
        let lines = [false, true].map {
            HeaderGlyphs(plain, secondLine: $0, followFits: true, fx: false, pan: false).nameMinWidth
        }
        #expect(lines == [54, 60], "a row with no glyph")
        try session.setRole(.dialogue, tracks: ["t1"])
        try session.setFollowTrack(true, tracks: ["t1"])
        let track = try #require(session.track("t1"))
        for secondLine in [false, true] {
            for (followFits, fx) in [(false, false), (false, true), (true, false), (true, true)] {
                for pan in [false, true] {
                    let width = HeaderGlyphs(track, secondLine: secondLine, followFits: followFits, fx: fx, pan: pan)
                        .nameMinWidth
                    #expect(width >= 0, "two lines \(secondLine), follow fits \(followFits), FX \(fx), pan \(pan)")
                }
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
        model.setEQBypassed(true, track: "t2")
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

    /// A row with no stage shows the off button from its gate. A row with an EQ shows the button at
    /// each width, so under the gate its name is shorter, and from the gate the two names are equal.
    /// On one line under the gate no layout text shows, so the difference is the button and its
    /// spacing. On two lines the layout text takes a part of it. Control: on two lines, the button
    /// under the gate cuts the name under 60 pt.
    @Test func theOffButtonShowsFromItsGate() async throws {
        let (model, studio) = try await model()
        let eq = try midBoost()
        try studio.edit(ripple: false) { session throws(SessionError) in try session.setEQ(["t2": eq]) }
        // The button of 14 pt and the spacing of 8 pt.
        let room = 22.0
        for (lane, gate) in [(50.0, TrackHeaders.fxOffWidth), (100, TrackHeaders.fxOffTwoLineWidth)] {
            let twoLines = lane >= 56
            func names(_ width: Double) throws -> (plain: Double, eq: Double) {
                let (window, host) = rows(model, studio, laneHeight: lane, width: width)
                defer { window.close() }
                let names = controls(host, in: host).filter { $0.kind == "name" }.map { Double($0.frame.width) }
                try #require(names.count == 2, "a name in each row at \(width)")
                return (names[0], names[1])
            }
            let under = try names(gate - 1)
            let shorter = under.plain - under.eq
            let shows = twoLines ? shorter > 1 : abs(shorter - room) <= 0.5
            #expect(shows, "\(lane) pt lanes at \(gate - 1): the EQ row only has the button: \(under)")
            if twoLines { #expect(under.eq < 60, "the button cuts the name under 60 pt at \(gate - 1): \(under)") }
            let from = try names(gate)
            #expect(abs(from.plain - from.eq) <= 0.5, "\(lane) pt lanes at \(gate): the off button shows: \(from)")
            #expect(from.plain >= (twoLines ? 60 : 54), "the name keeps its minimum at \(gate): \(from)")
        }
        await model.close()
    }
}
