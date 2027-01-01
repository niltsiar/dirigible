import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import Foundation

/// The clip of a follow track that a refused ripple would have moved over another clip: its track and
/// its start before the edit.
struct FollowOverlap: Hashable {
    let track: TrackID
    let trackName: String
    let start: Frames
    let rate: Int

    /// `table` gives the format of a key: the tests read the tables, which `Bundle.main` lacks.
    func title(table: (L10n) -> String = { $0.text }) -> String { table(.alertFollowOverlapTitle) }

    func body(locale: Locale = .current, table: (L10n) -> String = { $0.text }) -> String {
        String(
            format: table(.alertFollowOverlapBody), locale: locale, trackName,
            SilenceReview.clock(start, rate: rate))
    }
}

/// A favorite or a group of the Favorites store, for the question before its removal.
enum FavoritePart: Hashable {
    case item(BinItemID)
    case group(BinID)
}

/// A question or an error that the window shows.
enum WindowAlert: Hashable {
    case error(StudioError)
    /// The end of an import of several files (run 13c): the error of each file that did not
    /// import, in the drop order, and the names of the files after a stop of the chain.
    case importChain([StudioError], notImported: [String])
    case microphone(MicrophoneAccess)
    /// A ripple would move a clip of a follow track over another clip (decision 0073).
    case followOverlap(FollowOverlap)
    case confirmStopAndClose
    case confirmUnsavedClose
    /// Remove Track of tracks with clips (ui-polish A1). The alert holds the IDs: the binding sets
    /// `alert` to nil before the button action runs.
    case confirmRemoveTracks([TrackID])
    /// The report after an export: the paths of the files that rendered as silence (decision 0003),
    /// and the loudness of an export with a target (decision 0032).
    case exported([String], LoudnessReport?)
    /// The report after a split export whose media was bad (decision 0067): the paths of the media
    /// files, and the names of the part files that have silence from them.
    case exportedSet(media: [String], parts: [String])
    /// Remove Unused Files found no file to move (decision 0047). The scan gives the kept files,
    /// the damaged backups, and the pool entries that are not a regular file.
    case noUnusedFiles(UnusedFiles)
    /// File > Export Transcript wrote no file.
    case transcriptExport(TranscriptExportError)
    /// File > Import Transcript changed nothing: the text of the reason.
    case transcriptImport(String)
    /// A placement made a pool file with no clip: the segment has no audio in the time of its take.
    case placedWithNoClip(SegmentName)
    /// A job with a model file of the user failed because of the file (C28). Locate... starts
    /// `request` again with a picked file.
    case transcribeFile(StudioError, TranscribeRequest)
    /// The model download got no data (C27). Choose Model File... starts `request` with a picked
    /// file.
    case transcribeNoData(StudioError, TranscribeRequest)
    /// The errors of one job: the fault that ended it, then the error of each track whose audio did not read, in
    /// the order of the job. The button is that of the first error. After a fault in a job over several tracks,
    /// `kept` tells whether a finished track has new words. Else it is nil, and there are two or more errors.
    case transcribeTracks([StudioError], TranscribeRequest, kept: Bool?)
    /// Replace in Save as Template could not move the old template, named here, to the Trash.
    case templateTrash(String)
    /// Replace in Save as Template found the old template, named here, open in a window or another process.
    case templateOpen(String)
    /// Replace in Save as Template moved the old template, named here, to the Trash, and could not rename the new
    /// one to the name: the path of the new one in its temporary folder.
    case templateNewKept(String, path: String)
    /// Replace in Save as Template saved the new template, named here, and could not move the old one to the Trash
    /// or back to the name: the path of the old one in its temporary folder.
    case templateOldKept(String, path: String)
    /// A paste of a bin item whose file, at this path in `Clips/`, has this fault (C32).
    case binFileFault(String, MediaFault)
    /// Delete on a favorite or a store group, named here (C26). No session Undo covers the store.
    case confirmRemoveFavorite(FavoritePart, name: String)
    /// Record over Selection found no range or no track to record (F07).
    case recordSelection(RecordScopeRefusal)
    /// The session or the selection changed between the press of Record over Selection and the take.
    case recordSelectionChanged

    /// The alert of the errors of one transcription job; nil with no error. `request` has the tracks that
    /// are not done, and `kept` is that of `transcribeTracks`.
    static func transcribe(_ errors: [StudioError], _ request: TranscribeRequest, kept: Bool?) -> WindowAlert? {
        errors.count > 1 || kept != nil
            ? .transcribeTracks(errors, request, kept: kept) : errors.first.map { transcribe($0, request) }
    }

    /// The alert of a failed transcription job of `request`. Only a fault of the model file of the
    /// user gives Locate...: a missing helper, a helper that does not start, and an engine error
    /// are faults of the install or the audio.
    static func transcribe(_ error: StudioError, _ request: TranscribeRequest) -> WindowAlert {
        guard case .transcription(let fault) = error else { return .error(error) }
        switch fault {
        case .modelDownloadNoData: return .transcribeNoData(error, request)
        case .modelChanged, .modelFile(.unreadable), .modelFile(.refused), .modelFile(.helperStopped),
            .modelFile(.changedDuringCheck):
            guard case .file = request.model else { return .error(error) }
            return .transcribeFile(error, request)
        default: return .error(error)
        }
    }

    /// The alert of a refused edit on `session`, the session before the edit: the follow alert for a
    /// follow overlap, else the error alert.
    static func refusing(_ error: StudioError, in session: Session) -> WindowAlert {
        guard case .session(.followOverlap(let clip, _)) = error, let found = session.clip(clip),
            let track = session.track(found.track)
        else { return .error(error) }
        return .followOverlap(
            FollowOverlap(track: track.id, trackName: track.name, start: found.clip.start, rate: session.sampleRate))
    }

    /// The button beside OK that opens the open panel of a model file, else nil.
    var pickButton: L10n? {
        switch self {
        case .transcribeFile: .alertTranscribeLocate
        case .transcribeNoData: .sheetTranscribeChoose
        case .transcribeTracks(let errors, let request, _):
            errors.first.flatMap { WindowAlert.transcribe($0, request).pickButton }
        default: nil
        }
    }
}
