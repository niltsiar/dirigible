import Foundation
import Testing

@testable import DirigibleAudio

/// C1 to C4 of run user-model-file: the refusals and the passes of the parse of a model
/// file of the user (decision 0065, D8).
struct WhisperModelFileTests {
    @Test func aSyntheticFileWithEachTensorPasses() throws {
        let file = try GgmlFixture().read().get()

        #expect(file.facts == WhisperModelFacts(audioLayers: 1, textLayers: 1, melCount: 80, isMultilingual: true))
        #expect(file.facts.kind == nil)
    }

    @Test func eachHparamOutsideTheModelsIsUnsupported() throws {
        let cases: [(String, (inout GgmlFixture) -> Void)] = [
            ("n_text_state 384 with n_text_head 0", { $0.textHeads = 0 }),
            ("n_text_state 384 with n_text_head 7", { $0.textHeads = 7 }),
            ("n_audio_state 384 with n_audio_head 7", { $0.audioHeads = 7 }),
            ("n_audio_state 512 and n_text_state 384", { $0.audioWidth = 512 }),
            ("n_mels 81", { $0.melCount = 81 }),
            ("n_audio_ctx 1501", { $0.audioContext = 1_501 }),
            ("n_text_ctx 449", { $0.textContext = 449 }),
            ("n_fft 200", { $0.fftBins = 200 }),
            ("n_audio_layer 0", { $0.audioLayers = 0 }),
            ("n_text_layer 0", { $0.textLayers = 0 }),
            ("n_audio_layer 33", { $0.audioLayers = 33 }),
            ("n_text_layer 33", { $0.textLayers = 33 }),
        ]
        for (reason, change) in cases {
            var fixture = GgmlFixture()
            change(&fixture)
            #expect(try fixture.read() == .failure(.unsupported(reason)), "\(reason)")
        }
    }

    /// C3: the catalog files of `scripts/fetch-whisper-test-model.sh` pass with their facts.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func eachCatalogFilePasses() throws {
        let expected: [WhisperModel: WhisperModelFacts] = [
            .tinyQ51: WhisperModelFacts(audioLayers: 4, textLayers: 4, melCount: 80, isMultilingual: true),
            .base: WhisperModelFacts(audioLayers: 6, textLayers: 6, melCount: 80, isMultilingual: true),
            .smallQ51: WhisperModelFacts(audioLayers: 12, textLayers: 12, melCount: 80, isMultilingual: true),
        ]
        for (model, facts) in expected {
            let url = try WhisperFixture.model(model).url
            let file = try WhisperModelFile.read(url)
            let size = try url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize
            #expect(file.facts == facts && size == model.byteCount, "\(model)")
        }
    }
}

/// C2: the walk of the tensor headers and the scan of the decoder positional embedding.
extension WhisperModelFileTests {
    static let positional = "decoder.positional_embedding"
    /// A tensor that the parse does not name.
    static let other = "encoder.ln_post.bias"

    @Test func aCutInsideEachPartIsTruncated() throws {
        let cuts: [(String, (GgmlFixture.Layout) -> Int)] = [
            ("hparams", { _ in 20 }),
            ("mel filters", { $0.melFilters + 100 }),
            ("vocabulary", { $0.vocabulary + 10 }),
            ("tensor header", { $0.headers[Self.other, default: 0] + 14 }),
            ("tensor data", { $0.data[Self.positional, default: 0] + 8 }),
        ]
        for (part, offset) in cuts {
            let result = try GgmlFixture().read { data, layout in data = data.prefix(offset(layout)) }
            #expect(result == .failure(.truncated), "\(part)")
        }
        #expect(throws: Never.self) { try GgmlFixture().read().get() }
    }

    /// Seeded: each cut of the file at a random offset is refused, never passed.
    @Test func eachCutOfTheFileIsRefused() throws {
        var random = SeededGenerator(seed: 23)
        let end = GgmlFixture().bytes().layout.end
        for _ in 0..<12 {
            let cut = Int.random(in: 0..<end, using: &random)
            let result = try GgmlFixture().read { data, _ in data = data.prefix(cut) }
            #expect(throws: (any Error).self, "cut at \(cut)") { try result.get() }
        }
    }

    @Test func eachBadTensorHeaderIsDamaged() throws {
        let other = Self.other
        let cases: [(String, (inout GgmlFixture.Tensor) -> Void)] = [
            ("tensor type 99 of \(other)", { $0.type = 99 }),
            ("dimension count 0", { $0.dimensions = [] }),
            ("dimension count 5", { $0.dimensions = [384, 1, 1, 1, 1] }),
            ("dimensions [384, 0] of \(other)", { $0.dimensions = [384, 0] }),
            ("dimensions [-1] of \(other)", { $0.dimensions = [-1] }),
            ("name length 0", { $0.name = "" }),
            ("name length 65", { $0.name = String(repeating: "n", count: 65) }),
            ("row of 384 values of type 12 in \(other)", { $0.type = 12 }),
        ]
        for (reason, change) in cases {
            var fixture = GgmlFixture()
            fixture.tensors = fixture.modelTensors.map { tensor in
                var tensor = tensor
                if tensor.name == other { change(&tensor) }
                return tensor
            }
            #expect(try fixture.read() == .failure(.damaged(reason)), "\(reason)")
        }
    }

    /// The loader counts loads, not names: a tensor given twice in place of a missing one loads and
    /// leaves the missing tensor with no data.
    @Test func aTensorNameGivenTwiceIsDamaged() throws {
        var fixture = GgmlFixture()
        fixture.tensors = fixture.modelTensors.map { tensor in
            var tensor = tensor
            if tensor.name == "encoder.ln_post.weight" { tensor.name = Self.other }
            return tensor
        }

        #expect(try fixture.read() == .failure(.damaged("tensor \(Self.other) twice")))
    }

    /// A 1 s trial does not reach the last rows: they end only a longer job.
    @Test func aNaNInTheLastPositionalRowIsDamaged() throws {
        let fixture = GgmlFixture()
        for value in [Float.nan, .infinity] {
            let result = try fixture.read { data, layout in
                let lastRow = layout.data[Self.positional, default: 0] + 447 * 384 * 4
                data.put(value, at: lastRow + 383 * 4)
            }

            #expect(result == .failure(.damaged("NaN or infinite value in \(Self.positional)")), "\(value)")
        }
    }

    /// A read that EINTR ends and reads that give fewer bytes than asked give the bytes of the
    /// file: the reader reads again.
    @Test func shortReadsAndEINTRGiveTheBytesOfTheFile() throws {
        let bytes = (0..<10_000).map { UInt8(truncatingIfNeeded: $0 &* 7) }
        var calls = 0
        var reader = WhisperModelFile.Reader(size: bytes.count) { buffer, offset in
            calls += 1
            guard calls > 1 else {
                errno = EINTR
                return -1
            }
            let count = min(buffer.count, 3, bytes.count - Int(offset))
            buffer.copyBytes(from: bytes[Int(offset)..<Int(offset) + count])
            return count
        }

        #expect(Array(try reader.take(bytes.count)) == bytes)
    }
}
