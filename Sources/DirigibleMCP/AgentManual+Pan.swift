extension AgentManual {
    /// What the track pan takes (decision 0085 D8). In the skill only: the manual has no room under
    /// its 6000 characters.
    static let panLine =
        "`track_pan` (CLI: `dirigible track pan <package> <track> --position -30`) sets the pan of `track`: "
        + "`position` is a whole number from -100 (left) to 100 (right), and 0 is the center. A mono track pans "
        + "with constant power, a stereo track gets a balance, and no audio file changes."
}
