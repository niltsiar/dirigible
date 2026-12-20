import DirigibleCore
import Foundation

private let tracks = Param.required("tracks", "The track IDs: one or more.", .strings(minItems: 1))
private let threshold = Param<String?>.optional(
    "threshold",
    "A string: off removes the noise gate, or the threshold in dBFS, a whole number from -80 to -20. On a track "
        + "with no noise gate it turns it on at a range of 20 dB.", .string)
private let range = Param<Int?>.optional(
    "range", "The largest cut in dB, 1 to 20. On a track with no noise gate it turns it on at -55 dBFS.",
    .integer(in: NoiseGate.ranges))
private let bypass = Param<Bool?>.optional(
    "bypass", "true plays the tracks with no noise gate and keeps its values, false plays the noise gate.", .boolean)

/// `track_gate` (decision 0088 D9).
let noiseGateTools = [
    Tool(
        "track_gate",
        "Set the noise gate of tracks, as dirigible track gate: it lowers the room noise in the pauses between "
            + "words. The noise gate plays live after the de-ess and with the compressor, and it changes no audio "
            + "file. An argument that is not given keeps its value; threshold off removes the noise gate and takes "
            + "no range, and a bypass on a track with no noise gate keeps it off. Give one line for each track: "
            + "\"<track>: gate <threshold> dBFS, range <range> dB\", with \", bypassed\" after it for a bypassed "
            + "noise gate, or \"<track>: gate off\".",
        [tracks, threshold, range, bypass], batch: .step
    ) { a throws(ToolError) in
        switch NoiseGateWork.parse(
            tracks: try a[tracks], threshold: try a[threshold], range: try a[range], bypass: try a[bypass])
        {
        case .failure(let error): throw error
        case .success(let work):
            return .edit(ripple: false) { session throws(SessionError) in try work.edit(&session) }
        }
    }
]
