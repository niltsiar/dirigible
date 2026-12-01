import Atomics

/// One entry of a mix slot (decision 0044): the device channels, 0 to 63, that a track plays left
/// and right, its target gain, the generation of its track at this index, its target wet (1 plays
/// the match, 0 plays dry), and the section count of its coefficients. Generation 0 is a free
/// entry.
struct ListenMixEntry {
    var left: Int32
    var right: Int32
    var gain: Float
    var generation: UInt32
    var wet: Float
    var sections: Int32

    static let free = ListenMixEntry(left: 0, right: 0, gain: 0, generation: 0, wet: 0, sections: 0)
}

/// The push side of the mix of one listen ring (decision 0044): the front slot, its coefficients,
/// and the push state and cascade state of each entry index, `ListenEQ.stateCount` values for
/// each. The scratch holds one chunk of each side of a track. Only the push reads or writes it, and
/// the push reads no field of `ListenMix`.
struct ListenMixReader {
    let slots: UnsafePointer<ListenMixEntry>
    let coefficients: UnsafePointer<Double>
    let pushed: UnsafeMutablePointer<ListenPushEntry>
    let states: UnsafeMutablePointer<Double>
    let scratch: UnsafeMutablePointer<Double>
    let sources: UnsafeMutablePointer<ListenSource>
    var front = 0
}

// MARK: Real-time path: the read side of the mix. Pointer math and atomics only.

extension ListenMixReader {
    /// The slot that the push reads. When the writer stored a fresh middle slot, the push first
    /// exchanges its front slot with it. The exchange acquires the stores of the writer to the new
    /// front and its coefficients, and releases the reads of the push in the old front before the
    /// writer gets it back.
    static func front(of reader: UnsafeMutablePointer<ListenMixReader>, state: UnsafeAtomic<Int>)
        -> UnsafePointer<ListenMixEntry>
    {
        if state.load(ordering: .relaxed) & ListenMix.fresh != 0 {
            let middle = state.exchange(reader.pointee.front, ordering: .acquiringAndReleasing)
            reader.pointee.front = middle & ListenMix.slotMask
        }
        return reader.pointee.slots + reader.pointee.front * ListenMix.capacity
    }

    /// The coefficients of entry `index` of the front slot.
    static func coefficients(of reader: UnsafeMutablePointer<ListenMixReader>, index: Int) -> UnsafePointer<Double> {
        reader.pointee.coefficients + (reader.pointee.front * ListenMix.capacity + index) * ListenMix.cascadeValues
    }
}
