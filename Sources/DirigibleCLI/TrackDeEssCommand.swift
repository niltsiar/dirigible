import ArgumentParser
import DirigibleCore
import DirigibleMCP

extension TrackCommand {
    struct DeEssCommand: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "deess",
            abstract: "Soften harsh \"s\" sounds of tracks.",
            discussion: """
                The de-ess plays after the voice match and the EQ of each track and before the compressor, in \
                play, export, and the record monitor, and the command changes no audio file. An option that is \
                not given keeps its value. --cut off removes the de-ess and takes no --hz. --hz on a track \
                with no de-ess turns it on at 10 dB. --bypass plays the tracks with no de-ess and keeps its \
                values; --no-bypass plays the de-ess again. A bypass on a track with no de-ess keeps it off. \
                A line for each track: "<track>: deess <cut> dB at <hz> Hz", with ", bypassed" after it for a \
                bypassed de-ess, or "<track>: deess off". Exit 64 when no track or no option is given, the \
                cut is not off or a whole number from 1 to 40, the frequency is not a whole number from 2000 \
                to 16000, or --cut off comes with --hz. Exit 1 when a track is unknown, or when the frequency \
                is at or over 0.45 times the session rate and the command sets it or leaves the de-ess on: \
                the mix plays no such de-ess. Exit 2 when the package cannot be read or written, is locked, \
                or has a take that is not finalized.
                """)

        @OptionGroup var package: PackageArgument
        @Argument(help: "A track. Give one or more.") var tracks: [String] = []
        @Option(parsing: .unconditional, help: "off, or the largest cut in dB, a whole number from 1 to 40.")
        var cut: String?
        @Option(
            parsing: .unconditional, help: "The frequency of the de-ess in Hz, a whole number from 2000 to 16000.")
        var hz: String?
        @Flag(
            inversion: .prefixedNo, exclusivity: .exclusive,
            help: "Play the tracks with no de-ess, and keep its values.")
        var bypass: Bool?

        func work() throws(ValidationError) -> DeEssWork {
            var hertz: Int?
            if let hz {
                guard let value = DeEssWork.digits(hz) else { throw ValidationError(DeEssWork.hertzRule) }
                hertz = value
            }
            return try parsedWork(DeEssWork.parse(tracks: tracks, cut: cut, hertz: hertz, bypass: bypass))
        }

        func validate() throws { _ = try work() }

        func run() throws {
            let work = try work()
            let lines = try editPackage(package, ripple: false, touchesClips: false) { session throws(SessionError) in
                try work.edit(&session)
            }
            for line in lines { print(line) }
        }
    }
}
