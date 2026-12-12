import Atomics
import DirigibleCore

/// One listened track of one device (decision 0044): its ID, its device channels, its linear gain,
/// the band gains of its voice match (decision 0074), nil for no match and a bypassed match, and
/// its EQ (decision 0083), nil for a flat and a bypassed EQ.
struct ListenTrack: Equatable, Sendable {
    let id: TrackID
    let channels: Route.Channels
    let gain: Float
    let match: ThirdOctave.Gains?
    let eq: TrackEQ?

    init(id: TrackID, channels: Route.Channels, gain: Float, match: ThirdOctave.Gains? = nil, eq: TrackEQ? = nil) {
        (self.id, self.channels, self.gain, self.match, self.eq) = (id, channels, gain, match, eq)
    }
}

/// The writer side of the mix of one listen ring (decision 0044): three slots of `capacity`
/// entries that hand a mix to the push with no lock, the coefficients of each entry of each slot,
/// the back slot, and the index of each track. A track keeps its index, and so its applied gain,
/// its applied wet, and its section state in the push, while it stays in the mix. A new track
/// takes the first free index with a new generation, and the push ramps it in from 0. A track with
/// a channel over 64, and each track after the 64th, adds nothing.
///
/// The slots are a triple buffer. `write` fills the back slot, then exchanges it with the middle
/// slot and sets the fresh bit. The push exchanges its front slot with a fresh middle slot
/// (`ListenMixReader`). Both exchanges acquire and release: the push reads a slot only after
/// the stores of the writer, and the writer writes a slot only after the reads of the push. So no
/// slot that the push reads is ever written. One caller at a time writes. The writer and the push
/// share only the slots, the coefficients, and the state word: each side has its own struct in its
/// own allocation, because `write` is a mutating access of the whole `ListenMix`.
struct ListenMix {
    /// The entries of a slot: the tracks of one device that play.
    static let capacity = 64
    /// The highest device channel that a track can play.
    static let channelLimit = 64
    /// The coefficient values of one entry: the slots of `ListenEQ`.
    static let cascadeValues = ListenEQ.slotLimit * MatchCascade.coefficientCount
    /// The bit over the index of the middle slot (0, 1, or 2) in the state word.
    static let fresh = 4
    static let slotMask = 3

    /// The index of a track and the generation of its track at that index.
    private struct Place {
        let index: Int
        let generation: UInt32
    }

    let slots: UnsafeMutablePointer<ListenMixEntry>
    /// `cascadeValues` values for each entry of each slot, in the order of `slots`.
    let coefficients: UnsafeMutablePointer<Double>
    private var back = 2
    private var placed: [TrackID: Place] = [:]
    private var generation: UInt32 = 0

    /// The two sides of a mix with no track, with every byte written, so the push never touches a
    /// new page first. Slot 1 is the middle slot of a new state word.
    static func allocate() -> (mix: UnsafeMutablePointer<ListenMix>, reader: UnsafeMutablePointer<ListenMixReader>) {
        let slots = UnsafeMutablePointer<ListenMixEntry>.allocate(capacity: 3 * capacity)
        slots.initialize(repeating: .free, count: 3 * capacity)
        let coefficients = UnsafeMutablePointer<Double>.allocate(capacity: 3 * capacity * cascadeValues)
        coefficients.initialize(repeating: 0, count: 3 * capacity * cascadeValues)
        let pushed = UnsafeMutablePointer<ListenPushEntry>.allocate(capacity: capacity)
        pushed.initialize(repeating: ListenPushEntry(), count: capacity)
        let played = UnsafeMutablePointer<Double>.allocate(capacity: capacity * cascadeValues)
        played.initialize(repeating: 0, count: capacity * cascadeValues)
        let states = UnsafeMutablePointer<Double>.allocate(capacity: capacity * ListenEQ.stateCount)
        states.initialize(repeating: 0, count: capacity * ListenEQ.stateCount)
        let scratch = UnsafeMutablePointer<Double>.allocate(capacity: 2 * ListenEQ.chunkLimit)
        scratch.initialize(repeating: 0, count: 2 * ListenEQ.chunkLimit)
        let sources = UnsafeMutablePointer<ListenSource>.allocate(capacity: channelLimit)
        sources.initialize(repeating: ListenSource(samples: nil, stride: 0), count: channelLimit)
        let mix = UnsafeMutablePointer<ListenMix>.allocate(capacity: 1)
        mix.initialize(to: ListenMix(slots: slots, coefficients: coefficients))
        let reader = UnsafeMutablePointer<ListenMixReader>.allocate(capacity: 1)
        reader.initialize(
            to: ListenMixReader(
                slots: UnsafePointer(slots), coefficients: UnsafePointer(coefficients), pushed: pushed, played: played,
                states: states, scratch: scratch, sources: sources))
        return (mix, reader)
    }

    static func deallocate(_ mix: UnsafeMutablePointer<ListenMix>, _ reader: UnsafeMutablePointer<ListenMixReader>) {
        mix.pointee.slots.deallocate()
        mix.pointee.coefficients.deallocate()
        reader.pointee.pushed.deallocate()
        reader.pointee.played.deallocate()
        reader.pointee.states.deallocate()
        reader.pointee.scratch.deallocate()
        reader.pointee.sources.deallocate()
        mix.deinitialize(count: 1)
        mix.deallocate()
        reader.deinitialize(count: 1)
        reader.deallocate()
    }

    /// The next push uses `tracks`, each with its match cascade in `cascades` and its EQ sections
    /// in `eqs`. A track with neither plays dry. With two tracks of one ID, the first one plays.
    mutating func write(
        _ tracks: [ListenTrack], cascades: [TrackID: MatchCascade], eqs: [TrackID: EQSections],
        state: UnsafeAtomic<Int>
    ) {
        let playable = tracks.filter { $0.channels.numbers.allSatisfy { (1...Self.channelLimit).contains($0) } }
        var next: [TrackID: Place] = [:]
        var taken = Set<Int>()
        for track in playable where next[track.id] == nil {
            guard let old = placed[track.id] else { continue }
            next[track.id] = old
            taken.insert(old.index)
        }
        var free = (0..<Self.capacity).filter { !taken.contains($0) }.makeIterator()
        for track in playable where next[track.id] == nil {
            guard let index = free.next() else { break }
            generation = generation == .max ? 1 : generation + 1
            next[track.id] = Place(index: index, generation: generation)
        }
        let slot = slots + back * Self.capacity
        slot.update(repeating: .free, count: Self.capacity)
        for track in playable {
            guard let place = next[track.id], slot[place.index].generation == 0 else { continue }
            let (left, right) =
                switch track.channels {
                case .mono(let channel): (channel, channel)
                case .stereo(let first, let second): (first, second)
                }
            let target = coefficients + (back * Self.capacity + place.index) * Self.cascadeValues
            slot[place.index] = ListenMixEntry(
                left: Int32(left - 1), right: Int32(right - 1), gain: track.gain, generation: place.generation,
                mask: Self.place(match: cascades[track.id], eq: eqs[track.id], into: target))
        }
        placed = next
        back = state.exchange(back | Self.fresh, ordering: .acquiringAndReleasing) & Self.slotMask
    }

    /// Writes the sections of `match` from slot 0 and the sections of `eq` from `ListenEQ.eqSlot`
    /// to `target`, and returns the mask of the slots that hold a section.
    private static func place(
        match: MatchCascade?, eq: EQSections?, into target: UnsafeMutablePointer<Double>
    ) -> UInt32 {
        var mask: UInt32 = 0
        if let match {
            match.coefficients.withUnsafeBufferPointer { target.update(from: $0.baseAddress!, count: $0.count) }
            mask = (1 << UInt32(match.sectionCount)) - 1
        }
        for (offset, section) in (eq?.slots ?? []).enumerated() {
            guard let section else { continue }
            let slot = ListenEQ.eqSlot + offset
            let values = target + slot * MatchCascade.coefficientCount
            (values[0], values[1], values[2]) = (section.b0, section.b1, section.b2)
            (values[3], values[4]) = (section.a1, section.a2)
            mask |= 1 << UInt32(slot)
        }
        return mask
    }
}
