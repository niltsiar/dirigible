extension AgentManual {
    /// The pre-roll of a take (decision 0070). Outside the core, which has no room.
    static let preRollLine =
        "`record` takes `pre_roll` (0 to 10). CLI: `--pre-roll <seconds>`; `--until <frame>`: over a range."

    /// The take over a range (decision 0090). In the skill only: the manual has no room under its 6000
    /// characters.
    static let rangeLine =
        "To record a sentence again, run the `record` command with `--playhead <frame>` at its start and "
        + "`--until <frame>` at its end, and no `--seconds`. The session plays 3 s before the start and goes on after "
        + "the end, so first ask the speaker to put on headphones. The new audio replaces the range on the armed "
        + "tracks, and no other audio moves. The session keeps the old reading."
}
