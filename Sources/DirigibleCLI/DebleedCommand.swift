import ArgumentParser
import DirigibleAudio
import DirigibleCore
import DirigibleMCP
import Foundation

extension ClipCommand {
    struct ReduceBleed: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "debleed",
            abstract: "Reduce the bleed of a call in mic clips and write one line for each clip.",
            discussion: """
                The mic of a recording can hear the speakers, so the voice of the call is in the mic track. \
                The command takes the call from the reference track, finds its lag, and subtracts it from the \
                mic. \(ClipRenderWork.callStays) For each run of clips of one file, it makes a new 24-bit WAV in Clips/, with a 10 s \
                handle on each side, and moves the clips onto it. The source file stays. The clips must be on \
                one track, and they must come from a take that recorded the reference at the same time. A \
                line has the clip and its new file, with a tab between them. The last line gives the counts \
                of the clips, for example "Reduced bleed in 2 clips. 1 clip had no guest speech." A clip with \
                no guest speech keeps its file. When the command keeps each clip, the counts line is the one \
                line, for example "Reduced bleed in 0 clips. 1 clip had no guest speech." A clip that this version reduced renders again from its \
                source; the same values print "Nothing to change." and write nothing.

                --reference is the track that holds the call. With no --reference, it is the one app track \
                of the session that holds none of the clips. A device track as the reference prints this \
                line on stderr: "\(ClipRenderWork.deviceCaption)" \
                --strength is a whole number from 0 to 20; the default is 10. \(ClipRenderWork.strengthMeaning) \
                A high value can cut your voice when both people talk.

                Exit 64 when --strength is outside its range. Exit 1 when a clip is unknown or has no take \
                time, the clips are on two or more tracks, the reference is missing, is the track of a clip, \
                has no recording of the take, holds only the recording of the microphone of a clip, or leads \
                the mic, the mic holds no bleed of the reference, or the clocks of the two drift apart too much. Exit 2 when the package cannot be read or \
                written, is locked, has a take that is not finalized, has a source WAV that is missing, \
                unreadable, or too short, has too little free disk space, or the render fails. Control-C leaves the package as it was and exits 130.
                """)

        @OptionGroup var package: PackageArgument
        @Argument(help: "A clip. Give one or more, on one track.")
        var clips: [String] = []
        @Option(
            help: ArgumentHelp("The track that holds the call. The default is the one app track.", valueName: "track"))
        var reference: String?
        @Option(
            parsing: .unconditional,
            help: ArgumentHelp(
                "The largest extra cut of the call in dB after the subtraction, 0 to 20. The default is 10.",
                valueName: "db"))
        var strength: String?

        func validate() throws {
            guard !clips.isEmpty else { throw ValidationError("Give one or more clips.") }
            _ = try request()
        }

        /// The request of the options. A Strength outside `Debleed.strengths`, and a text that is not a
        /// whole number, exit 64.
        private func request() throws -> ClipRenderRequest {
            let value = strength.map { Int($0) } ?? ClipRenderWork.standardStrength
            guard let value,
                let request = ClipRenderWork.debleedRequest(reference: reference.map { TrackID($0) }, strength: value)
            else { throw ValidationError("A strength is \(ClipRenderWork.strengthExpected).") }
            return request
        }

        func run() throws {
            try runClipRender(ClipRenderWork(clips: clips.map { ClipID($0) }, request: try request()), in: package)
        }
    }
}
