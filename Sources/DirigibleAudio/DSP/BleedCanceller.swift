import Accelerate

/// Forward block reads of one signal of a bleed run (decision 0087 D11).
protocol BleedBlockSource {
    var frames: Int { get }
    /// Writes the frames of `range`, inside `0..<frames`, to the start of `buffer`.
    func read(_ range: Range<Int>, into buffer: UnsafeMutableBufferPointer<Float>)
}

/// The array form of a block source, for tests.
struct BleedArraySource: BleedBlockSource {
    let samples: [Float]
    init(_ samples: [Float]) { self.samples = samples }
    var frames: Int { samples.count }
    func read(_ range: Range<Int>, into buffer: UnsafeMutableBufferPointer<Float>) {
        _ = buffer.update(fromContentsOf: samples[range])
    }
}

/// One direction of the bleed canceller of decision 0087 D5: a partitioned-block frequency-domain
/// adaptive filter in two passes over a run. The reference is aligned: its lag is moved to the
/// 30 ms pre-span of the filter. The output is the mic minus the filter output, with no filter on
/// the mic, so where the filter output is 0 the output is the mic sample for sample.
enum BleedCanceller {
    struct Parameters {
        let sampleRate: Int
        /// N: the power of 2 nearest 1024 x rate / 48 kHz.
        let blockSize: Int
        /// M: the blocks of the 280 ms span (30 ms before the lag, 250 ms after it), rounded up.
        let partitions: Int

        init(sampleRate: Int) {
            self.sampleRate = sampleRate
            blockSize = 1 << Int(log2(1024 * Double(sampleRate) / 48_000).rounded())
            let spanFrames = sampleRate * 280 / 1000
            partitions = (spanFrames + blockSize - 1) / blockSize
        }

        /// The weight of the new frame in the time smoothing of the suppressor (D6): N / rate.
        var suppressorWeight: Double { Double(blockSize) / Double(sampleRate) }
        /// The blocks of the 200 ms hold on each side of a double-talk mark.
        var holdBlocks: Int { Int((0.2 * Double(sampleRate) / Double(blockSize)).rounded()) }
    }

    /// The filter weights of a pass: M spectra of 2N frames in the packed form of `vDSP_DFT_zrop`.
    struct Weights {
        let real: [Float]
        let imaginary: [Float]
    }

    /// Pass 1 and pass 2 (D5). Pass 1 adapts in every block and marks double talk. Pass 2 starts
    /// from the pass 1 weights after 30 s of reference speech, or after half the reference speech
    /// of the run when it has under 60 s, adapts only in reference speech outside the marks and
    /// their hold, and gives `output` the output and the filter estimate of each block in order.
    /// `speech` is the `speechBlocks` of the reference. Returns the pass 1 marks of each block.
    /// `step` gets the frames that both passes did before each block, and a false stops the run.
    @discardableResult
    static func run(
        mic: some BleedBlockSource, reference: some BleedBlockSource, parameters: Parameters, speech: [Bool],
        step: (_ frames: Int) -> Bool = { _ in true },
        output: (_ error: UnsafeBufferPointer<Float>, _ estimate: UnsafeBufferPointer<Float>) -> Void
    ) -> [Bool] {
        precondition(mic.frames == reference.frames, "the reference spans the run")
        let blockSeconds = Double(parameters.blockSize) / Double(parameters.sampleRate)
        let warm = min(30, Double(speech.filter { $0 }.count) * blockSeconds / 2)
        var (spoken, snapshotBlock) = (0, max(0, speech.count - 1))
        for (block, talks) in speech.enumerated() {
            spoken += talks ? 1 : 0
            if Double(spoken) * blockSeconds >= warm {
                snapshotBlock = block
                break
            }
        }
        var stopped = false
        let first = pass(
            mic: mic, reference: reference, parameters: parameters, speech: speech, snapshotBlock: snapshotBlock,
            step: { frames in
                stopped = !step(frames)
                return !stopped
            })
        guard !stopped else { return first.marks }
        var adapt = speech
        for (block, marked) in first.marks.enumerated() where marked {
            let hold = max(0, block - parameters.holdBlocks)...min(speech.count - 1, block + parameters.holdBlocks)
            for held in hold { adapt[held] = false }
        }
        _ = pass(
            mic: mic, reference: reference, parameters: parameters, speech: speech, start: first.snapshot, adapt: adapt,
            output: output, step: { step(mic.frames + $0) })
        return first.marks
    }

    /// The blocks whose reference mean square is over -40 dBFS. `isCancelled` is read before each block:
    /// true stops the scan with the blocks up to there. A `step` closure has the other direction: true
    /// goes on.
    static func speechBlocks(
        _ reference: some BleedBlockSource, _ parameters: Parameters, isCancelled: () -> Bool = { false }
    ) -> [Bool] {
        let size = parameters.blockSize
        var block = [Float](repeating: 0, count: size)
        var speech: [Bool] = []
        for start in stride(from: 0, to: reference.frames, by: size) {
            guard !isCancelled() else { break }
            block.withUnsafeMutableBufferPointer { block in
                block.update(repeating: 0)
                reference.read(start..<min(start + size, reference.frames), into: block)
                speech.append(isSpeech(UnsafeBufferPointer(block)))
            }
        }
        return speech
    }

    /// True for a run with 60 s or more of reference speech: it takes both directions and the block
    /// choice. A shorter run takes the forward direction only, because in reversed time its double
    /// talk can come before pass 2 starts.
    static func takesBothDirections(_ speech: [Bool], _ parameters: Parameters) -> Bool {
        Double(speech.filter { $0 }.count * parameters.blockSize) >= 60 * Double(parameters.sampleRate)
    }

    /// One pass. With no `start`, the filter starts at 0 with the start step of `mdf.c`; with no
    /// `adapt`, it adapts in every block. The double-talk mark of a block reads its `speech` flag,
    /// or with no `speech`, the speech of its reference read. Returns the double-talk marks of each
    /// block and the foreground weights after `snapshotBlock`. With `snapshotEvery` over 0, `snapshotted` gets
    /// the foreground weights after each block whose count is a multiple of it. `step` gets the
    /// frames done before each block, and a false stops the pass.
    static func pass(
        mic: some BleedBlockSource, reference: some BleedBlockSource, parameters: Parameters, speech: [Bool]? = nil,
        start: Weights? = nil, adapt: [Bool]? = nil, snapshotBlock: Int? = nil, snapshotEvery: Int = 0,
        output: (_ error: UnsafeBufferPointer<Float>, _ estimate: UnsafeBufferPointer<Float>) -> Void = { _, _ in },
        snapshotted: (_ block: Int, _ weights: Weights) -> Void = { _, _ in },
        step: (_ frames: Int) -> Bool = { _ in true }
    ) -> (marks: [Bool], snapshot: Weights?) {
        let filter = BleedFilter(parameters: parameters, start: start)
        let size = parameters.blockSize
        var (mark, snapshot) = ([Bool](), Weights?.none)
        var (micBlock, referenceBlock) = ([Float](repeating: 0, count: size), [Float](repeating: 0, count: size))
        for (block, first) in stride(from: 0, to: mic.frames, by: size).enumerated() {
            guard step(first) else { break }
            let range = first..<min(first + size, mic.frames)
            micBlock.withUnsafeMutableBufferPointer { micBlock in
                referenceBlock.withUnsafeMutableBufferPointer { referenceBlock in
                    micBlock.update(repeating: 0)
                    referenceBlock.update(repeating: 0)
                    mic.read(range, into: micBlock)
                    reference.read(range, into: referenceBlock)
                    mark.append(
                        filter.step(
                            mic: micBlock.baseAddress!, reference: referenceBlock.baseAddress!,
                            speech: speech?[block] ?? isSpeech(UnsafeBufferPointer(referenceBlock)),
                            adapt: adapt?[block] ?? true))
                }
            }
            output(
                UnsafeBufferPointer(rebasing: filter.output[0..<range.count]),
                UnsafeBufferPointer(rebasing: filter.estimate[0..<range.count]))
            if block == snapshotBlock { snapshot = filter.foregroundWeights }
            if snapshotEvery > 0 && (block + 1) % snapshotEvery == 0 { snapshotted(block, filter.foregroundWeights) }
        }
        return (mark, snapshot)
    }

    private static func isSpeech(_ block: UnsafeBufferPointer<Float>) -> Bool {
        var meanSquare: Float = 0
        vDSP_measqv(block.baseAddress!, 1, &meanSquare, vDSP_Length(block.count))
        return meanSquare > 1e-4
    }
}
