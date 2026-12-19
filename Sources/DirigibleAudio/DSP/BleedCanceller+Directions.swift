import Accelerate

/// The pass 2 output and filter estimate of one direction (D12): written block by block in any
/// order. A read gives the output, in forward time.
protocol BleedScratch: BleedBlockSource {
    /// Writes the output and the estimate of `error.count` frames at `frame`, inside `0..<frames`.
    mutating func write(error: UnsafeBufferPointer<Float>, estimate: UnsafeBufferPointer<Float>, at frame: Int)
    /// Reads the estimate of `range` as `read` reads the output.
    func readEstimate(_ range: Range<Int>, into buffer: UnsafeMutableBufferPointer<Float>)
}

/// The array form of a direction scratch, for tests.
struct BleedArrayScratch: BleedScratch {
    var error: [Float]
    var estimate: [Float]
    var frames: Int { error.count }

    func read(_ range: Range<Int>, into buffer: UnsafeMutableBufferPointer<Float>) {
        _ = buffer.update(fromContentsOf: error[range])
    }

    func readEstimate(_ range: Range<Int>, into buffer: UnsafeMutableBufferPointer<Float>) {
        _ = buffer.update(fromContentsOf: estimate[range])
    }

    mutating func write(error: UnsafeBufferPointer<Float>, estimate: UnsafeBufferPointer<Float>, at frame: Int) {
        self.error.replaceSubrange(frame..<frame + error.count, with: error)
        self.estimate.replaceSubrange(frame..<frame + estimate.count, with: estimate)
    }
}

/// `base` in reverse time: frame j is frame `end - 1 - (j - lead)` of `base`, and 0 where that frame
/// is outside `base`.
struct BleedReversedSource<Base: BleedBlockSource>: BleedBlockSource {
    let base: Base
    let lead: Int
    let end: Int
    let frames: Int

    func read(_ range: Range<Int>, into buffer: UnsafeMutableBufferPointer<Float>) {
        UnsafeMutableBufferPointer(rebasing: buffer[0..<range.count]).update(repeating: 0)
        let low = max(0, end + lead - range.upperBound)
        let high = min(base.frames, end + lead - range.lowerBound)
        guard low < high else { return }
        let first = end + lead - high - range.lowerBound
        var target = UnsafeMutableBufferPointer(rebasing: buffer[first..<first + high - low])
        base.read(low..<high, into: target)
        target.reverse()
    }
}

extension BleedCanceller.Parameters {
    /// The blocks on each side of a block in the 1 s window of the block choice.
    var choiceHalfWindow: Int { Int((Double(sampleRate) / Double(blockSize) / 2).rounded()) }
}

extension BleedCanceller {
    /// The canceller of D5. A run with under 60 s of reference speech runs the forward direction
    /// only: in reversed time its double talk can come before pass 2 starts. Else both directions
    /// run with the block choice. `output` gets the output and the filter estimate of each block.
    static func cancel(
        mic: some BleedBlockSource, reference: some BleedBlockSource, parameters: Parameters,
        forward: inout some BleedScratch, backward: inout some BleedScratch,
        output: (_ error: UnsafeBufferPointer<Float>, _ estimate: UnsafeBufferPointer<Float>) -> Void
    ) {
        let speech = speechBlocks(reference, parameters)
        guard Double(speech.filter { $0 }.count * parameters.blockSize) >= 60 * Double(parameters.sampleRate) else {
            run(mic: mic, reference: reference, parameters: parameters, speech: speech, output: output)
            return
        }
        bothDirections(
            mic: mic, reference: reference, parameters: parameters, speech: speech, forward: &forward,
            backward: &backward, output: output)
    }

    /// Both directions and the block choice. Pass 1 and pass 2 also run on the reversed pair: the
    /// reversed mic is delayed by the filter span, so the backward filter models the same causal
    /// lags, and each reversed block takes the speech flag of the mic block that it reads (the
    /// reference read is one span earlier). Each direction writes its output and its estimate to
    /// its scratch. For each block, the output takes the direction with less error energy, summed
    /// over the blocks of a 1 s window that are outside the hold of a block that both directions
    /// mark; a window with no such block takes the forward output. A switch fades over one block,
    /// centered on the block edge. The estimate takes the same choice and fade.
    static func bothDirections(
        mic: some BleedBlockSource, reference: some BleedBlockSource, parameters: Parameters, speech: [Bool],
        forward: inout some BleedScratch, backward: inout some BleedScratch,
        output: (_ error: UnsafeBufferPointer<Float>, _ estimate: UnsafeBufferPointer<Float>) -> Void
    ) {
        let ahead = direction(
            backward: false, mic: mic, reference: reference, parameters: parameters, speech: speech, scratch: &forward)
        let behind = direction(
            backward: true, mic: mic, reference: reference, parameters: parameters, speech: speech, scratch: &backward)
        choose(
            takesBackward(forward: ahead, backward: behind, parameters: parameters), forward: forward,
            backward: backward, frames: mic.frames, parameters: parameters
        ) {
            output($0, $1)
            return true
        }
    }

    /// The marks and the output energy of each block of one direction, in forward block order. Its
    /// output and estimate go to `scratch` in forward time. `step` gets the frames that its passes
    /// did before each block, out of 2 x (blocks + M) x N backward and 2 x `mic.frames` forward, and
    /// a false stops the direction: then the result is not whole.
    static func direction(
        backward: Bool, mic: some BleedBlockSource, reference: some BleedBlockSource, parameters: Parameters,
        speech: [Bool], scratch: inout some BleedScratch, step: (_ frames: Int) -> Bool = { _ in true }
    ) -> (marks: [Bool], energy: [Float]) {
        let (size, partitions, blocks) = (parameters.blockSize, parameters.partitions, speech.count)
        var energy = [Float](repeating: 0, count: blocks)
        guard backward else {
            var block = 0
            let marks = run(mic: mic, reference: reference, parameters: parameters, speech: speech, step: step) {
                error, estimate in
                scratch.write(error: error, estimate: estimate, at: block * size)
                energy[block] = vDSP.sumOfSquares(error)
                block += 1
            }
            return (marks, energy)
        }
        let (lead, end) = (partitions * size, blocks * size)
        var reversed = (error: [Float](repeating: 0, count: size), estimate: [Float](repeating: 0, count: size))
        var block = blocks - 1 + partitions
        let marks = run(
            mic: BleedReversedSource(base: mic, lead: lead, end: end, frames: end + lead),
            reference: BleedReversedSource(base: reference, lead: 0, end: end, frames: end + lead),
            parameters: parameters, speech: repeatElement(false, count: partitions) + speech.reversed(), step: step
        ) { error, estimate in
            defer { block -= 1 }
            guard block < blocks else { return }
            let count = min(size, mic.frames - block * size)
            reversed.error.withUnsafeMutableBufferPointer { _ = $0.update(fromContentsOf: error) }
            reversed.estimate.withUnsafeMutableBufferPointer { _ = $0.update(fromContentsOf: estimate) }
            vDSP.reverse(&reversed.error)
            vDSP.reverse(&reversed.estimate)
            reversed.error.withUnsafeBufferPointer { error in
                reversed.estimate.withUnsafeBufferPointer { estimate in
                    let samples = UnsafeBufferPointer(rebasing: error[0..<count])
                    scratch.write(
                        error: samples, estimate: UnsafeBufferPointer(rebasing: estimate[0..<count]), at: block * size)
                    energy[block] = vDSP.sumOfSquares(samples)
                }
            }
        }
        let last = blocks - 1 + partitions
        return ((0..<blocks).map { last - $0 < marks.count && marks[last - $0] }, energy)
    }

    /// The block choice of each block from the results of `direction`.
    static func takesBackward(
        forward: (marks: [Bool], energy: [Float]), backward: (marks: [Bool], energy: [Float]), parameters: Parameters
    ) -> [Bool] {
        let blocks = forward.energy.count
        var free = [Bool](repeating: true, count: blocks)
        let hold = parameters.holdBlocks
        for marked in 0..<blocks where forward.marks[marked] && backward.marks[marked] {
            for held in max(0, marked - hold)...min(blocks - 1, marked + hold) { free[held] = false }
        }
        let half = parameters.choiceHalfWindow
        return (0..<blocks).map { block in
            var (counted, forwardSum, backwardSum) = (false, 0.0, 0.0)
            for near in max(0, block - half)...min(blocks - 1, block + half) where free[near] {
                counted = true
                forwardSum += Double(forward.energy[near])
                backwardSum += Double(backward.energy[near])
            }
            return counted && backwardSum < forwardSum
        }
    }

    /// Streams the output and the estimate of each block from the direction that `takesBackward`
    /// names, with a fade over the N frames around each block edge where the choice switches. A false
    /// from `output` ends the stream after that block.
    static func choose(
        _ takesBackward: [Bool], forward: some BleedScratch, backward: some BleedScratch, frames: Int,
        parameters: Parameters,
        output: (_ error: UnsafeBufferPointer<Float>, _ estimate: UnsafeBufferPointer<Float>) -> Bool
    ) {
        let size = parameters.blockSize
        // The integral of a Hann window of N frames, from 0 to 1.
        let ramp = (0..<size).map { frame in
            let phase = (Double(frame) + 0.5) / Double(size)
            return Float(phase - sin(2 * Double.pi * phase) / (2 * Double.pi))
        }
        // The weight of the backward output at `frame` of the fade from `from` to `to`.
        let share = { (from: Bool, to: Bool, frame: Int) -> Float in
            from == to ? (to ? 1 : 0) : (to ? ramp[frame] : 1 - ramp[frame])
        }
        var (error, estimate, other) = (
            [Float](repeating: 0, count: size), [Float](repeating: 0, count: size), [Float](repeating: 0, count: size)
        )
        var weights = [Float](repeating: 0, count: size)
        var goesOn = true
        for (block, now) in takesBackward.enumerated() {
            let range = block * size..<min(block * size + size, frames)
            let before = takesBackward[max(0, block - 1)]
            let after = takesBackward[min(takesBackward.count - 1, block + 1)]
            let fades = before != now || after != now
            if fades {
                for frame in 0..<range.count {
                    weights[frame] =
                        frame < size / 2 ? share(before, now, frame + size / 2) : share(now, after, frame - size / 2)
                }
            }
            error.withUnsafeMutableBufferPointer { error in
                estimate.withUnsafeMutableBufferPointer { estimate in
                    other.withUnsafeMutableBufferPointer { other in
                        guard fades else {
                            if now {
                                backward.read(range, into: error)
                                backward.readEstimate(range, into: estimate)
                            } else {
                                forward.read(range, into: error)
                                forward.readEstimate(range, into: estimate)
                            }
                            return
                        }
                        forward.read(range, into: error)
                        backward.read(range, into: other)
                        for frame in 0..<range.count { error[frame] += weights[frame] * (other[frame] - error[frame]) }
                        forward.readEstimate(range, into: estimate)
                        backward.readEstimate(range, into: other)
                        for frame in 0..<range.count {
                            estimate[frame] += weights[frame] * (other[frame] - estimate[frame])
                        }
                    }
                    goesOn = output(
                        UnsafeBufferPointer(rebasing: error[0..<range.count]),
                        UnsafeBufferPointer(rebasing: estimate[0..<range.count]))
                }
            }
            guard goesOn else { return }
        }
    }
}
