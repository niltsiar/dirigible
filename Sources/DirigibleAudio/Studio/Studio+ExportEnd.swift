extension Studio {
    /// Cancels the running export: Cancel in the export sheet. It ends within one chunk.
    public func cancelExport() {
        guard let job = exportJob else { return }
        if exportStop == nil { exportStop = .user }
        job.task.cancel()
    }

    /// Cancels the running export and waits for its end. `settle()` calls it after it sets
    /// `settling`. A take start calls it after its lookup, route, and access checks and before
    /// its disk check and its save, so a refused take start keeps the export. With `yielding`,
    /// a take of another studio ends it, and `export` throws `.exportYielded`. `exportStop` gets
    /// `stop`, and a job that an earlier stop cancelled keeps its first cause.
    func endExport(_ stop: ExportStop, yielding: Bool = false) async {
        guard let job = exportJob else { return }
        if exportStop == nil {
            exportStop = stop
            if yielding { yieldedExport = job.number }
        }
        job.task.cancel()
        _ = await job.task.value
        if exportJob?.number == job.number { exportJob = nil }
    }
}
