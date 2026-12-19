import DirigibleAudio
import DirigibleCore

private let clips = Param.required("clips", "The clip IDs, on one track: one or more.", .strings(minItems: 1))
private let reference = Param<String?>.optional(
    "reference",
    "The ID of the track that holds the call. The default is the one app track of the session that holds none of "
        + "the clips.", .string)
private let strength = Param.defaulted(
    "strength",
    "\(ClipRenderWork.strengthMeaning) From \(Debleed.strengths.lowerBound) to \(Debleed.strengths.upperBound). A "
        + "high value can cut your voice when both people talk.", .integer(in: Debleed.strengths),
    ClipRenderWork.standardStrength)

/// `clip_debleed` (decision 0087 D8): the same render as Tools > Reduce Bleed in the app.
let debleedTools = [
    Tool(
        "clip_debleed",
        "Reduce the call that a mic track hears from the speakers, as dirigible clip debleed: the render takes "
            + "the call from the reference track, finds its lag, and subtracts it from the mic. "
            + "\(ClipRenderWork.callStays) For each run of clips "
            + "of one file, one new 24-bit WAV in Clips/ with a handle of 10 s on each side, and the clips move onto "
            + "it. The source file stays. Give clips on one track; clips on two or more tracks are refused. The "
            + "clips must come from a take that recorded the reference at the same time. A mic that holds no bleed "
            + "of the reference, and a reference that leads the mic, are refused and change nothing. A clip with no "
            + "guest speech keeps its file. With a device track as the reference, the result ends with this line: "
            + "\"\(ClipRenderWork.deviceCaption)\" Give one line for each clip: the clip and its new file, with a tab "
            + "between them. The last line gives the counts of the clips, also with 0 reduced clips."
            + editCancelNote("no clip changes"),
        [clips, reference, strength], batch: .alone
    ) { a throws(ToolError) in
        guard
            let request = ClipRenderWork.debleedRequest(
                reference: try a[reference].map { TrackID($0) }, strength: try a[strength])
        else { throw ToolError("The argument \"strength\" must be \(ClipRenderWork.strengthExpected).") }
        return .clipRender(ClipRenderWork(clips: try a[clips].map { ClipID($0) }, request: request))
    }
]
