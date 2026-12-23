extension AgentManual {
    /// What Reduce Bleed takes (decision 0087 D8). In the skill only: the manual has no room under its
    /// 6000 characters.
    static let debleedLine =
        "`clip_debleed` (CLI: `dirigible clip debleed <package> <clip>...`) lowers the voice of a call in a "
        + "mic track and does not remove it, for a mic that hears the speakers: `clips` (on one track), "
        + "`reference` (the track that holds the call; with no `reference`, the one app track of the session that "
        + "holds none of the clips), and `strength` (the largest extra cut in dB after the subtraction, 0 to 20, the "
        + "default is 10). Each clip "
        + "needs a take with the app track recorded at the same time. A device track as "
        + "`reference` may hold your voice too: the result then adds a caption, and a reference that leads the mic "
        + "is refused, as is one that holds only the recording of the microphone of a clip. "
        + "The reply gives one line for each clip and the counts of the clips that it reduced and "
        + "skipped. The clips move onto new files, and Restore Original Audio undoes it."
}
