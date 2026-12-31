import Foundation
import TestSupport
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// A swap of readings in the rendered mix (decision 0090, C18). The neighbors of the passage and the crossfades at
/// its edges are in the mix too.
struct ReadingRenderTests {
    enum Edit: CaseIterable {
        case none, trimStart, trimEnd, slip, gain, effect, rollEnd, lastPartLater, neighborOverEnd

        /// The edit moves no other clip and covers no frame, so reading 1 comes back with the audio around it.
        var isInPlace: Bool {
            switch self {
            case .none, .trimStart, .trimEnd, .slip, .gain, .effect: true
            case .rollEnd, .lastPartLater, .neighborOverEnd: false
            }
        }

        func apply(to package: MixPackage) throws {
            switch self {
            case .none: break
            case .trimStart: try package.session.trim("A", to: 10_500..<30_000)
            case .trimEnd: try package.session.trim("A", to: 10_000..<29_000)
            case .slip: try package.session.slip(["A"], by: 700)
            case .gain: try package.session.setGain(Gain(dB: -6)!, clip: "A")
            case .effect:
                let runs = try package.session.clipRuns(of: ["A"]).map {
                    RenderedRun(
                        run: $0, stem: "f NR", treatment: Treatment(.noise(.standard)), addedGain: Gain(dB: 3)!)
                }
                _ = try package.session.repoint(runs)
                let file = package.url.appending(path: "\(clipsFolderName)/f NR.wav")
                try writeFloatWAV(file, [ramp(frames: 40_000, channel: 2)])
            case .rollEnd: try package.session.roll("A", by: 1_000)
            case .lastPartLater:
                let last = try package.session.split("A", at: 20_000)
                try package.session.move(last, to: "t", start: 22_000)
            case .neighborOverEnd:
                try package.session.place(
                    Clip(id: "Z", file: "g", start: 28_000, offset: 45_000, length: 2_000), on: "t")
            }
        }
    }

    /// The crossfade of 10 ms at each edge of the passage that has a join.
    static func crossfadeEdges(_ session: inout Session) throws {
        let lane = session.tracks[0].clips
        let linked = lane.indices.filter { lane[$0].link != nil }
        for left in [try #require(linked.first) - 1, try #require(linked.last)] where lane.join(after: left) != .none {
            try session.setCrossfades([lane[left].id: 480])
        }
    }

    /// The clip "X" plays the file "g" at 0 to 48 000, and the take "A" of the file "f" replaces 10 000 to 30 000.
    @Test(arguments: Edit.allCases) func aSwapBackGivesTheMixOfBefore(edit: Edit) throws {
        let package = try MixPackage()
        try package.addFile("g", channels: [ramp(frames: 60_000)])
        try package.addFile("f", channels: [ramp(frames: 40_000, channel: 1)])
        try package.addTrack("t", clip: "X", file: "g", start: 0, offset: 0, length: 48_000)
        let whole: Range<Frames> = 0..<50_000
        let beforeTheTake = try package.mix(whole)

        let old = Clip(id: "X", file: "g", start: 0, offset: 10_000, length: 20_000)
        let new = Clip(id: "A", file: "f", start: 0, offset: 5_000, length: 20_000)
        var take = new
        take.start = 10_000
        take.link = PassageLink(passage: "p", position: 0)
        try package.session.place(take, on: "t")
        package.session.passages = [
            try Passage(
                id: "p", layout: .mono, playing: 2,
                readings: [
                    Reading(number: 1, length: 20_000, clips: [old]), Reading(number: 2, length: 20_000, clips: [new]),
                ], files: package.session.files)
        ]
        try Self.crossfadeEdges(&package.session)
        try edit.apply(to: package)
        try Self.crossfadeEdges(&package.session)
        let before = try package.mix(whole)
        try #require(maxError(before[0], beforeTheTake[0]) > 0.1, "the take sounds")

        try package.session.useReading(1, of: "p")
        let reading1 = try package.mix(whole)
        if edit.isInPlace {
            expectMix(reading1, beforeTheTake, "reading 1")
        } else {
            #expect(maxError(reading1[0], before[0]) > 0.1, "reading 1 sounds")
        }

        try package.session.useReading(2, of: "p")
        expectMix(try package.mix(whole), before, "the swap back")
    }
}
