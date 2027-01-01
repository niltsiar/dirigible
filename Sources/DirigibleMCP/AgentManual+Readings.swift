extension AgentManual {
    /// What the reading tools do (decision 0090). In the skill only: the manual has no room under its 6000
    /// characters.
    static let readingLine =
        "\(ReadingWork.words) `reading_list` gives each passage ID and its reading numbers, and `reading_use` (CLI: "
        + "`dirigible reading use <package> <passage> <number>`) plays another one. It moves the later audio when "
        + "the lengths differ. With `keep_time`, it moves no other audio: use it when another track has a clip "
        + "at the time of the passage, and go back with it too. Cut and Paste of a whole passage drops its other "
        + "readings. `reading_remove` removes a reading that does not play, and its audio file stays until "
        + "`file_prune` finds no clip, reading, or backup that uses it."
}
