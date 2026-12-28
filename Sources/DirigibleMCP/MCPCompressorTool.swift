import DirigibleCore
import Foundation

private let tracks = Param.required("tracks", "The track IDs: one or more.", .strings(minItems: 1))
private let amount = Param<String?>.optional(
    "amount", "A string: off removes the compressor, or the dial value, a whole number from 1 to 100.", .string)
private let bypass = Param<Bool?>.optional(
    "bypass", "true plays the tracks with no compressor and keeps the amount, false plays the compressor.",
    .boolean)

/// `track_compressor` (decision 0084 D7). Its own file because `MCPToolTable.swift` is near its size
/// limit.
let compressorTools = [
    Tool(
        "track_compressor",
        "Set the one-dial compressor of tracks, as dirigible track compressor. It plays after the voice "
            + "match, the EQ, and the de-ess, as one gain with the noise gate, and it changes no audio file. "
            + "An argument that is not given keeps its value; amount off removes the compressor, and a bypass "
            + "on a track with no compressor keeps it off. Give one line for each track: \"<track>: "
            + "compressor <amount>\", with \", bypassed\" after it for a bypassed compressor, or \"<track>: "
            + "compressor off\".",
        [tracks, amount, bypass], batch: .step
    ) { a throws(ToolError) in
        switch CompressorWork.parse(tracks: try a[tracks], amount: try a[amount], bypass: try a[bypass]) {
        case .failure(let error): throw error
        case .success(let work):
            return .edit(ripple: false) { session throws(SessionError) in try work.edit(&session) }
        }
    }
]
