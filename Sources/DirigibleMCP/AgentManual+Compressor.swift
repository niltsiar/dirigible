extension AgentManual {
    /// What the track compressor takes (decision 0084 D7). In the skill only: the manual has no room
    /// under its 6000 characters, and `AgentManual.swift` is near its size limit.
    static let compressorLine =
        "`track_compressor` (CLI: `dirigible track compressor <package> <track>... --amount 50`) sets the "
        + "one-dial compressor of `tracks`, which plays after the voice match, the EQ, and the de-ess, as one "
        + "gain with the noise gate: `amount` (off, or a whole number from 1 to 100) and `bypass`. A value that "
        + "is not given stays, `amount` off removes the compressor, and no audio file changes."
}
