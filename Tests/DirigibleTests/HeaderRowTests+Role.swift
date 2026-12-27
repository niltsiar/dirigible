import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The role strip and glyph of a header row (decision 0060, C13, U12, ui-audit A7).
extension HeaderRowTests {
    /// The glyph comes out of the name width, so a row with a role and a full live state stays
    /// inside the row at each width gate.
    @Test func aRowWithARoleStaysInsideTheRowAtEachWidthGate() async throws {
        let (model, studio) = try await model(tracks: 3)
        studio.liveTracks["t1"] = LiveTrack(state: .deviceLost, droppedFrames: 0, peak: 0)
        studio.liveTracks["t2"] = LiveTrack(
            state: .recording, droppedFrames: 3, peak: 0.1, shortTerm: LUFS(value: -17.4))
        model.setRole(.dialogue, tracks: ["t1"])
        model.setRole(.music, tracks: ["t2", "t3"])
        let forms = [
            (50.0, [TrackHeaders.muteSoloWidth, TrackHeaders.monitorWidth, TrackHeaders.compactLoudnessWidth]),
            (
                100.0,
                [TrackHeaders.muteSoloTwoLineWidth, TrackHeaders.monitorTwoLineWidth, TrackHeaders.faderTwoLineWidth]
            ),
        ]
        for (lane, widths) in forms {
            for width in widths {
                let (window, host) = rows(model, studio, laneHeight: lane, width: width)
                let out = outside(host, width: width)
                #expect(out.isEmpty, "inside the row: \(lane) pt lanes at \(width) pt: \(out)")
                window.close()
            }
        }
        await model.close()
    }
}
