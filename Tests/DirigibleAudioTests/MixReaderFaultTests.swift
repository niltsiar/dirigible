import AVFoundation
import DirigibleCore
import Testing

@testable import DirigibleAudio

/// The faults of `MixReader` when it closes a file at `openLimit` and opens it again.
struct MixReaderFaultTests {
    /// Clip 0 and the last clip play the file x, and each clip between them plays its own file. The
    /// first open of x gives a file whose read fails. A later open gives the real file and `later`.
    /// Control: with 31 other files, x stays open and opens one time.
    @Test(arguments: [31, 32], [nil, .short(50)] as [MediaFault?])
    func aReadFaultStaysAfterASecondOpen(others: Int, later: MediaFault?) throws {
        let package = try MixPackage()
        let files: [FileID] = ["x"] + (1...others).map { FileID("f\($0)") }
        for file in files { try package.addFile(file, channels: [ramp(frames: 100)]) }
        try package.session.addTrack("t1", name: "t1", layout: .mono)
        let order = files + ["x"]
        for (index, file) in order.enumerated() {
            try package.session.place(
                Clip(id: ClipID("c\(index)"), file: file, start: Frames(index * 100), offset: 0, length: 100),
                on: "t1")
        }
        let opens = StepCounter { $0 == 1 }
        let reader = MixReader(
            package: package.url, session: package.session,
            open: { file, clips, rate throws(POSIXError) in
                guard file.id == "x" else { return try openMedia(file, in: clips, rate: rate) }
                if opens.next() { return (try? UnreadableFile(forReading: clips.appending(path: file.path)), nil, nil) }
                let (audio, _, stamp) = try openMedia(file, in: clips, rate: rate)
                return (audio, later, stamp)
            })

        for index in order.indices {
            _ = try package.render(reader, Frames(index * 100)..<Frames((index + 1) * 100))
            if index == 0 { #expect(reader.faults == ["x": .unreadable], "the first read fails") }
        }

        #expect(opens.calls == (others == 32 ? 2 : 1))
        #expect(reader.faults == ["x": .unreadable])
    }
}

/// A file that opens, and whose read fails.
private final class UnreadableFile: AVAudioFile, @unchecked Sendable {
    override func read(into buffer: AVAudioPCMBuffer, frameCount frames: AVAudioFrameCount) throws {
        throw CocoaError(.fileReadUnknown)
    }
}
