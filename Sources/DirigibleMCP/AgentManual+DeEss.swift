extension AgentManual {
    /// What the track de-ess takes (decision 0086). In the skill only: the manual has no room under
    /// its 6000 characters.
    static let deessLine =
        "`track_deess` (CLI: `dirigible track deess <package> <track>... --cut 10`) softens harsh \"s\" sounds "
        + "of `tracks`, live after the voice match and the EQ: `cut` (off, or the largest cut, a whole number of "
        + "dB from 1 to 40), `hz` (2000 to 16000, under 0.45 times the session rate), and `bypass`. A value that "
        + "is not given stays, `cut` off removes the de-ess and takes no `hz`, and no audio file changes. `clip_repair` has no "
        + "de-ess."
}
