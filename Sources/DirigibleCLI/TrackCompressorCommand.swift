import ArgumentParser
import DirigibleCore
import DirigibleMCP

extension TrackCommand {
    struct Compressor: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "compressor",
            abstract: "Set the one-dial compressor of tracks.",
            discussion: """
                The compressor plays after the voice match, the EQ, and the de-ess of each track, as one gain \
                with the noise gate, in play, export, and the record monitor. The command changes no audio \
                file. An option that is not given keeps its value. --amount off removes the compressor. \
                --bypass plays the tracks with no compressor and keeps the amount; --no-bypass plays the \
                compressor again. A bypass on a track with no compressor keeps it off. A line for each track: \
                "<track>: compressor <amount>", with ", bypassed" after it for a bypassed compressor, or \
                "<track>: compressor off". Exit 64 when no track or no option is given, or the amount is not \
                off or a whole number from 1 to 100. Exit 1 when a track is unknown. Exit 2 when the package \
                cannot be read or written, is locked, or has a take that is not finalized.
                """)

        @OptionGroup var package: PackageArgument
        @Argument(help: "A track. Give one or more.") var tracks: [String] = []
        @Option(help: "off, or a whole number from 1 to 100.") var amount: String?
        @Flag(
            inversion: .prefixedNo, exclusivity: .exclusive,
            help: "Play the tracks with no compressor, and keep the amount.")
        var bypass: Bool?

        func work() throws(ValidationError) -> CompressorWork {
            try parsedWork(CompressorWork.parse(tracks: tracks, amount: amount, bypass: bypass))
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
