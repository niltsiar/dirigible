/// The width gates of a header row: the header width from which a row shows a part. Measure them again
/// with a width sweep when a control of the row changes. The `FX` button has no gate: each row shows it
/// at each width.
extension TrackHeaders {
    /// The header widths from which a row shows M and S, on one line and on two lines (decision
    /// 0039): the narrowest widths where every view of a row with a full live state stays inside
    /// the row (`HeaderRowTests.muteAndSoloShowOnlyWhereTheyFit`). Under them the route and the state
    /// keep their room; Shift-M and Shift-S still act.
    static let muteSoloWidth = 328.0
    static let muteSoloTwoLineWidth = 230.0
    /// The header widths from which a row shows the Monitor box, on one line and on two lines:
    /// measured as the M and S widths, with M and S hidden. Under them a row shows R only, and
    /// Track > Monitor Track still acts.
    static let monitorWidth = 284.0
    static let monitorTwoLineWidth = 186.0
    /// The header width from which a one-line row shows the short-term text: under it the text
    /// pushes the dropped-frames symbol out of the row. The guide and `loudness.take.tip` give it.
    static let compactLoudnessWidth = 262.0
    /// The header width from which a two-line row shows the volume fader (F94): the narrowest
    /// width where the route menu keeps `faderRouteWidth` and every view stays inside the row
    /// (`HeaderRowTests.theFaderShowsOnlyWhereItFits`). Under it Track > Raise Track Volume and
    /// the other volume items still act. A one-line row has no fader.
    static let faderTwoLineWidth = 252.0
    static let faderRouteWidth = 80.0
    /// The header width from which a two-line row with a live state (a take or a monitor) shows
    /// the fader after the meter: the narrowest width where every view of a row with a full live
    /// state stays inside the row (`HeaderRowTests.aLiveRowShowsTheFaderFromItsGate`). Under it the
    /// row keeps the meter and the state, and Track > Raise Track Volume still acts.
    static let faderLiveWidth = 336.0
    /// The header width from which a one-line row shows the follow glyph: the narrowest width where a
    /// row with a role, the glyph, `FX`, and a live state stays inside the row (`HeaderRowTests`, the
    /// sweep `theFollowGlyphWithAMatchFitsFromTheGateOnAOneLineRow`).
    static let followMatchWidth = 195.0
    /// The header width from which a one-line row shows the pan dial: the narrowest width where the
    /// same row stays inside the row with the dial. A two-line row shows the dial at each width.
    /// Under the gate Center Pan of the header menu still acts.
    static let panWidth = 221.0
    /// The header widths from which a row shows the layout text, on one line and on two lines: the
    /// narrowest widths with room for the widest text of the languages, on one line next to the parts
    /// of the pan gate, and on two lines next to a name of 60 pt. So the text hides before the dial
    /// (`HeaderRowTests.theLayoutTextHidesBeforeThePanDial`).
    static let layoutWidth = 270.0
    static let layoutTwoLineWidth = 268.0

    /// The boxes of a row of `width`: M and S from their gate, Monitor from its gate.
    static func boxes(width: Double, twoLines: Bool) -> HeaderBoxes {
        if width >= (twoLines ? muteSoloTwoLineWidth : muteSoloWidth) { return .all }
        return width >= (twoLines ? monitorTwoLineWidth : monitorWidth) ? .armMonitor : .arm
    }
}

/// The gates of the parts that a sweep measures. Only a test changes a value: it shows a part under
/// its gate, or hides it.
@MainActor struct HeaderGates {
    var follow = TrackHeaders.followMatchWidth
    var pan = TrackHeaders.panWidth
    var layout = TrackHeaders.layoutWidth
    var layoutTwoLines = TrackHeaders.layoutTwoLineWidth
}
