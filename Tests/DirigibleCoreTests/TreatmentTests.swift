import Testing

@testable import DirigibleCore

/// The stored render values in Core, which the session reader parses (decision 0057 D10).
struct TreatmentTests {
    @Test func aKindRepeatsNoTreatment() throws {
        let twelve = Effect.noise(.standard)
        let six = Effect.noise(try #require(NoiseReduction(decibels: 6)))
        #expect(twelve.kind == .noise && six.kind == twelve.kind)
        #expect(Treatment([twelve, six]) == nil, "noise twice")
        #expect(Treatment([]) == nil)
        #expect(Treatment([six])?.effects == [six] && Treatment(twelve).effects == [twelve])
    }

    /// C17b: the chain order is hum, then noise, whatever the input order.
    @Test func humComesBeforeNoise() throws {
        let effects = try #require(Treatment([.noise(.standard), .hum(.hz50)])).effects
        #expect(effects == [.hum(.hz50), .noise(.standard)])
        #expect(Treatment([.hum(.hz50), .hum(.hz60)]) == nil, "hum twice")
        #expect(Hum(rawValue: 50) == .hz50 && Hum(rawValue: 60) == .hz60 && Hum(rawValue: 55) == nil)
    }

    static let debleed = Effect.debleed(Debleed(reference: "t2", decibels: 10, files: ["ref"])!)

    /// C11: a debleed level is alone in its treatment (decision 0087 D2). The near input: debleed
    /// alone builds.
    @Test func debleedWithOtherKindRefused() {
        let others: [Effect] = [
            .declip(.standard), .rumble(.standard), .hum(.hz50), .noise(.standard), .deess(.standard),
        ]
        for other in others {
            #expect(Treatment([Self.debleed, other]) == nil, "\(other.kind)")
            #expect(Treatment([other]) != nil, "\(other.kind) alone")
        }
        #expect(Treatment([Self.debleed])?.effects == [Self.debleed])
    }

    /// C11: a treatment with debleed saves at `debleedSessionVersion`; a declip treatment keeps 14.
    @Test func debleedOriginVersion() throws {
        #expect(Treatment(Self.debleed).fileVersion == debleedSessionVersion)
        #expect(Treatment(.declip(.standard)).fileVersion == 14)
    }

    /// C11, plan gate 1 item 16: de-clip reads samples that no filter changed, so debleed comes
    /// after declip and before the other kinds.
    @Test func debleedAfterDeclipInChain() {
        #expect(Effect.Kind.allCases == [.declip, .debleed, .rumble, .hum, .noise, .deess])
    }

    /// C11, plan gate 1 item 24: `Debleed.init?` refuses a track ID that a session cannot store, a
    /// Strength past each end of 0 to 20, and no reference file. The near inputs build.
    @Test func debleedTrackIDMustBeStorable() {
        for id in ["t\u{1}", "\u{FFFE}", "a\u{FFFF}"] as [TrackID] {
            #expect(
                Debleed(reference: id, decibels: 10, files: ["ref"]) == nil,
                "\(id.rawValue.unicodeScalars.map(\.value))")
        }
        #expect(Debleed(reference: "t é 2", decibels: 10, files: ["ref"])?.reference == "t é 2")
        #expect(Debleed(reference: "t2", decibels: -1, files: ["ref"]) == nil)
        #expect(Debleed(reference: "t2", decibels: 21, files: ["ref"]) == nil)
        #expect(Debleed(reference: "t2", decibels: 0, files: ["ref"])?.decibels == 0)
        #expect(Debleed(reference: "t2", decibels: 20, files: ["b", "a"])?.files == ["b", "a"])
        #expect(Debleed(reference: "t2", decibels: 10, files: []) == nil)
    }
}
