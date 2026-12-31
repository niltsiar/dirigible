extension Clip {
    /// The clip with another ID and each other field the same. An edit that makes a clip from another
    /// one starts from this copy, or from `self` when the ID stays, and then sets what changes.
    func copy(id: ClipID) -> Clip {
        var copy = self
        copy.id = id
        return copy
    }
}
