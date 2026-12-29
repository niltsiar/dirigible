/// The session revisions from the start of a take to its end, and through each later take that starts
/// at the end of the one before (decision 0065 D5). In this range, only takes changed the session.
struct TakeChain {
    private var revisions = 0...0
    /// The revision at the start of the take that did not end.
    private var start: Int?

    /// A take that has a start keeps it.
    mutating func begin(at revision: Int) { start = start ?? revision }

    mutating func end(at revision: Int) {
        guard let start else { return }
        revisions = (start == revisions.upperBound ? revisions.lowerBound : start)...revision
        self.start = nil
    }

    /// True when only takes changed the session from revision `old` to `now`.
    func links(_ old: Int, to now: Int) -> Bool { now == revisions.upperBound && revisions.contains(old) }
}

extension Studio {
    /// True when the session is at `revision`, or when only takes changed it since. Undo and Place are
    /// edits. After a change during a take, for example a marker, it is false until the take ends.
    public func onlyTakes(since revision: Int) -> Bool {
        revision == sessionRevision || takeChain.links(revision, to: sessionRevision)
    }
}
