import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Track fader C12 (F94): Track > Raise, Lower, and Reset Track Volume act on the tracks of the
/// range selection, each track from its own value, in one edit.
@Suite(.serialized) @MainActor struct TrackVolumeKeyTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    func model(tracks: Int = 3) async throws -> (SessionWindow, Studio) {
        try await timelineModel(try await timelinePackage(in: folder.url, tracks: tracks, seconds: 1), app: app)
    }

    func gains(_ studio: Studio) -> [Double] { studio.session.tracks.map(\.gain.dB) }

    func setGains(_ studio: Studio, _ values: [Double]) throws {
        try studio.edit(ripple: false) { session throws(SessionError) in
            for (track, dB) in zip(session.tracks.map(\.id), values) {
                try session.setGain(Gain(dB: dB)!, track: track)
            }
        }
    }

    @Test func theItemsStepEachTrackOfTheRangeInOneEdit() async throws {
        let (model, studio) = try await model()
        try setGains(studio, [-6, 2, 0])
        model.timeline.selection = .range(Marks(tracks: ["t1", "t2"]))
        let start = studio.sessionRevision

        model.run(.raiseVolume)
        #expect(gains(studio) == [-5, 3, 0], "C12: Raise adds 1 dB to each selected track")
        #expect(studio.sessionRevision == start + 1, "C12: one edit")
        model.run(.lowerVolume)
        model.run(.lowerVolume)
        #expect(gains(studio) == [-7, 1, 0], "C12: Lower removes 1 dB from each")
        model.run(.resetVolume)
        #expect(gains(studio) == [0, 0, 0], "C12: Reset sets 0 dB")
        try studio.undo()
        #expect(gains(studio) == [-7, 1, 0], "C12: one undo entry for the reset")
        await model.close()
    }
}

extension NSEvent.ModifierFlags {
    /// The AppKit flags of SwiftUI event modifiers.
    init(_ modifiers: EventModifiers) {
        self = []
        if modifiers.contains(.command) { insert(.command) }
        if modifiers.contains(.shift) { insert(.shift) }
        if modifiers.contains(.option) { insert(.option) }
        if modifiers.contains(.control) { insert(.control) }
    }
}
