import DirigibleAudio
import DirigibleCore
import Foundation

/// The end of a tag write that changed no file, with its text. Each case has its own exit code.
package enum EpisodeTagFailure: Error, Hashable, Sendable {
    /// A path that the command does not take.
    case usage(String)
    /// The episode or the file does not fit.
    case refused(String)
    /// A file of the package, the MP3, or a disk failed.
    case fault(String)
    case cancelled

    var message: String {
        switch self {
        case .usage(let text), .refused(let text), .fault(let text): text
        case .cancelled: cancelledMessage
        }
    }
}

/// The work of `dirigible episode tag` or an `episode_tag` call after its arguments are checked. It is the
/// one owner of the checks and the texts (decisions 0011 and 0041). On the files it runs `writeTags`; in
/// the app, `Studio.writeTags`.
package struct EpisodeTagWork: Sendable {
    /// The MP3 as the caller gave it: the texts name this path.
    private let path: String
    /// The values for this file only: the session keeps its own.
    private let title: EpisodeLine?
    private let number: EpisodeNumber?
    /// How the texts name an option.
    private let spelling: OptionSpelling

    package init(path: String, title: String?, trackNumber: Int?, spelling: OptionSpelling = .tool)
        throws(ToolError)
    {
        (self.path, self.spelling) = (path, spelling)
        do throws(EpisodeFieldError) {
            self.title = try title.flatMap { text throws(EpisodeFieldError) in try EpisodeLine(text) }
            number = try trackNumber.map { value throws(EpisodeFieldError) in try EpisodeNumber(value) }
        } catch {
            throw ToolError(error.message)
        }
        guard title == nil || self.title != nil else { throw ToolError("\(spelling("title")) must not be empty.") }
    }

    /// The MP3 itself: `path` with each link resolved, one time. The later steps use only this URL, so a
    /// link that changes does not move the write.
    func target() throws(EpisodeTagFailure) -> URL {
        guard let real = realpath(path, nil) else { throw failure(.file(errno: errno)) }
        defer { free(real) }
        let url = URL(filePath: String(cString: real))
        do throws(ToolError) { try ExportText.checkOutsidePackages(url) } catch { throw .usage(error.message) }
        return url
    }

    /// The episode for this file.
    func episode(of session: Episode) -> Episode {
        var episode = session
        if let title { episode.title = title }
        if let number { episode.number = number }
        return episode
    }

    /// Writes the tags on the files. The lines are the warnings.
    package func run(_ session: Session, package: URL, isCancelled: () -> Bool) throws(EpisodeTagFailure) -> [String] {
        let (url, episode) = (try target(), episode(of: session.episode))
        do throws(TagWriteError) {
            let report = try writeTags(
                episode, toMP3: url, package: { () throws(SessionFileError) -> URL in package },
                isCancelled: isCancelled)
            return lines(of: report, episode)
        } catch {
            throw failure(error)
        }
    }

    /// The job of a tool call on the files. It reads with no lock, as the command.
    func run(_ package: URL, path: String, control: CallControl) throws(ToolError) -> String {
        let session: Session
        do throws(SessionFileError) { session = try Session(contentsOf: package) } catch {
            throw ToolError(error.message(package: path))
        }
        do throws(EpisodeTagFailure) {
            return Self.text(of: try run(session, package: package, isCancelled: control.isCancelled))
        } catch {
            throw ToolError(error.message)
        }
    }

    /// The text of a tool: the warning lines, or "OK".
    static func text(of lines: [String]) -> String { lines.isEmpty ? "OK" : lines.joined(separator: "\n") }

    /// One line for each title and each track number of the file that the episode replaced, when the call did
    /// not give that value, then one for each tag at the end of the file.
    func lines(of report: TagWriteReport, _ episode: Episode) -> [String] {
        var lines: [String] = []
        if title == nil, let new = episode.title?.text {
            lines += report.replacedTitles.map { replacedLine("title", $0, new, option: "title") }
        }
        if number == nil, let new = episode.number?.description {
            lines += report.replacedNumbers.map { replacedLine("track number", $0, new, option: "track_number") }
        }
        let tags: [(EndTag, String)] = [(.id3v1, "an ID3v1 tag"), (.ape, "an APE tag")]
        for (tag, name) in tags where report.endTags.contains(tag) {
            lines.append(
                "Warning: \(path) also has \(name) at its end, with its old values. Dirigible did not change it.")
        }
        return lines
    }

    /// `old` is nil for a value that is not readable.
    private func replacedLine(_ name: String, _ old: String?, _ new: String, option: String) -> String {
        guard let old else {
            return "Warning: \(path) had a \(name) that Dirigible could not read. It is now \"\(new)\"."
        }
        let again = spelling == .cli ? "run the command again" : "call the tool again"
        return "Warning: the \(name) of \(path) was \"\(Self.oneLine(old))\" and is now \"\(new)\". To set another "
            + "\(name), \(again) with \(spelling(option))."
    }

    /// `text` of a file on one line: a control character and a line end become a space.
    private static func oneLine(_ text: String) -> String {
        var line = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: line.append(" ")
            default: line.append(scalar)
            }
        }
        return String(line)
    }

    /// The failure of a tag write. The switch has no `default`, so a new error case does not compile until
    /// it has a text.
    func failure(_ error: TagWriteError) -> EpisodeTagFailure {
        switch error {
        case .noFields:
            .refused(
                "The episode has no fields to write. "
                    + (spelling == .cli
                        ? "Set them with `dirigible episode set`, or give --title."
                        : "Set them with episode_set, or give title."))
        case .notMP3: .refused("\(path) is not an MP3 file.")
        case .versionNotSupported(let version):
            .refused("\(path) has an ID3v2.\(version) tag. Dirigible reads versions 2.3 and 2.4.")
        case .damagedTag: .refused("The ID3 tag of \(path) is damaged. The file did not change.")
        case .tagTooLarge: exportFault(.tagTooLarge)
        case .artworkMissing(let file): exportFault(.artworkMissing(file))
        case .packageUnavailable: exportFault(.packageUnavailable)
        case .notDownloaded: .fault("\(path) is not on this Mac. Download the file first.")
        case .changed:
            .fault(
                "\(path) changed during the write, so it did not get the tags. "
                    + (spelling == .cli ? "Run the command again." : "Call the tool again."))
        case .cancelled: .cancelled
        case .file(let code): .fault("cannot write \(path): \(String(cString: strerror(code))).")
        }
    }

    /// The fault that an export gives too, with its text.
    private func exportFault(_ error: ExportError) -> EpisodeTagFailure {
        .fault(
            ExportText.failureMessage(error, out: path, noun: "MP3 file", spelling: spelling) ?? cancelledMessage)
    }
}
