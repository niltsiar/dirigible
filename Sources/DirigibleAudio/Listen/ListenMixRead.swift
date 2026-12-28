import Atomics

/// One entry of a mix slot (decision 0044): the device channels, 0 to 63, that a track plays left
/// and right, the target gain of each side (decision 0085 D6), the generation of its track at this
/// index, and the slots of its coefficients that hold a section (`ListenEQ`), its detector
/// parameters (decision 0084 D5): a compressor part, a noise gate part (decision 0088), or both,
/// with the lengths of their design, and its de-ess parameters (decision 0086). Mask 0 with no
/// detector and no de-ess plays dry. Generation 0 is a free entry.
struct ListenMixEntry {
    var left: Int32
    var right: Int32
    var leftGain: Float
    var rightGain: Float
    var generation: UInt32
    var mask: UInt32
    var dynamics: CompressorDetector.Parameters?
    var deess: DeEssDetector.Parameters?

    static let free = ListenMixEntry(
        left: 0, right: 0, leftGain: 0, rightGain: 0, generation: 0, mask: 0, dynamics: nil, deess: nil)
}

/// The push side of the mix of one listen ring (decision 0044): the front slot, its coefficients,
/// and the push state, the played coefficients, and the section state of each entry index. The
/// played coefficients are `ListenMix.cascadeValues` values for each index, the section state
/// `ListenEQ.stateCount` values. The scratch holds one chunk of each side of a track. Only the push
/// reads or writes it, and the push reads no field of `ListenMix`.
struct ListenMixReader {
    let slots: UnsafePointer<ListenMixEntry>
    let coefficients: UnsafePointer<Double>
    let pushed: UnsafeMutablePointer<ListenPushEntry>
    /// The coefficients that the push plays for each index: a copy of the front slot, kept while a
    /// dip through dry plays the old mask.
    let played: UnsafeMutablePointer<Double>
    let states: UnsafeMutablePointer<Double>
    let scratch: UnsafeMutablePointer<Double>
    let sources: UnsafeMutablePointer<ListenSource>
    /// The detector scratch of each index: the box ring of `powers` and the reduction history are
    /// its own, the grid work is shared.
    let detectors: UnsafeMutablePointer<CompressorDetector.Scratch>
    /// The meter word of each index (decision 0084 D8): the generation of its entry over the bits of
    /// the largest e in dB of the last push, or 0 when the last push played no compressor part.
    let meters: UnsafeMutablePointer<UnsafeAtomic<UInt64>.Storage>
    /// The de-ess scratch of each index: the split state and the two box rings are its own, the
    /// block work is shared.
    let deessScratch: UnsafeMutablePointer<DeEssDetector.Scratch>
    /// The second meter word of each index: the same form for the largest de-ess cut in dB.
    let deessMeters: UnsafeMutablePointer<UnsafeAtomic<UInt64>.Storage>
    /// The third meter word of each index: the same form for the largest noise gate cut in dB
    /// (decision 0088).
    let gateMeters: UnsafeMutablePointer<UnsafeAtomic<UInt64>.Storage>
    /// The fourth meter word of each index: the same form for the held level of the noise gate, as a
    /// power (`ListenHeldLevel`).
    let levelMeters: UnsafeMutablePointer<UnsafeAtomic<UInt64>.Storage>
    /// One chunk of each side of the section output in Float, the de-ess input and output, and
    /// the de-ess gain of each frame.
    let deessSamples: UnsafeMutablePointer<Float>
    let deessGains: UnsafeMutablePointer<Float>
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
