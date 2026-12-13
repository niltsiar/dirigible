import ArgumentParser
import DirigibleCore
import DirigibleMCP

extension TrackCommand {
    struct EQ: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "eq",
            abstract: "Set the EQ of tracks: a high-pass and a low, a mid, and a high band.",
            discussion: """
                The EQ plays after the voice match of each track, in play, export, and the record monitor, and \
                the command changes no audio file. An option that is not given keeps its value. --preset \
                applies first, then the other options, and --preset flat removes the EQ. --bypass plays the \
                tracks with no EQ and keeps the values; --no-bypass plays the EQ again. A gain is from -12.0 \
                to +12.0 dB with at most 1 decimal, and a Q has at most 2 decimals. A line for each track: \
                "<track>: eq high-pass <Hz> Hz, low ..., mid ..., high ..." (or "high-pass off"), with \
                ", bypassed" after it for a bypassed EQ, or "<track>: eq flat". Exit 64 when no track or no \
                option is given, or a value does not parse or is out of range. Exit 1 when a track is unknown. \
                Exit 2 when the package cannot be read or written, is locked, or has a take that is not \
                finalized.
                """)

        @OptionGroup var package: PackageArgument
        @Argument(help: "A track. Give one or more.") var tracks: [String] = []
        @Option(help: "flat, voice, phone, or warm.", transform: parsePreset) var preset: TrackEQ.Preset?
        @Option(help: "off, or the corner in whole Hz, 40 to 400.") var highPass: String?
        @Option(help: "shelf:<Hz>:<dB> or peak:<Hz>:<dB>:<Q>. Hz 60 to 500, Q 0.50 to 0.80.") var low: String?
        @Option(help: "<Hz>:<dB>:<Q>. Hz 250 to 8000, Q 0.50 to 3.00.") var mid: String?
        @Option(help: "shelf:<Hz>:<dB> or peak:<Hz>:<dB>:<Q>. Hz 2000 to 16000, Q 0.50 to 3.00.") var high: String?
        @Flag(inversion: .prefixedNo, exclusivity: .exclusive, help: "Play the tracks with no EQ, and keep the values.")
        var bypass: Bool?

        func work() throws(ValidationError) -> EQWork {
            switch EQWork.parse(
                tracks: tracks, preset: preset, highPass: highPass, low: low, mid: mid, high: high, bypass: bypass)
            {
            case .success(let work): return work
            case .failure(let error): throw ValidationError(error.message)
            }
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

private func parsePreset(_ word: String) throws -> TrackEQ.Preset {
    guard let preset = TrackEQ.Preset(rawValue: word) else { throw ValidationError(EQWork.presetRule) }
    return preset
}
