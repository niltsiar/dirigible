import DirigibleCore

extension Session {
    /// Adds `words` as the one track of a job that replaces the old words.
    @discardableResult
    public mutating func addTranscript(
        _ words: FileWords, name: String, derived: [(source: FileID, derived: FileID, span: Range<Frames>)]
    ) throws(SessionError) -> (id: TranscriptID?, kept: Int, skipped: Int, dropped: [String]) {
        var job = JobTranscripts()
        return try addTranscript(words, name: name, derived: derived, replace: true, job: &job)
    }
}
