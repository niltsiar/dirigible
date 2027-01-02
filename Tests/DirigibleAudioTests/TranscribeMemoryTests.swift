import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

#if DEBUG
    /// The memory of one transcription job (decision 0065 D3).
    @MainActor
    struct TranscribeMemoryTests {
        /// The physical footprint of the process now, in bytes.
        nonisolated static func footprint() -> Int {
            var info = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
                }
            }
            return status == 0 ? Int(info.ri_phys_footprint) : 0
        }

        /// The buffers of one read of 60 s take 11 MB, so 40 reads that stay until the end of the job take 440 MB.
        /// Other suites run in this process, so the smallest growth of three rounds counts: the fault grows in each one.
        @Test func eachPieceFreesItsBuffers() async throws {
            let fixture = try await ExportStudioFixture.make { package in
                try package.addFile("f2", channels: [ExportTests.tone(frames: 2_880_000)])
                try package.addTrack("t2", clip: "c2", file: "f2", start: 0, offset: 0, length: 2_880_000)
            }
            let (record, growth) = (EngineRecord(), OSAllocatedUnfairLock(initialState: Int.max))
            let engine: TranscribeEngine = { _, _, _, _, read, _, _ throws(TranscribeError) in
                _ = try read(0)
                for _ in 1...3 {
                    let start = Self.footprint()
                    for _ in 1...40 { record.add(qos: qos_class_self(), samples: try read(0).count) }
                    growth.withLock { $0 = min($0, Self.footprint() - start) }
                }
                return Transcription(pieces: [[]], language: "es")
            }
            let studio = try await StudioTranscribeTests.open(fixture.package, engine: engine)

            _ = try await StudioTranscribeTests.job(studio, track: "t2").value.get()

            #expect(record.samples.count == 120 && record.samples.allSatisfy { abs($0 - 960_000) <= 32 })
            let kept = growth.withLock { $0 }
            #expect(kept < 160 << 20, "40 reads of a piece keep \(kept >> 20) MB")
            await studio.settle()
        }
    }
#endif
