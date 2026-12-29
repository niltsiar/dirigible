import ArgumentParser
import DirigibleAudio
import DirigibleCore
import DirigibleMCP
import Foundation

/// `dirigible transcribe` (decision 0065): whisper.cpp on the clips of one track or of each track, with the
/// model of the model folder or a model file of the user (D8). The tool `transcribe` gives the same lines.
struct TranscribeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "transcribe",
        abstract: "Transcribe the clips of one track or of all tracks with whisper.cpp on this Mac, and add the "
            + "words as transcripts.",
        discussion: """
            The output is the output of transcript import: the transcript ID, the count of words, and on stderr \
            a line for each kind of skipped word. With no kept word, stdout holds only "Imported 0 words." and \
            the package does not change. With no --track, the command transcribes each track in order, and each \
            line starts with the track ID. It saves each track before the next one, so Ctrl-C keeps the finished \
            tracks. A line on stderr names each track that it skips: a track that is muted or not soloed, a \
            track with no clip, and, with no --replace, a track that has words. When an audio file cannot be \
            read, the other tracks run, and the exit status is 1. \
            The model comes from the model folder: DIRIGIBLE_MODELS_FOLDER, else \
            ~/Library/Application Support/Dirigible/Models. The command downloads nothing: the app downloads \
            the model on first use. With no app bundle, the model folder must also hold the VAD model \
            ggml-silero-v6.2.0.bin. --model-file gives a ggml whisper model file in place of --model: the \
            command checks it first in a helper process, dirigible model check, and the last stderr line \
            of each track gives its SHA-256. Exit 64 for an unknown language or model, for --model with \
            --model-file, for --replace with --track, or for --name with no --track. \
            Exit 1 when the model file is missing, does not match its checksum, or fails its check, the track \
            is unknown, or the engine or an audio read fails. Exit 2 when the package cannot be read or \
            written, is locked, or has a take that is not finalized.
            """)

    @OptionGroup var package: PackageArgument
    @Option(help: "The track whose clips to transcribe. With no --track, the command transcribes all tracks.")
    var track: String?
    @Flag(
        help: "With no --track, also transcribe the tracks that have words. The new words replace the old words.")
    var replace = false
    @Option(help: "auto, or a whisper language code, for example es.") var language = "auto"
    @Option(
        help: ArgumentHelp(
            "The model: base, small-q5_1 (more accurate and slower), or large-v3-turbo-q5_0 (most accurate and "
                + "slowest). The default is small-q5_1 for the language es, and base for each other language and "
                + "for auto.")
    )
    var model: String?
    @Option(help: ArgumentHelp("A ggml whisper model file, in place of --model.", valueName: "path"))
    var modelFile: String?
    @Option(help: "The transcript name, with --track. The default is the track name.") var name: String?

    func validate() throws { _ = try work() }

    func run() throws {
        let work = try work()
        let journal = FaultJournal()
        defer { journal.quit() }
        var hasFailed = false
        do throws(EditFailure<TranscribeFailure>) {
            try work.run(package.url, log: journal.log) { track, result in
                let output = work.output(track, result)
                if !output.stdout.isEmpty { print(output.stdout.joined(separator: "\n")) }
                // A pipe gets no line before a flush, and a job can run for hours.
                fflush(stdout)
                warn(output.stderr)
                if case .failed = result { hasFailed = true }
            }
        } catch {
            throw editExit(error, package: package.path, refused: failure)
        }
        if hasFailed { throw ExitCode(editRefused) }
    }

    func work() throws(ValidationError) -> TranscribeWork {
        do throws(ToolError) {
            return try TranscribeWork(
                track: track, replace: replace, language: language, model: model, modelFile: modelFile, name: name,
                spelling: .cli)
        } catch {
            throw ValidationError(error.message)
        }
    }

    /// Each refusal exits 1. The command has no cancel, so `.cancelled` does not come here.
    func failure(_ error: TranscribeFailure) -> ExitCode { fail(error.message, code: editRefused) }
}
