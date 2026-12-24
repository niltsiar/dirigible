import Testing

@testable import DirigibleApp

/// Which sections of the effects popover are folded (criteria C13 and C14 of run
/// ui-polish-release-9).
struct EffectFoldsTests {
    private let all = Set(TrackEffect.allCases)

    /// At the open, each used effect is unfolded and each unused one is folded.
    @Test func theOpenFoldsOnlyTheUnusedEffects() {
        #expect(EffectFolds(used: []).folded == all, "no effect in use")
        #expect(EffectFolds(used: all).folded == [], "each effect in use")
        for effect in TrackEffect.allCases {
            #expect(EffectFolds(used: [effect]).folded == all.subtracting([effect]), "\(effect) alone")
        }
    }

    @Test func anEffectThatBecomesUsedUnfolds() {
        var folds = EffectFolds(used: [])
        folds.sessionChanged(from: [], to: [.eq])
        #expect(folds.folded == all.subtracting([.eq]), "the EQ only")
        folds.sessionChanged(from: [.eq], to: all)
        #expect(folds.folded == [], "each other effect")
    }

    /// An effect that becomes unused stays unfolded. A change that keeps the used set, such as on to
    /// bypassed, keeps each fold, also one that the user made.
    @Test func nothingFoldsByItself() {
        var folds = EffectFolds(used: [.eq])
        folds.sessionChanged(from: [.eq], to: [])
        #expect(folds.folded == all.subtracting([.eq]), "the EQ stays unfolded")
        folds.toggle(.eq)
        folds.sessionChanged(from: [.eq], to: [.eq])
        #expect(folds.folded == all, "a fold of the user stays")
        folds.sessionChanged(from: [.eq], to: [.eq, .deess])
        #expect(folds.folded == all.subtracting([.deess]), "another effect leaves it")
    }

    /// Power on unfolds and power off folds nothing. The disclosure folds and unfolds.
    @Test func theSwitchUnfoldsAndTheDisclosureFolds() {
        var folds = EffectFolds(used: [.compressor])
        folds.powered(.compressor, on: false)
        #expect(!folds.isFolded(.compressor), "off keeps it unfolded")
        folds.powered(.noiseGate, on: false)
        #expect(folds.isFolded(.noiseGate), "off keeps it folded")
        folds.powered(.noiseGate, on: true)
        #expect(!folds.isFolded(.noiseGate), "on unfolds")
        folds.toggle(.noiseGate)
        #expect(folds.isFolded(.noiseGate), "folded by hand")
        folds.toggle(.noiseGate)
        #expect(!folds.isFolded(.noiseGate), "unfolded by hand")
    }
}
