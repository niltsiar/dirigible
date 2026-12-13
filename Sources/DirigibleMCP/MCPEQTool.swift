import DirigibleCore
import Foundation

private let tracks = Param.required("tracks", "The track IDs: one or more.", .strings(minItems: 1))
private let preset = Param<TrackEQ.Preset?>.optional(
    "preset", "It applies before the other arguments; flat removes the EQ.",
    .choice(TrackEQ.Preset.allCases.map(\.rawValue), TrackEQ.Preset.init(rawValue:)))
private let highPass = Param<String?>.optional("high_pass", "off, or the corner in whole Hz, 40 to 400.", .string)
private let low = Param<String?>.optional(
    "low", "shelf:<Hz>:<dB> or peak:<Hz>:<dB>:<Q>, with Hz from 60 to 500 and a peak Q from 0.50 to 0.80.", .string)
private let mid = Param<String?>.optional(
    "mid", "<Hz>:<dB>:<Q>, with Hz from 250 to 8000 and Q from 0.50 to 3.00.", .string)
private let high = Param<String?>.optional(
    "high", "shelf:<Hz>:<dB> or peak:<Hz>:<dB>:<Q>, with Hz from 2000 to 16000 and a peak Q from 0.50 to 3.00.",
    .string)
private let bypass = Param<Bool?>.optional(
    "bypass", "true plays the tracks with no EQ and keeps the values, false plays the EQ.", .boolean)

/// `track_eq` (decision 0083 D7). Its own file because `MCPToolTable.swift` is near its size limit.
let eqTools = [
    Tool(
        "track_eq",
        "Set the EQ of tracks, as dirigible track eq: a high-pass and a low, a mid, and a high band, after the "
            + "voice match. It changes no audio file. An argument that is not given keeps its value; preset applies "
            + "first, then the other arguments, and preset flat removes the EQ. A gain is from -12.0 to +12.0 dB "
            + "with at most 1 decimal, and a Q has at most 2 decimals. Give one line for each track: \"<track>: eq "
            + "high-pass <Hz> Hz, low ..., mid ..., high ...\" (or \"high-pass off\"), with \", bypassed\" after it "
            + "for a bypassed EQ, or \"<track>: eq flat\".",
        [tracks, preset, highPass, low, mid, high, bypass], batch: .step
    ) { a throws(ToolError) in
        let parsed = EQWork.parse(
            tracks: try a[tracks], preset: try a[preset], highPass: try a[highPass], low: try a[low],
            mid: try a[mid], high: try a[high], bypass: try a[bypass])
        switch parsed {
        case .failure(let error): throw error
        case .success(let work):
            return .edit(ripple: false) { session throws(SessionError) in try work.edit(&session) }
        }
    }
]
