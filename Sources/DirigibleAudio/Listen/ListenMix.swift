import Atomics
import DirigibleCore

/// One listened track of one device (decision 0044): its ID, its device channels, the linear gain
/// of each side (decision 0085 D6), the band gains of its voice match (decision 0074), nil for no
/// match and a bypassed match, its EQ (decision 0083), nil for a flat and a bypassed EQ, the
/// amount of its compressor (decision 0084), nil for off and a bypassed compressor, its de-ess
/// (decision 0086), nil for off and a bypassed de-ess, and its noise gate (decision 0088), nil for
/// off and a bypassed noise gate.
struct ListenTrack: Equatable, Sendable {
    let id: TrackID
    let channels: Route.Channels
    let leftGain: Float
    let rightGain: Float
    let match: ThirdOctave.Gains?
    let eq: TrackEQ?
    let compressor: TrackCompressor.Amount?
    let deess: DeEss?
    let noiseGate: NoiseGate?

    /// Each side plays `gain` times its factor of `pan`; a nil `pan`, the center, plays `gain`.
    init(
        id: TrackID, channels: Route.Channels, gain: Float, pan: (left: Double, right: Double)? = nil,
        match: ThirdOctave.Gains? = nil, eq: TrackEQ? = nil, compressor: TrackCompressor.Amount? = nil,
        deess: DeEss? = nil, noiseGate: NoiseGate? = nil
    ) {
        (self.id, self.channels, self.match, self.eq, self.compressor) = (id, channels, match, eq, compressor)
        (self.deess, self.noiseGate) = (deess, noiseGate)
        leftGain = pan.map { Float(Double(gain) * $0.left) } ?? gain
        rightGain = pan.map { Float(Double(gain) * $0.right) } ?? gain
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
    /// The highest rate of a detector design: the detector scratch of each entry holds its box and
    /// hold, because a rate change keeps the ring and its mix (decision 0084 D5).
    static let detectorRateLimit = 192_000
    /// The grid frames of one push chunk, plus the two grid frames of the detector state.
    static let detectorGridLimit = ListenEQ.chunkLimit / CompressorDetector.grid + 2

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
        let meters = UnsafeMutablePointer<UnsafeAtomic<UInt64>.Storage>.allocate(capacity: 4 * capacity)
        meters.initialize(repeating: .init(0), count: 4 * capacity)
        let mix = UnsafeMutablePointer<ListenMix>.allocate(capacity: 1)
        mix.initialize(to: ListenMix(slots: slots, coefficients: coefficients))
        let reader = UnsafeMutablePointer<ListenMixReader>.allocate(capacity: 1)
        reader.initialize(
            to: ListenMixReader(
                slots: UnsafePointer(slots), coefficients: UnsafePointer(coefficients), pushed: pushed, played: played,
                states: states, scratch: scratch, sources: sources, detectors: allocateDetectors(), meters: meters,
                deessScratch: allocateDeEssers(), deessMeters: meters + capacity, gateMeters: meters + 2 * capacity,
                levelMeters: meters + 3 * capacity,
                deessSamples: CompressorDetector.Scratch.zeros(2 * ListenEQ.chunkLimit, Float.self),
                deessGains: CompressorDetector.Scratch.zeros(ListenEQ.chunkLimit, Float.self)))
        return (mix, reader)
    }

    /// The index of `track` in the mix, or nil when the track does not play.
    func index(of track: TrackID) -> Int? { placed[track]?.index }

    /// The value of each placed track from the meter words of the push side (`meters`, `deessMeters`,
    /// `gateMeters`, or `levelMeters`): a word counts only with the generation of the track (decision
    /// 0084 D8).
    func reductions(in meters: UnsafeMutablePointer<UnsafeAtomic<UInt64>.Storage>) -> [TrackID: Float] {
        var reductions: [TrackID: Float] = [:]
        for (id, place) in placed {
            let word = UnsafeAtomic<UInt64>(at: meters + place.index).load(ordering: .relaxed)
            guard word >> 32 == UInt64(place.generation) else { continue }
            reductions[id] = Float(bitPattern: UInt32(truncatingIfNeeded: word))
        }
        return reductions
    }

    /// The detector scratch of each entry index: its own box ring and reduction and opening
    /// histories, for the box and the holds of `detectorRateLimit`, and the grid work of one chunk,
    /// which all entries share because the push runs one entry at a time. Each ring is its own
    /// allocation, so the address sanitizer sees a write past it.
    private static func allocateDetectors() -> UnsafeMutablePointer<CompressorDetector.Scratch> {
        typealias Scratch = CompressorDetector.Scratch
        let box = detectorRateLimit / 100
        let hold = (box - 1) / CompressorDetector.grid + 1
        let gateHold = CompressorDetector.gateHoldCount(sampleRate: detectorRateLimit)
        let grid = detectorGridLimit
        let (sums, picked) = (Scratch.zeros(grid, Int64.self), Scratch.zeros(grid, Int32.self))
        let heldCount = Scratch.heldCount(hold: hold, gateHold: gateHold, grid: grid)
        let held = UnsafeMutableBufferPointer(start: Scratch.zeros(heldCount, Float.self), count: heldCount)
        let (levels, gains) = (Scratch.zeros(grid, Float.self), Scratch.zeros(grid, Float.self))
        let (work, result) = (Scratch.zeros(grid, Float.self), Scratch.zeros(grid, Float.self))
        let detectors = UnsafeMutablePointer<Scratch>.allocate(capacity: capacity)
        for index in 0..<capacity {
            (detectors + index).initialize(
                to: Scratch(
                    boxLimit: box, holdLimit: hold, gateHoldLimit: gateHold, powers: Scratch.zeros(box, Int64.self),
                    sums: sums, reductions: Scratch.zeros(hold - 1 + grid, Float.self),
                    openings: Scratch.zeros(gateHold - 1 + grid, Float.self), held: held, levels: levels, gains: gains,
                    picked: picked, work: work, result: result))
        }
        return detectors
    }

    /// The de-ess scratch of each entry index: its own split state and box rings, for the box of
    /// `detectorRateLimit` and one push chunk, and the block work, which all entries share. A push
    /// runs the de-ess on `ListenEQ.chunkLimit` frames or less, so the rings hold the box and one
    /// chunk, not the `blockLimit` of `Scratch.allocate`.
    private static func allocateDeEssers() -> UnsafeMutablePointer<DeEssDetector.Scratch> {
        typealias Scratch = DeEssDetector.Scratch
        typealias Memory = CompressorDetector.Scratch
        let (box, blocks, grid) = (detectorRateLimit / 100, DeEssDetector.blockLimit, Scratch.gridLimit)
        let (fullSums, highSums) = (Memory.zeros(blocks, Int64.self), Memory.zeros(blocks, Int64.self))
        let (lows, highs) = (Memory.zeros(2 * blocks, Float.self), Memory.zeros(2 * blocks, Float.self))
        let firsts = Memory.zeros(2 * blocks, Float.self)
        let (levels, gains) = (Memory.zeros(grid, Float.self), Memory.zeros(grid, Float.self))
        let (work, result) = (Memory.zeros(grid, Float.self), Memory.zeros(grid, Float.self))
        let picked = Memory.zeros(grid, Int32.self)
        let (frames, ring) = (ListenEQ.chunkLimit, box + ListenEQ.chunkLimit)
        let scratches = UnsafeMutablePointer<Scratch>.allocate(capacity: capacity)
        for index in 0..<capacity {
            (scratches + index).initialize(
                to: Scratch(
                    boxLimit: box, frameLimit: frames, split: Memory.zeros(16, Double.self),
                    fullPowers: Memory.zeros(ring, Int64.self),
                    highPowers: Memory.zeros(ring, Int64.self), fullSums: fullSums, highSums: highSums, lows: lows,
                    highs: highs, firsts: firsts, levels: levels, gains: gains, picked: picked, work: work,
                    result: result))
        }
        return scratches
    }

    static func deallocate(_ mix: UnsafeMutablePointer<ListenMix>, _ reader: UnsafeMutablePointer<ListenMixReader>) {
        mix.pointee.slots.deallocate()
        mix.pointee.coefficients.deallocate()
        reader.pointee.pushed.deallocate()
        reader.pointee.played.deallocate()
        reader.pointee.states.deallocate()
        reader.pointee.scratch.deallocate()
        reader.pointee.sources.deallocate()
        reader.pointee.meters.deinitialize(count: 4 * capacity)
        reader.pointee.meters.deallocate()
        reader.pointee.deessSamples.deallocate()
        reader.pointee.deessGains.deallocate()
        let deessers = reader.pointee.deessScratch
        for index in 0..<capacity {
            for pointer in [deessers[index].fullPowers, deessers[index].highPowers] { pointer.deallocate() }
            deessers[index].split.deallocate()
        }
        let block = deessers[0]
        for pointer in [block.fullSums, block.highSums] { pointer.deallocate() }
        for pointer in [block.lows, block.highs, block.firsts, block.levels, block.gains, block.work, block.result] {
            pointer.deallocate()
        }
        block.picked.deallocate()
        deessers.deinitialize(count: capacity)
        deessers.deallocate()
        let detectors = reader.pointee.detectors
        for index in 0..<capacity {
            detectors[index].powers.deallocate()
            detectors[index].reductions.deallocate()
            detectors[index].openings.deallocate()
        }
        let shared = detectors[0]
        for pointer in [shared.levels, shared.gains, shared.work, shared.result] { pointer.deallocate() }
        shared.held.deallocate()
        shared.sums.deallocate()
        shared.picked.deallocate()
        detectors.deinitialize(count: capacity)
        detectors.deallocate()
        mix.deinitialize(count: 1)
        mix.deallocate()
        reader.deinitialize(count: 1)
        reader.deallocate()
    }

    /// The next push uses `tracks`, each with its match cascade in `cascades`, its EQ sections in
    /// `eqs`, its detector parameters in `compressors`, and its de-ess parameters in `deesses`. A
    /// track with none of them plays dry. With two tracks of one ID, the first one plays.
    mutating func write(
        _ tracks: [ListenTrack], cascades: [TrackID: MatchCascade], eqs: [TrackID: EQSections],
        compressors: [TrackID: CompressorDetector.Parameters], deesses: [TrackID: DeEssDetector.Parameters],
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
                left: Int32(left - 1), right: Int32(right - 1), leftGain: track.leftGain, rightGain: track.rightGain,
                generation: place.generation,
                mask: Self.place(match: cascades[track.id], eq: eqs[track.id], into: target),
                dynamics: compressors[track.id], deess: deesses[track.id])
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
