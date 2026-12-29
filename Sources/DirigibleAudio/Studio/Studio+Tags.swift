import DirigibleCore
import Foundation

extension Studio {
    /// True while the job in the export slot writes tags to a finished MP3. It shows no sheet.
    public var writesTags: Bool { exportJob?.kind == .tags }

    /// Writes the tags of `episode` to the MP3 at `url` in the export job slot, as `saveTemplate`. `url` is
    /// a resolved path, so the disk check of a take reads the disk of the file, not of a link to it.
    /// `.busy` when the slot is not free. `.tags(.cancelled)` after a take start in this or another
    /// studio, `settle()`, or a cancel of the caller: `exportStop` gives the cause, nil for the caller.
    public func writeTags(_ episode: Episode, toMP3 url: URL) async throws(StudioError) -> TagWriteReport {
        try checkNotBusy()
        guard pendingTake == nil, exportJob == nil else { throw .busy }
        exportNumber += 1
        exportStop = nil
        let number = exportNumber
        let task = jobTask { package, isCancelled in
            Result { () throws(TagWriteError) in
                try DirigibleAudio.writeTags(episode, toMP3: url, package: package, isCancelled: isCancelled)
            }
        }
        exportJob = ExportJob(
            number: number, url: url, progress: 0, report: { _ in }, task: Self.handle(task), kind: .tags)
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if exportJob?.number == number { exportJob = nil }
        do { return try result.get() } catch { throw .tags(error) }
    }
}
