extension AgentManual {
    /// What the track noise gate takes (decision 0088 D9). In the skill only: the manual has no room
    /// under its 6000 characters, and `AgentManual.swift` is near its size limit.
    static let noiseGateLine =
        "`track_gate` (CLI: `dirigible track gate <package> <track>... --threshold -55`) sets the noise gate of "
        + "`tracks`, which lowers the room noise in the pauses, live after the de-ess and with the compressor: "
        + "`threshold` (off, or a whole number of dBFS from -80 to -20, just over the noise between words), "
        + "`range` (the largest cut, a whole number of dB from 1 to 20), and `bypass`. A value that is not given "
        + "stays, `threshold` off removes the noise gate and takes no `range`, and no audio file changes."
}
