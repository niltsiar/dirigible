extension AgentManual {
    /// What the tag write takes (decision 0045). In the skill only: the manual has no room under its 6000
    /// characters.
    static let tagLine =
        "`episode_tag` (CLI: `dirigible episode tag <package> <mp3>`) writes the episode fields to the tags of an "
        + "MP3 file that exists, and its audio does not change: `path` is the file. A field with no value keeps the "
        + "tag of the file. `title` and `track_number` are for that file only and do not change the session: give "
        + "both on each call for a file of a split export."
}
