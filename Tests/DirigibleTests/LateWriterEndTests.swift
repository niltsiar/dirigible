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
    /// 0.5 s. Returns when that audio is in the past, so each frame of it is from before a stop. With
    /// `peaks`, a peak pass is in a read that does not return.
    private func recordOnAHungDisk(_ disk: Gate, copy: Bool = false, peaks: AsyncGate? = nil) async throws
        -> (SessionWindow, Studio, DeviceWriter)
    {
        let (model, studio, _) = try await open(tracks: 1)
        if copy {
            let copies = folder.url.appending(path: "Copies")
            try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
            studio.secondCopyFolder = copies
        }
        if let peaks {
            studio.environment.beforePeakBlock = { _ in await peaks.wait() }
            studio.peakLoad = PeakLoad(cache: folder.url.appending(path: "Peaks"))
            studio.loadPeaks()
            await peaks.entered()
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

    /// Quits with Quit Now for a copy, and with `answer` to the question about a late writer. Returns
    /// the reply and the texts of the questions.
    private func quit(late answer: Bool = true) async -> (reply: Bool?, questions: [String]) {
        var questions: [String] = []
        var reply: Bool?
        app.confirmQuit = { message, _, unsaved in
            questions.append(message)
            let late = message == L10n.alertQuitLate.format("Duo")
            #expect(unsaved == late, "Return must not take Quit when audio can be lost")
            return late ? answer : true
        }
        app.confirmWaitForCopy = { false }
        app.replyToTerminate = { reply = $0 }
        #expect(app.applicationShouldTerminate(NSApp) == .terminateLater)
        await until("Quit replies") { reply != nil }
        return (reply, questions)
    }

    private func backups(_ studio: Studio) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: studio.url.appending(path: "Backups").path)) ?? [])
            .sorted()
    }

    /// Ends the hang. The writer then has the 0.5 s: 24,000 frames of 3 bytes.
    private func expectTheAudioCame(_ disk: Gate, _ writer: DeviceWriter) async {
        disk.open()
        await writer.finish()
        #expect(writer.wavBytes == 72_000, "the 0.5 s was not in the ring")
    }

    /// "Stop the recording and quit?", Quit, and the writer misses the stop limit. Quit names it before
    /// it ends the app, also when the take has a second copy, which misses the same audio. Cancel keeps
    /// the app and the window.
    @Test(arguments: [false, true])
    func aQuitWhoseStopMissesAWriterAsksOnceMore(copy: Bool) async throws {
        let disk = Gate()
        defer { disk.open() }
        let (model, _, writer) = try await recordOnAHungDisk(disk, copy: copy)
        let late = L10n.alertQuitLate.format("Duo")

        let cancelled = await quit(late: false)

        #expect(cancelled.questions == [L10n.alertQuitRecording.text, late])
        #expect(cancelled.reply == false && !app.terminating && app.windows.count == 1)
        let quit = await quit()
        #expect(quit.questions == [late] && quit.reply == true)
        #expect(writer.wavBytes < 72_000, "the audio came in time, so the question has no cause")
        await expectTheAudioCame(disk, writer)
        await model.close()
    }

    /// Stop and Close, and the writer misses the stop limit. The window stays with the alert that names
    /// Retry Finalize. The next close closes it, so a writer that never ends does not hold the window,
    /// and writes no backup to its disk. Quit still asks while the writer holds the audio, and not after.
    @Test func aCloseWhoseStopMissesAWriterKeepsTheWindow() async throws {
        let disk = Gate()
        defer { disk.open() }
        let (model, studio, writer) = try await recordOnAHungDisk(disk)
        let kept = backups(studio)
        studio.peakLoad = PeakLoad(cache: folder.url.appending(path: "Peaks"))

        model.requestClose(via: .other)
        #expect(model.alert == .confirmStopAndClose)
        await model.confirmStopAndClose()

        #expect(model.alert == .error(.writerDidNotStop("Duo")))
        #expect(app.windows.count == 1, "the window closed and named no late writer")
        #expect(studio.peakLoad.pass == nil, "a peak pass reads from the disk of the late writer")
        await model.close()
        #expect(app.windows.isEmpty, "a second close does not close the window")
        #expect(backups(studio) == kept, "a close wrote to the disk of the late writer")
        #expect(await quit(late: false).questions == [L10n.alertQuitLate.format("Duo")])
        await expectTheAudioCame(disk, writer)
        await until("the finished writer is not late") { app.lateWriters.names.isEmpty }
        #expect(app.applicationShouldTerminate(NSApp) == .terminateNow, "Quit asks about audio that is on disk")
    }

    /// The disk also holds a peak read from before the take. The close does not wait for it.
    @Test func aHeldPeakReadDoesNotHoldTheCloseOfALateWriter() async throws {
        let (disk, peaks) = (Gate(), AsyncGate())
        defer {
            peaks.open()
            disk.open()
        }
        let (model, _, writer) = try await recordOnAHungDisk(disk, peaks: peaks)

        let close = Task { await model.close() }
        // The alert alone comes from the stop, before the close is at the peak pass.
        await until("the close waits for the peak read") {
            guard case .open = model.phase else { return false }
            return model.alert == .error(.writerDidNotStop("Duo"))
        }

        peaks.open()
        await close.value
        await expectTheAudioCame(disk, writer)
        await model.close()
    }
}
