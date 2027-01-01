extension AgentManual {
    /// The pre-roll of a take (decision 0070), and the rule before a take over a range (0090). Outside the core, which
    /// has no room.
    static let preRollLine =
        "`record` takes `pre_roll`; `until` (a range) needs headphones. CLI: `--pre-roll`, `--until`."

    /// The take over a range (decision 0090). In the skill only: the manual has no room under its 6000
    /// characters.
    static let rangeLine =
        "To record a sentence again, call `record` with `playhead` at its start, `until` at its end, and no `seconds`, "
        + "or run the `record` command with `--playhead <frame>` and `--until <frame>`. The session plays 3 s before the "
        + "start and goes on after the end, so first ask the speaker to put on headphones. The new audio replaces the "
        + "range on the armed tracks, and no other audio moves. The session keeps the old reading. The tool answers at "
        + "the start of the take, so read `takeWarnings` in `session_info` after it. The command writes its warnings at "
        + "the end. In the app, the user does the same with Record > Record over Selection (Shift-P)."
}
