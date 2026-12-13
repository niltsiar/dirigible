extension AgentManual {
    /// What the track EQ takes (decision 0083 D7). In the skill only: the manual has no room under its
    /// 6000 characters, and `AgentManual.swift` is near its size limit.
    static let eqLine =
        "`track_eq` (CLI: `dirigible track eq <package> <track>... --preset voice`) sets the EQ of `tracks`, "
        + "which plays after the voice match: `preset` (flat, voice, phone, or warm) applies first, then "
        + "`high_pass` (off, or 40 to 400 Hz), `low` and `high` (shelf:<Hz>:<dB> or peak:<Hz>:<dB>:<Q>), "
        + "`mid` (<Hz>:<dB>:<Q>), and `bypass`. A value that is not given stays. A gain is from -12.0 to "
        + "+12.0 dB, `preset` flat removes the EQ, and no audio file changes."
}
