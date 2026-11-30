import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Plan gate G6 and G13: the chapter copy of a 1 h AAC file with 500 chapters, each with a JPEG,
/// reads the cancel at least every 50 ms, from the call to the end of the copy. Load must not move
/// the measure, so the test counts the CPU time of the calling thread, which runs the copy loop,
/// and the reads per appended sample, because the loop waits for the AVFoundation threads.
extension M4AChapterTests {
    /// Writes `seconds` of a stereo tone at 44.1 kHz as AAC, through the export encoder.
    func longSource(seconds: Int) throws -> URL {
        let source = package.folder.url.appending(path: "long.m4a")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = 44_100
        let tone = ExportTests.tone(frames: 44_100, rate: 44_100)
        for channel in 0..<2 { buffer.floatChannelData![channel].update(from: tone, count: tone.count) }
        try writeFile(source, format: .aac(.k128), rate: 44_100, client: format) { sink throws(ExportError) in
            for _ in 0..<seconds { try sink(buffer) }
        }
        return source
    }

    /// The sample buffers that a passthrough read of the audio track of `url` gives: the audio
    /// appends of the copy.
    static func passthroughBuffers(_ url: URL) async throws -> Int {
        let asset = AVURLAsset(url: url, options: [AVURLAssetOverrideMIMETypeKey: "audio/mp4"])
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var buffers = 0
        while output.copyNextSampleBuffer() != nil { buffers += 1 }
        return buffers
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func anHourCopyWith500ChaptersReadsTheCancelOften() async throws {
        let source = try longSource(seconds: 3_600)
        let frames = try validFrames(source)
        let jpeg = try bytes(try artwork(300))
        let chapters = (0..<500).map { ExportChapter(title: "Chapter \($0)", start: $0 * 7 * 44_100, image: jpeg) }
        // Each chapter appends a title sample and an image sample.
        let appends = try await Self.passthroughBuffers(source) + 2 * chapters.count
        let output = package.folder.url.appending(path: "long-chapters.m4a")
        var (last, largest, reads, at) = (threadCPUTime(), Duration.zero, 0, 0)
        let begin = last
        try tagM4A(
            source, episode: Episode(), artwork: nil, chapters: chapters, chapterArtwork: nil, rate: 44_100,
            frames: frames, to: output,
            isCancelled: {
                let now = threadCPUTime()
                reads += 1
                if now - last > largest { (largest, at) = (now - last, reads) }
                last = now
                return false
            })
        let total = threadCPUTime() - begin
        print(
            "G13 probe: 1 h copy with 500 JPEG chapters in \(total) of CPU, largest gap between cancel reads \(largest), before read \(at) of \(reads) for \(appends) appends"
        )
        #expect(largest < .milliseconds(50), "largest gap \(largest) of CPU")
        #expect(reads > appends, "\(reads) cancel reads for \(appends) appends and the finish")
        try FileManager.default.removeItem(at: output)

        let cancel = threadCPUTime() + total / 4
        #expect(throws: ExportError.cancelled) {
            try tagM4A(
                source, episode: Episode(), artwork: nil, chapters: chapters, chapterArtwork: nil, rate: 44_100,
                frames: frames, to: output, isCancelled: { threadCPUTime() > cancel })
        }
        let stopped = threadCPUTime() - cancel
        print("G13 probe: a cancel at \(total / 4) of CPU returned \(stopped) of CPU later")
        #expect(stopped < .milliseconds(100), "the cancel returned \(stopped) of CPU later")
        #expect(!FileManager.default.fileExists(atPath: output.path), "the partial file stays")
    }
}

/// The CPU time of the calling thread.
private func threadCPUTime() -> Duration { .nanoseconds(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) }
