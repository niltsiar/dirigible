import ArgumentParser
import DirigibleCore
import DirigibleMCP

extension TrackCommand {
    struct NoiseGateCommand: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "gate",
            abstract: "Set the noise gate of tracks: lower the room noise in the pauses.",
            discussion: """
                The noise gate plays after the voice match, the EQ, and the de-ess of each track, with the \
                compressor, in play, export, and the record monitor, and the command changes no audio file. \
                Under the threshold it lowers the track by up to the range. Set the threshold just over the \
                noise between words. An option that is not given keeps its value. --threshold off removes the \
                noise gate and takes no --range. --threshold on a track with no noise gate turns it on at a \
                range of 20 dB, and --range turns it on at -55 dBFS. --bypass plays the tracks with no noise \
                gate and keeps its values; --no-bypass plays the noise gate again. A bypass on a track with no \
                noise gate keeps it off. A line for each track: "<track>: gate <threshold> dBFS, range <range> \
                dB", with ", bypassed" after it for a bypassed noise gate, or "<track>: gate off". Exit 64 \
                when no track or no option is given, the threshold is not off or a whole number from -80 to \
                -20, the range is not a whole number from 1 to 20, or --threshold off comes with --range. Exit \
                1 when a track is unknown. Exit 2 when the package cannot be read or written, is locked, or \
                has a take that is not finalized.
                """)

        @OptionGroup var package: PackageArgument
        @Argument(help: "A track. Give one or more.") var tracks: [String] = []
        @Option(parsing: .unconditional, help: "off, or the threshold in dBFS, a whole number from -80 to -20.")
        var threshold: String?
        @Option(parsing: .unconditional, help: "The largest cut in dB, a whole number from 1 to 20.")
        var range: String?
        @Flag(
            inversion: .prefixedNo, exclusivity: .exclusive,
            help: "Play the tracks with no noise gate, and keep its values.")
        var bypass: Bool?

        func work() throws(ValidationError) -> NoiseGateWork {
            var decibels: Int?
            if let range {
                guard let value = NoiseGateWork.digits(range) else { throw ValidationError(NoiseGateWork.rangeRule) }
                decibels = value
            }
            return try parsedWork(
                NoiseGateWork.parse(tracks: tracks, threshold: threshold, range: decibels, bypass: bypass))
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
