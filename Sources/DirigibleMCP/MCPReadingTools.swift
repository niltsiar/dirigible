import DirigibleCore

/// The tools of `dirigible reading` (decision 0090). Each edit runs the edit of its command: under the lock on
/// the files, and as one undo step in the app.
private let passageID = Param.required("passage", "The passage ID. reading_list gives it.", .string)
private let readingNumber = Param.required("number", "The number of the reading.", .integer())
private let keepTime = Param.defaulted(
    "keep_time",
    "Move no other audio and no marker: the reading plays up to the next clip of its track, and a shorter reading "
        + "leaves silence. To go back after such a use, give it again.",
    .boolean, false)

let readingTools = [
    Tool(
        "reading_list",
        "List the passages and their readings, as dirigible reading list. \(ReadingWork.words) It gives a line "
            + "passage <id> track <id> from <frame> to <frame> for each passage, then a line reading <number> length "
            + "<frames> for each of its readings, with plays at the end for the one that plays. No readings. when the "
            + "session has none.",
        [], saves: false, batch: .alone
    ) { _ throws(ToolError) in .readings }.hinted(.readOnly),
    Tool(
        "reading_use",
        "Play another reading of a passage, as dirigible reading use. \(ReadingWork.words) The session keeps the "
            + "reading that played, with the edits on it, so the same call with its number goes back. When the two "
            + "have other lengths, the later audio of all tracks moves by the difference. A clip of another track "
            + "at the time of the passage, or a marker that would move, refuses that: then use keep_time. It gives which "
            + "reading plays, how far the later audio moved, and how much of the reading another clip covers.",
        [passageID, readingNumber, keepTime], batch: .step
    ) { a throws(ToolError) in
        let (passage, number, keepingTime) = (try a[passageID], try a[readingNumber], try a[keepTime])
        return .edit(
            ripple: ReadingWork.moves(number, of: passage, keepingTime: keepingTime),
            ReadingWork.use(number, of: passage, keepingTime: keepingTime))
    },
    Tool(
        "reading_remove",
        "Remove a reading that does not play, as dirigible reading remove. \(ReadingWork.words) Its audio file stays "
            + "in the package: file_prune moves it to the Trash when no clip, reading, or backup uses it. With only the reading "
            + "that plays left, the passage goes too, and its clips stay.",
        [passageID, readingNumber], batch: .step
    ) { a throws(ToolError) in
        let (passage, number) = (try a[passageID], try a[readingNumber])
        return .edit(ripple: false, ReadingWork.remove(number, of: passage))
    },
]
