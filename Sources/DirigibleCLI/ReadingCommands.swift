import ArgumentParser
import DirigibleMCP

struct ReadingCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "reading", abstract: "List, use, and remove the readings of a part that was recorded again.",
        discussion: """
            \(ReadingWork.words) The use and the removal change session.xml, and a command has no undo. Exit 1, \
            with no change, for an unknown passage or reading, or for an edit that the session refuses.
            """,
        subcommands: [List.self, Use.self, Remove.self])

    struct Choice: ParsableArguments {
        @OptionGroup var package: PackageArgument
        @Argument(help: "The passage ID. reading list gives it.") var passage: String
        @Argument(help: "The number of the reading.") var number: Int
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "List the passages and their readings.",
            discussion: """
                \(ReadingWork.words) One line passage <id> track <id> from <frame> to <frame> for each passage, \
                then one line reading <number> length <frames> for each of its readings, with plays at the end for \
                the one that plays. A passage with clips on two tracks has track, from, and to for each one. \
                "No readings." when the session has none.
                """)
        @OptionGroup var package: PackageArgument

        func run() throws { print(ReadingWork.list(try readPackage(package))) }
    }

    struct Use: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Play another reading of a passage.",
            discussion: """
                \(ReadingWork.words) The command changes session.xml and has no undo. The session keeps the reading \
                that played, with the edits on it, so the same command with its number goes back.

                When the two readings have other lengths, the later audio of all tracks moves by the difference. A \
                clip of another track at the time of the passage, or a marker that would move, refuses that (exit \
                1), and so does a take with a part that is not on the timeline (exit 3). With --keep-time, no other \
                audio and no marker moves.

                The command writes which reading plays, how far the later audio moved, and how many milliseconds of \
                the reading another clip covers.
                """)
        @OptionGroup var choice: Choice
        @Flag(
            help: """
                Move no other audio: the reading plays up to the next clip of its track, and a shorter reading leaves \
                silence. To go back after such a use, give --keep-time again.
                """)
        var keepTime = false

        func run() throws {
            let (passage, number) = (choice.passage, choice.number)
            let lines = try editPackage(
                choice.package, ripple: ReadingWork.moves(number, of: passage, keepingTime: keepTime),
                touchesClips: false, ReadingWork.use(number, of: passage, keepingTime: keepTime))
            for line in lines { print(line) }
        }
    }

    struct Remove: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Remove a reading that does not play.",
            discussion: """
                \(ReadingWork.words) The command changes session.xml and has no undo. The audio file of the reading \
                stays in the package: dirigible file prune moves it to the Trash when no clip, reading, or backup \
                uses it. With only the reading that plays left, the passage goes too, and its clips stay.
                """)
        @OptionGroup var choice: Choice

        func run() throws {
            _ = try editPackage(
                choice.package, ripple: false, touchesClips: false,
                ReadingWork.remove(choice.number, of: choice.passage))
        }
    }
}
