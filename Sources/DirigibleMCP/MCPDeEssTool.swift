import DirigibleCore
import Foundation

private let tracks = Param.required("tracks", "The track IDs: one or more.", .strings(minItems: 1))
private let cut = Param<String?>.optional(
    "cut", "A string: off removes the de-ess, or the largest cut in dB, a whole number from 1 to 40.", .string)
private let hz = Param<Int?>.optional(
    "hz", "The frequency of the de-ess in Hz, 2000 to 16000. On a track with no de-ess it turns it on at 10 dB.",
    .integer(in: DeEss.hertzRange))
private let bypass = Param<Bool?>.optional(
    "bypass", "true plays the tracks with no de-ess and keeps its values, false plays the de-ess.", .boolean)

/// `track_deess` (decision 0086). Its own file because `MCPToolTable.swift` and `MCPClipTools.swift`
/// are near their size limit.
let deessTools = [
    Tool(
        "track_deess",
        "Soften harsh \"s\" sounds of tracks, as dirigible track deess. The de-ess plays live after the voice "
            + "match and the EQ, before the compressor, and it changes no audio file. An argument that is not "
            + "given keeps its value; cut off removes the de-ess and takes no hz, hz on a track with no de-ess turns it on at 10 "
            + "dB, and a bypass on a track with no de-ess keeps it off. A frequency at or over 0.45 times the "
            + "session rate is refused. Give one line for each track: \"<track>: deess <cut> dB at <hz> Hz\", "
            + "with \", bypassed\" after it for a bypassed de-ess, or \"<track>: deess off\".",
        [tracks, cut, hz, bypass], batch: .step
    ) { a throws(ToolError) in
        switch DeEssWork.parse(tracks: try a[tracks], cut: try a[cut], hertz: try a[hz], bypass: try a[bypass]) {
        case .failure(let error): throw error
        case .success(let work):
            return .edit(ripple: false) { session throws(SessionError) in try work.edit(&session) }
        }
    }
]
