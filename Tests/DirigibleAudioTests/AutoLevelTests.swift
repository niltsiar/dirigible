import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// Run 8b criteria 1 to 4: `autoLevel` sets `clipTarget - measured`, clamped to ±20 dB (decisions
/// 0008 and 0031). A -30 dBFS sine reads -30 LUFS in stereo and -33 LUFS in mono.
struct AutoLevelTests {
    /// Records an issue that starts with `label` when the gain of `clip` is not within `tolerance`.
    static func expectGain(
        _ session: Session, _ clip: ClipID, _ expected: Double, tolerance: Double = 0.1, _ label: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let gain = session.clip(clip)?.clip.gain.dB
        let near = gain.map { abs($0 - expected) <= tolerance } ?? false
        #expect(
            near, "\(label): gain \(gain.map { "\($0)" } ?? "nil"), not \(expected)", sourceLocation: sourceLocation)
    }

    @Test func eachClipGetsTheTargetOfItsLayout() throws {
        let package = try MixPackage()
        try package.addFile("s", channels: tone([(20, -30)]))
        try package.addFile("m", channels: tone([(20, -30)], layout: .mono))
        try package.addTrack("t1", layout: .stereo, clip: "cs", file: "s", start: 0, offset: 0, length: 960_000)
        try package.addTrack("t2", layout: .mono, clip: "cm", file: "m", start: 0, offset: 0, length: 960_000)
        let (session, levels) = autoLevel(["cs", "cm"], .eachClip, of: package.session, in: package.url)
        Self.expectGain(session, "cs", 14, "stereo target")
        Self.expectGain(session, "cm", 14, "mono target")
        #expect(levels.count == 2, "levels: \(levels)")
        for id: ClipID in ["cs", "cm"] {
            guard case .leveled(_, let gain) = levels[id] else {
                Issue.record("level of \(id): \(String(describing: levels[id]))")
                continue
            }
            #expect(gain == session.clip(id)?.clip.gain, "level gain of \(id): \(gain)")
        }
    }
}
