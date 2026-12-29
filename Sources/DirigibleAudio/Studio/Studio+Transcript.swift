import DirigibleCore
import Foundation

extension Studio {
    /// The file of transcript `number` of `session` in `form` (decision 0061), or of all of them with nil: the text of
    /// `dirigible transcript export` with the same choices, written atomically to `url` off the main actor. The caller
    /// confirmed the replace of an item at `url`. It returns the count of subtitles left out because they have no
    /// length.
    @concurrent public nonisolated func exportTranscript(
        _ session: Session, transcript number: Int?, as form: TranscriptForm, speakers: Bool?, to url: URL
    ) async throws(TranscriptExportError) -> Int {
        let file: (text: String, left: Int)
        do { file = try session.transcriptFile(ofTranscript: number, as: form, speakers: speakers) } catch {
            throw .cues(error)
        }
        do { try Data(file.text.utf8).write(to: url, options: .atomic) } catch {
            throw .write(ExportError(writing: error))
        }
        return file.left
    }
}

/// Why `Studio.exportTranscript` wrote no file.
public enum TranscriptExportError: Error, Hashable, Sendable {
    /// The transcript gives no cue.
    case cues(SubtitleError)
    /// The atomic write failed: the old file, or no file, stays.
    case write(ExportError)
}
