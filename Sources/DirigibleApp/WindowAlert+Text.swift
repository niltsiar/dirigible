import DirigibleAudio
import DirigibleCore
import Foundation

extension WindowAlert {
    /// The body under the title: only the follow alert and the question before a favorite removal have one.
    var message: String? {
        switch self {
        case .followOverlap(let overlap): overlap.body()
        case .confirmRemoveFavorite: L10n.alertFavoritesRemoveBody.text
        case .error(.sessionImport(let error, _)): L10n.detail(for: error)
        default: nil
        }
    }

    /// `session` gives the track names of an error. With no session, the text has the track IDs.
    func text(session: Session?) -> String {
        switch self {
        case .error(let error): L10n.message(for: error, session: session)
        case .importChain(let errors, let notImported):
            L10n.alertImportChain.format(errors.map { L10n.message(for: $0, session: session) }.joined(separator: "\n"))
                + (notImported.isEmpty
                    ? "" : "\n\n" + L10n.alertImportNotImported.format(notImported.joined(separator: "\n")))
        case .microphone(let access): L10n.message(for: .microphoneAccess(access))
        case .followOverlap(let overlap): overlap.title()
        case .confirmStopAndClose: L10n.alertCloseRecording.text
        case .confirmUnsavedClose: L10n.alertCloseUnsaved.text
        case .confirmRemoveTracks: L10n.alertTrackRemove.text
        case .noUnusedFiles(let scan): ([L10n.alertUnusedNone.text] + L10n.scanLines(scan)).joined(separator: "\n\n")
        case .exported(let paths, let report):
            L10n.alertExported.format(paths.joined(separator: "\n"))
                + (report.flatMap(L10n.exportedLoudness).map { "\n\n" + $0 } ?? "")
        case .exportedSet(let media, let parts):
            L10n.alertExported.format(media.joined(separator: "\n")) + "\n\n"
                + L10n.alertExportedParts.format(parts.joined(separator: "\n"))
        case .transcriptExport(let error): L10n.message(for: error)
        case .transcriptImport(let text): text
        case .placedWithNoClip(let segment): L10n.alertPlaceNoClip.format(segment.stem)
        case .transcribeFile(let error, let request):
            if case .file(let url, _) = request.model {
                L10n.message(for: error, modelFile: url)
            } else {
                L10n.message(for: error, session: session)
            }
        case .transcribeNoData(let error, _): L10n.message(for: error, session: session)
        case .transcribeTracks(let errors, let request, let kept):
            WindowAlert.errorLines(errors, request, kept: kept, session: session)
        case .templateTrash(let name): L10n.errorTemplateTrash.format(name)
        case .templateOpen(let name): L10n.errorTemplateOpen.format(name)
        case .templateNewKept(let name, _): L10n.errorTemplateKeptNew.format(name)
        case .templateOldKept(let name, _): L10n.errorTemplateKeptOld.format(name)
        case .binFileFault(let path, .missing): L10n.errorBinMissing.format(path)
        case .binFileFault(let path, .short): L10n.errorBinShort.format(path)
        case .binFileFault(let path, .unreadable): L10n.errorBinUnreadable.format(path)
        case .confirmRemoveFavorite(_, let name): L10n.alertFavoritesRemove.format(name)
        }
    }

    private static func errorLines(
        _ errors: [StudioError], _ request: TranscribeRequest, kept: Bool?, session: Session?
    ) -> String {
        var lines = errors.map { transcribe($0, request).text(session: session) }
        if errors.count > 1 { lines.insert(L10n.alertTranscribeTracks.text, at: 0) }
        if let kept { lines.append(request.stopLine(kept: kept)) }
        return lines.joined(separator: "\n")
    }
}
