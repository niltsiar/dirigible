import Atomics
import DirigibleCore

/// One listened track of one device (decision 0044): its ID, its device channels, its linear gain,
/// and the band gains of its voice match (decision 0074), nil for no match and a bypassed match.
struct ListenTrack: Equatable, Sendable {
    let id: TrackID
    let channels: Route.Channels
    let gain: Float
    let match: ThirdOctave.Gains?

    init(id: TrackID, channels: Route.Channels, gain: Float, match: ThirdOctave.Gains? = nil) {
        (self.id, self.channels, self.gain, self.match) = (id, channels, gain, match)
    }
}

/// The writer side of the mix of one listen ring (decision 0044): three slots of `capacity`
/// entries that hand a mix to the push with no lock, the coefficients of each entry of each slot,
/// the back slot, and the index of each track. A track keeps its index, and so its applied gain,
/// its applied wet, and its cascade state in the push, while it stays in the mix. A new track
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
    /// The coefficient values of one entry: the most sections of a `MatchCascade`.
    static let cascadeValues = MatchCascade.sectionLimit * MatchCascade.coefficientCount
    /// The bit over the index of the middle slot (0, 1, or 2) in the state word.
    static let fresh = 4
    static let slotMask = 3

    /// The index of a track, the generation of its track at that index, and the last cascade that
    /// it played.
    private struct Place {
        let index: Int
        let generation: UInt32
        var cascade: MatchCascade?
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
                slots: UnsafePointer(slots), coefficients: UnsafePointer(coefficients), pushed: pushed, states: states,
                scratch: scratch, sources: sources))
        return (mix, reader)
    }

    static func deallocate(_ mix: UnsafeMutablePointer<ListenMix>, _ reader: UnsafeMutablePointer<ListenMixReader>) {
        mix.pointee.slots.deallocate()
        mix.pointee.coefficients.deallocate()
        reader.pointee.pushed.deallocate()
        reader.pointee.states.deallocate()
        reader.pointee.scratch.deallocate()
        reader.pointee.sources.deallocate()
        mix.deinitialize(count: 1)
        mix.deallocate()
        reader.deinitialize(count: 1)
        reader.deallocate()
    }

    /// The next push uses `tracks`, and the cascade in `cascades` of each track that has one. A
    /// track with no cascade plays dry: its entry keeps the last cascade of its track, so the push
    /// can crossfade from it. With two tracks of one ID, the first one plays.
    mutating func write(_ tracks: [ListenTrack], cascades: [TrackID: MatchCascade], state: UnsafeAtomic<Int>) {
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
            let cascade = cascades[track.id] ?? place.cascade
            next[track.id]?.cascade = cascade
            let (left, right) =
                switch track.channels {
                case .mono(let channel): (channel, channel)
                case .stereo(let first, let second): (first, second)
                }
            slot[place.index] = ListenMixEntry(
                left: Int32(left - 1), right: Int32(right - 1), gain: track.gain, generation: place.generation,
                wet: cascades[track.id] == nil ? 0 : 1, sections: Int32(cascade?.sectionCount ?? 0))
            if let cascade {
                let target = coefficients + (back * Self.capacity + place.index) * Self.cascadeValues
                cascade.coefficients.withUnsafeBufferPointer { target.update(from: $0.baseAddress!, count: $0.count) }
            }
        }
        placed = next
        back = state.exchange(back | Self.fresh, ordering: .acquiringAndReleasing) & Self.slotMask
    }
}
