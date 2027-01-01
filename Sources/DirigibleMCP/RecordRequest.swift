import DirigibleAudio
import DirigibleCore
import Foundation

/// A take that an agent asks for (decision 0048). The app shows it in a consent sheet; on
/// package files no tool records.
package struct RecordRequest: Sendable, Equatable {
    /// The time that the user has to answer. It and the take start fit in `AgentBridge.replyLimit`.
    package static let answerLimit = Duration.seconds(20)
    /// The time of a window grant from the click (decision 0050).
    package static let grantLifetime = Duration.seconds(3600)
    /// The take length of all grant takes, and the longest request that can get a grant.
    package static let grantTakeSeconds = 7200.0
    /// The most requests that show a sheet or start a grant take on a window in `askWindow`.
    package static let askLimit = 3
    package static let askWindow = Duration.seconds(60)

    /// The longest take in seconds, 24 h (0041). A take after a click can be this long.
    package static let takeLimit = 86_400.0
    /// A take stops at its length, also while the talk goes on.
    static let lengthRule =
        "For a live talk, ask for a length well past the planned end, for example the plan plus 1 hour: the take "
        + "stops at seconds, and the user ends it earlier with Stop."
    /// A silent app track gives the agent no other sign.
    static let loudnessRule =
        "After a take, run `loudness`: \"none\" for a clip, or a value far below the other tracks (below -50 LUFS), "
        + "means that its track got almost no sound; tell the user."
    static let endRule =
        "Read session_info: the take ended when recording is gone. Then takeWarnings lists what went wrong, for example "
        + "words that are missing."
    /// What a take over a range does, and what the user needs before it.
    static let rangeRule =
        "To record a sentence again, give playhead and until: the new reading replaces the audio of the armed tracks "
        + "between them. First ask the user to put on headphones, because the session plays before the range and after "
        + "it. " + oldReadingRule
    static let oldReadingRule =
        "When the range had audio, reading_list shows the old reading, and reading_use brings it back."
    /// The rate limit in words: "3 requests in 1 minute".
    package static var askText: String {
        "\(askLimit) requests in \(units(askWindow.components.seconds / 60, "minute"))"
    }

    /// `count` and `unit` in English, with an s after a count other than 1: "1 hour", "2 hours".
    package static func units(_ count: Int64, _ unit: String) -> String { "\(count) \(unit)\(count == 1 ? "" : "s")" }

    /// The tracks of the take, in the order of the request. One or more.
    package let armed: [TrackID]
    /// The length of the take, or the range that it replaces (`EditRules.timedTake`).
    package let timed: TimedTake
    /// The start frame, or nil for the playhead of the window.
    package let playhead: Frames?
    /// The pre-roll in seconds, or nil for no pre-roll. The `record` tool gives 1 to 10
    /// (`EditRules.preRollSeconds`, 0 gives nil); the app plays at most the whole seconds before
    /// the start (`playedPreRoll`).
    package let preRoll: Int?

    package init(armed: [TrackID], timed: TimedTake, playhead: Frames?, preRoll: Int? = nil) {
        (self.armed, self.timed, self.playhead, self.preRoll) = (armed, timed, playhead, preRoll)
    }
}

extension EditRules {
    /// The pre-roll of a timed take in whole seconds (decision 0070): 0 to 10. A take with 0 has no
    /// pre-roll.
    package static func preRollSeconds(_ seconds: Int) -> Int? { preRollRange.contains(seconds) ? seconds : nil }

    /// The range of `preRollSeconds`.
    package static let preRollRange = 0...10

    /// The pre-roll of a take over a range when the call gives none: the speaker hears the words
    /// before the range and comes in on time.
    package static let rangePreRoll = 3

    /// The take of `seconds`, or the one over the range from `playhead` to `until`. A range names both ends, so a call
    /// that forgets its start replaces no audio.
    package static func timedTake(seconds: Double?, until: Int?, playhead: Int?) throws(ToolError) -> TimedTake {
        switch (seconds, until) {
        case (nil, nil):
            throw ToolError("Give seconds, the length of the take, or until, the end of the range to replace.")
        case (_?, _?): throw ToolError("A take with until stops at the end of its range: leave out seconds.")
        case (let seconds?, nil):
            guard seconds > 0, seconds <= RecordRequest.takeLimit else {
                throw ToolError("The seconds must be more than 0 and 86400 (24 h) or less.")
            }
            return .open(.seconds(seconds))
        case (nil, let until?):
            guard let playhead else {
                throw ToolError("A range needs its two ends: give playhead, its start, with until, its end.")
            }
            guard until > playhead, until <= Frames.limit.count else {
                throw ToolError("The end of the range (until) must be after the playhead, and 2^40 or less.")
            }
            return .fixed(until: Frames(until))
        }
    }

    /// Why no take can have the range of `timed`, or nil. Its length needs the sample rate, so `timedTake` cannot know it.
    package static func rangeFault(_ timed: TimedTake, from playhead: Frames, sampleRate: Int) -> String? {
        let isTooLong = timed.length(from: playhead, sampleRate: sampleRate) > .seconds(RecordRequest.takeLimit)
        return isTooLong ? "The range is too long: a take is 24 h or less." : nil
    }
}

/// The window grant after a take start (decision 0050): its end on the wall clock, the take
/// length that it has left, and true when the take started with no sheet. `end` is nil for a grant that
/// ended during the start.
package struct GrantNote: Equatable, Sendable {
    /// Seconds since the reference date. With a `Date?` here, the async call that returns the answer aborts
    /// (Swift 6.2.4, debug build).
    private let end: TimeInterval?
    package let secondsLeft: Double
    package let noSheet: Bool

    package init(end: Date?, secondsLeft: Double, noSheet: Bool) {
        (self.end, self.secondsLeft, self.noSheet) = (end?.timeIntervalSinceReferenceDate, secondsLeft, noSheet)
    }

    /// The text of the grant in a reply. The time is HH:MM in the time zone of the Mac.
    var text: String {
        guard let end else { return "the window grant ended during the start, so the next take needs a Record click." }
        let format = DateFormatter()
        (format.locale, format.dateFormat) = (Locale(identifier: "en_US_POSIX"), "HH:mm")
        let time = format.string(from: Date(timeIntervalSinceReferenceDate: end))
        return "a window grant of the user covers this connection until \(time), the window "
            + "close, or a new connection, with \(Int(secondsLeft / 60)) min of takes left. A cancel of a call or a "
            + "new agent session makes a new connection."
    }
}

/// The end of one record request in the app (decision 0048). `reply` gives its English text.
package enum RecordAnswer: Equatable, Sendable {
    /// Take `take` started on the tracks with these names, with `preRoll` seconds of pre-roll or
    /// none, after a click or under a window grant (`grant`, decision 0050).
    case started(take: Int, tracks: [String], seconds: Double, preRoll: Int? = nil, grant: GrantNote? = nil)
    case declined
    /// The request ended after `RecordRequest.answerLimit` with no answer.
    case noAnswer
    /// The call ended before an answer: its bridge closed, or the server stopped.
    case ended
    /// The call of a grant take ended during the start, so the window stopped the take (decision 0050).
    case endedTake(take: Int)
    /// The window closed, or the user began a close and cancelled it, before the take started. A Quit gives
    /// `.busy(.quit)`.
    case closed
    case minimized
    case busy(AgentBusy)
    /// The request or the start was refused with this error, as `dirigible record` refuses it.
    case refused(StudioError)
    /// No take can have the range of the request (`EditRules.rangeFault`).
    case badRange(String)
    /// After the ask, a request track got another route or audio that the take would replace, or the grant ended.
    case grantChanged
    /// The disk of the package has room for `minutes` of a take on the request tracks, less than
    /// the length (decision 0050).
    case noRoom(minutes: Int)
    /// The window got `RecordRequest.askLimit` requests in the last `askWindow` (decision 0050).
    case tooMany

    package func reply(package: String, overRange: Bool = false) -> AgentReply {
        let text: String
        switch self {
        case .started(let take, let tracks, let seconds, let preRoll, let grant):
            let length = seconds.rounded() == seconds ? "\(Int(seconds))" : "\(seconds)"
            let start =
                "Take \(take) records on \(tracks.joined(separator: ", ")) for \(length) s"
                + (preRoll.map { " after a \($0) s pre-roll" } ?? "")
            let lead =
                switch grant {
                case nil: start + ". "
                case let grant? where grant.noSheet: start + " with no sheet: " + grant.text + " "
                case let grant?: start + ". A" + grant.text.dropFirst() + " "
                }
            return .result(
                text: lead + "The user can stop it earlier. " + RecordRequest.endRule
                    + (overRange ? " " + RecordRequest.oldReadingRule : ""),
                isError: false)
        case .declined: text = "The user did not record."
        case .noAnswer:
            text =
                "The user did not answer in \(RecordRequest.answerLimit.components.seconds) s. Ask the user to look at "
                + "the Dirigible window, then try again."
        case .ended: text = "The request ended before the take started: the agent server stopped. Nothing records."
        case .endedTake(let take):
            text =
                "The request ended during the start of take \(take), so Dirigible stopped the take. The session keeps "
                + "what it recorded."
        case .closed: text = "A close of the window of \(package) ended the request before the take started."
        case .minimized: text = "The window of \(package) is minimized. Ask the user to show it, then try again."
        case .busy(let busy): text = busy.message(package: package)
        // The app asked for the access, so the CLI text that names the terminal is wrong here.
        case .refused(.microphoneAccess):
            text =
                "Dirigible has no microphone access. Ask the user to allow Dirigible in System Settings > "
                + "Privacy & Security > Microphone, then ask again."
        case .refused(let error): text = error.message(package: package)
        case .badRange(let fault): text = fault
        case .grantChanged:
            text =
                "A track route changed, a track got audio that the take would replace, or the window grant ended, before "
                + "the take started. Ask again: the sheet shows."
        case .noRoom(let minutes):
            text = "\(package) has room for \(minutes) min of a take on these tracks. Free disk space, then try again."
        case .tooMany:
            text = "Too many record requests: a window takes \(RecordRequest.askText) at most. Wait, then ask again."
        }
        return .result(text: text, isError: true)
    }
}

/// The refusal of `record` on package files: only the app can ask the user.
func recordOnFilesMessage(_ package: String) -> String {
    "To record, open \(package) in Dirigible and turn on Let agents edit open sessions in Settings. "
        + "A take needs the consent of the user in the app."
}

extension Kind where T == Double {
    /// A JSON number, not a boolean.
    static let number = Kind(schema: ["type": "number"], expected: "a number") { value in
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }
}

private let seconds = Param<Double?>.optional(
    "seconds",
    "The length of the take in seconds, 86400 (24 h) or less. Give it or until. " + RecordRequest.lengthRule, .number)
private let arm = Param.required("arm", "The track IDs to record.", .strings(minItems: 1))
private let playhead = Param<Int?>.optional(
    "playhead",
    "The timeline frame of the take start. The default is the playhead of the window. "
        + "A take with until needs it.",
    .integer(minimum: 0))
private let until = Param<Int?>.optional(
    "until",
    "The timeline frame where the range ends that the take replaces: the frame after the last word of the sentence to "
        + "record again. The range starts at playhead. The audio after until does not move. Give no seconds: the take "
        + "stops \(Int(TimedTake.tail / .seconds(1))) s after until.",
    .integer(minimum: 1))
private let preRoll = Param<Int?>.optional(
    "pre_roll",
    "The seconds of pre-roll, 0 to 10: the session plays from that time before the playhead, and the take starts "
        + "at the playhead. seconds counts from the playhead. The default is \(EditRules.rangePreRoll) with until, else 0, no pre-roll.",
    // The schema gives the range, and the work refuses a value out of it with the text of `dirigible record`.
    Kind(
        schema: [
            "type": "integer", "minimum": EditRules.preRollRange.lowerBound,
            "maximum": EditRules.preRollRange.upperBound,
        ], expected: "an integer", parse: exactInteger))

let recordTools = [
    Tool(
        "record",
        "Ask the user to record a take. Dirigible shows a consent sheet on the window of the package, and the take "
            + "starts only when the user clicks Record. The call waits \(Int(RecordRequest.answerLimit.components.seconds)) s "
            + "or less for the answer, and gives the take number when the take starts. The take stops at its length, "
            + "or earlier when the user clicks Stop. " + RecordRequest.endRule + " "
            + RecordRequest.lengthRule + " " + RecordRequest.loudnessRule + " " + RecordRequest.rangeRule + " The "
            + "package must be open in Dirigible, with Let agents edit open sessions on. No tool records on package files. "
            + "A window grant: when the user turns on Don't ask again until I close this window and clicks Record, later "
            + "record calls of the same connection on the same tracks start with no sheet. A grant ends "
            + "\(RecordRequest.units(RecordRequest.grantLifetime.components.seconds / 3600, "hour")) after the click, "
            + "after \(RecordRequest.units(Int64(RecordRequest.grantTakeSeconds / 3600), "hour")) of takes with no "
            + "sheet (the take of the click does not count), at the window close, or at a new connection (a cancel of "
            + "a call or a new agent session). An app track, a record-over, and a length over the grant left always "
            + "show the sheet. A take after a click can be up to "
            + "\(RecordRequest.units(Int64(RecordRequest.takeLimit / 3600), "hour")) long. A window takes "
            + "\(RecordRequest.askText) at most.",
        [seconds, arm, playhead, until, preRoll], saves: false, batch: .alone
    ) { a throws(ToolError) in
        // Each argument is read first, so a wrong type has its own error.
        let (length, armed, start) = (try a[seconds], try a[arm], try a[playhead])
        let (end, given) = (try a[until], try a[preRoll])
        let timed = try EditRules.timedTake(seconds: length, until: end, playhead: start)
        guard let lead = EditRules.preRollSeconds(given ?? (end == nil ? 0 : EditRules.rangePreRoll)) else {
            throw ToolError("The pre-roll must be 0 to 10 s.")
        }
        return .record(
            RecordRequest(
                armed: armed.map { TrackID($0) }, timed: timed, playhead: start.map { Frames($0) },
                preRoll: lead > 0 ? lead : nil))
    }.hinted(.records)
]
