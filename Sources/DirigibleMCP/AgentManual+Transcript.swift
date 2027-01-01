extension AgentManual {
    /// What a transcript correction takes (decision 0055, Correction). In the skill only: the manual has no room under
    /// its 6000 characters.
    static let correctionLine =
        "`transcript_correct` (CLI: `dirigible transcript correct <package> 1.1.48000@c1 --text podcast`) fixes "
        + "wrong words: name words that are next to each other on one track, by the occurrences of "
        + "`transcript_words`, and give their new `text`. The times stay, and words share their time when their "
        + "count changes. The reply has the rows of all words in their place, also the unchanged ones. An empty text "
        + "removes the words, and the audio stays. After a joined, a split, or an added word, `transcript_cut` can "
        + "leave the pause beside it. To correct a wrong name in all its places in one Undo step, read them with "
        + "`transcript_words` and `match`, then give `match` in place of the occurrences (CLI: `dirigible transcript "
        + "correct <package> --match cloud --text Claude`). Each place keeps its marks. "
        + "Capitals are as typed, but a place with a capital keeps it when both texts are in lower case. When some "
        + "places are right as they are, name the occurrences of the others."
}
