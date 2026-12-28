import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// A device writer that misses the stop limit in the stop that a Quit or a close makes (decision
/// 0030). The session disk does not answer, so audio from before the stop is in no file. The user
/// reads that before the app or the window goes.
extension ChromeTests {
    /// Records with a writer queue that does not answer, as with a session disk that hangs, and feeds
    /// 0.5 s. Returns when that audio is in the past, so each frame of it is from before a stop.
    private func recordOnAHungDisk(_ disk: Gate, copy: Bool = false) async throws
        -> (SessionWindow, Studio, DeviceWriter)
    {
        let (model, studio, _) = try await open(tracks: 1)
        if copy {
            let copies = folder.url.appending(path: "Copies")
            try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
            studio.secondCopyFolder = copies
        }
        studio.environment.stopLimit = .milliseconds(300)
        model.armed = ["t1"]
        await model.record()
        try #require(model.canStop, "the take runs")
        let writer = try #require(studio.writers["duo"])
        writer.queue.async { disk.waitOnce() }
        await disk.entered()
        await hal.feed(seconds: 0.5)
        let end = hostNanosNow() + 500_000_000
        await until("the fed audio is not in the past") { hostNanosNow() > end }
        return (model, studio, writer)
    }

    /// Quits with yes to each question and Quit Now for a copy. Returns the texts of the questions.
    private func quit() async -> [String] {
        var questions: [String] = []
        var reply: Bool?
        app.confirmQuit = { message, _, _ in
            questions.append(message)
            return true
        }
        app.confirmWaitForCopy = { false }
        app.replyToTerminate = { reply = $0 }
        #expect(app.applicationShouldTerminate(NSApp) == .terminateLater)
        await until("Quit replies") { reply != nil }
        return questions
    }

    /// Ends the hang. The writer then has the 0.5 s: 24,000 frames of 3 bytes.
    private func expectTheAudioCame(_ disk: Gate, _ writer: DeviceWriter) async {
        disk.open()
        await writer.finish()
        #expect(writer.wavBytes == 72_000, "the 0.5 s was not in the ring")
    }

    /// "Stop the recording and quit?", Quit, and the writer misses the stop limit. Quit names it before
    /// it ends the app, also when the take has a second copy, which misses the same audio.
    @Test(arguments: [false, true])
    func aQuitWhoseStopMissesAWriterAsksOnceMore(copy: Bool) async throws {
        let disk = Gate()
        defer { disk.open() }
        let (model, _, writer) = try await recordOnAHungDisk(disk, copy: copy)

        let questions = await quit()

        #expect(questions == [L10n.alertQuitRecording.text, L10n.alertQuitLate.format("Duo")])
        #expect(writer.wavBytes < 72_000, "the audio came in time, so the question has no cause")
        await expectTheAudioCame(disk, writer)
        await model.close()
    }

    /// Stop and Close, and the writer misses the stop limit. The window stays with the alert that names
    /// Retry Finalize. The next close closes it, so a disk that never answers does not hold the window.
    @Test func aCloseWhoseStopMissesAWriterKeepsTheWindow() async throws {
        let disk = Gate()
        defer { disk.open() }
        let (model, _, writer) = try await recordOnAHungDisk(disk)

        model.requestClose(via: .other)
        #expect(model.alert == .confirmStopAndClose)
        await model.confirmStopAndClose()

        #expect(model.alert == .error(.writerDidNotStop("Duo")))
        #expect(app.windows.count == 1, "the window closed and named no late writer")
        await model.close()
        #expect(app.windows.isEmpty, "a second close does not close the window")
        await expectTheAudioCame(disk, writer)
    }
}
