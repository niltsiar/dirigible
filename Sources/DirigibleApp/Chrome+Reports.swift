import DirigibleAudio

extension ChromeState {
    /// The report banners, in order. Each report shows only while the session is at the revision
    /// of its stamp, so the next change of the session hides it. A take does not hide the stop banner. The row of a
    /// take over a range has its own rule (`takePlaysRow`).
    @MainActor static func reportBanners(_ model: SessionWindow, _ studio: Studio) -> [WindowBanner] {
        var banners: [WindowBanner] = []
        if let row = model.takePlaysRow(studio) { banners.append(row) }
        if let shown = model.exportReport, shown.revision == studio.sessionRevision {
            banners.append(.exportReport(shown.report, file: shown.file, url: shown.url))
        }
        if let shown = model.exportSet, shown.revision == studio.sessionRevision { banners += shown.banners }
        if let shown = model.stemsShown, shown.revision == studio.sessionRevision { banners += shown.banners }
        if let shown = model.chapterWarnings, shown.revision == studio.sessionRevision { banners += shown.banners }
        if let shown = model.transcriptLeftOut, shown.revision == studio.sessionRevision {
            banners.append(.transcriptLeftOut(count: shown.count, file: shown.file))
        }
        if let shown = model.transcriptFollow.importReport, shown.revision == studio.sessionRevision {
            banners.append(
                .transcriptImported(shown.text, detail: shown.detail, leftOut: shown.leftOut, press: shown.press))
        }
        if let shown = model.levelReport, shown.revision == studio.sessionRevision {
            banners.append(.levelReport(shown.report, press: shown.press))
        }
        if let shown = model.denoiseReport, shown.revision == studio.sessionRevision {
            banners.append(.noiseUnchanged(press: shown.press))
        }
        if let shown = model.repairReport, shown.revision == studio.sessionRevision {
            banners.append(.soundRepaired(shown.result, press: shown.press))
        }
        if let shown = model.debleedReport, shown.revision == studio.sessionRevision {
            banners.append(.debleedResult(shown.text, warns: shown.warns, press: shown.press))
        }
        if let shown = model.rideReport, shown.revision == studio.sessionRevision {
            banners.append(.leveledOverTime(shown.result, press: shown.press))
        }
        if let shown = model.voiceMatchReport, shown.revision == studio.sessionRevision { banners.append(shown.banner) }
        if let shown = model.sessionImportReport, shown.revision == studio.sessionRevision {
            banners.append(shown.banner)
        }
        if let shown = model.duckReport, shown.revision == studio.sessionRevision { banners.append(shown.banner) }
        if let shown = model.syncReport, shown.revision == studio.sessionRevision {
            banners.append(shown.banner)
            if case .syncMoved(let moved, _, let press) = shown.banner, moved.cuts, moved.notCorrected {
                banners.append(.syncCut(moved, press: press))
            }
        }
        if let shown = model.pruneReport, shown.revision == studio.sessionRevision {
            if !shown.report.failed.isEmpty { banners.append(.unusedFilesFailed(shown.report.failed.map(\.item.path))) }
        }
        if let shown = model.archiveShown {
            if shown.kind == .archive, shown.revision == studio.sessionRevision {
                banners.append(.archiveSaved(net: shown.report.bytesFreed - shown.report.bytesWritten))
            }
            // A replayed edit changes the revision, so the damaged files stay listed until the next job.
            if !shown.damaged.isEmpty { banners.append(.archiveDamaged(shown.damaged)) }
        }
        switch model.transcribe.notice {
        case .stopped(let request, let revision, let press) where studio.onlyTakes(since: revision):
            banners.append(.transcriptionStopped(request, press: press))
        case .result(let result, let revision, let press) where revision == studio.sessionRevision:
            banners.append(.transcriptionResult(result, press: press))
        default: break
        }
        if let shown = model.consentExpired, shown.revision == studio.sessionRevision {
            banners.append(.consentExpired(agent: shown.agent))
        }
        // One row for each take that a revision of an agent moved from in sync to broken
        // (decision 0061): a user edit, an undo, and a take outcome have no agent.
        let change = studio.takeSyncChange
        if change.revision == studio.sessionRevision, let agent = change.agent {
            for item in change.changes {
                guard case .inSync = item.old, case .broken(let from, _) = item.new else { continue }
                banners.append(
                    .takeSyncBroken(
                        take: item.take, from: from, rate: studio.session.sampleRate, agent: agent.name,
                        revision: change.revision))
            }
        }
        return banners
    }
}
