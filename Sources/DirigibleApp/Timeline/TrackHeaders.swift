import DirigibleAudio
import DirigibleCore
import SwiftUI

/// The track headers: row n is the header of lane n, with the lane height.
struct TrackHeaders: View {
    let model: SessionWindow
    /// Weak: a header host that outlives its window keeps no studio, and so no package lock.
    weak var studio: Studio?
    let laneHeight: Double
    /// The tracks that `Selection.headerTracks` gives, not the selection: a range drag over the
    /// same tracks gives an equal input, so it runs no row body (ui-polish C16).
    let selected: [TrackID]
    var gates = HeaderGates()

    var body: some View {
        let _ = model.countHeaderRun(row: false)
        // The layout of a row comes from the header width and the lane height only, never from
        // the text: a typed name that picks another layout rebuilds its field (code gate 1).
        let taking = studio?.transport.liveTake != nil
        let archived = studio?.isArchived == true
        let matching = model.matchingTracks
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(studio?.session.tracks ?? []) { track in
                    TrackRow(
                        model: model, studio: studio, track: track, selected: selected.contains(track.id),
                        secondLine: laneHeight >= 56, tall: laneHeight >= 80, taking: taking, archived: archived,
                        showsLayout: geometry.size.width >= (laneHeight >= 56 ? gates.layoutTwoLines : gates.layout),
                        boxes: Self.boxes(width: geometry.size.width, twoLines: laneHeight >= 56),
                        showsCompactLoudness: geometry.size.width >= Self.compactLoudnessWidth,
                        showsFader: laneHeight >= 56 && geometry.size.width >= Self.faderTwoLineWidth,
                        showsFaderLive: laneHeight >= 56 && geometry.size.width >= Self.faderLiveWidth,
                        showsFollowWithMatch: laneHeight >= 56 || geometry.size.width >= gates.follow,
                        showsPan: laneHeight >= 56 || geometry.size.width >= gates.pan,
                        learning: matching.contains(track.id)
                    )
                    .frame(height: laneHeight, alignment: .leading).clipped()
                    // At the lane edge, as the lanes have no line: the rows read as rows (D8).
                    .overlay(alignment: .bottom) { Color(nsColor: .separatorColor).frame(height: 1) }
                }
            }
        }
    }
}

/// The header of one lane. In a lane of 56 pt or more: the R, Monitor, M, and S buttons, the
/// name, and the layout on the first line; the route menu and the volume fader on the second, and
/// during a take or a monitor also the meter and the state, with the fader from
/// `TrackHeaders.faderLiveWidth`. In a lower lane, one line: the buttons,
/// the name, the layout, a route symbol menu, and the compact meter and state.
private struct TrackRow: View {
    let model: SessionWindow
    weak var studio: Studio?
    let track: Track
    let selected: Bool
    /// True in a lane of 56 pt or more: the row has two lines (H7).
    let secondLine: Bool
    /// True in a lane of 80 pt or more: the state text has a line 3. A Bool, as `showsLayout`.
    let tall: Bool
    /// True while a take is live: the route and the name show as text, not as dimmed controls
    /// (run 2026-10-11-ui-polish-header C18). The transport changes at a take start and end, and also
    /// at a placement, a level, or an import; a level report of a take does not change it.
    let taking: Bool
    /// The session is archived: the name shows as text (decision 0072). A Bool, as `showsLayout`.
    let archived: Bool
    /// The layout text, when the header width has room for it: from `TrackHeaders.layoutWidth` on one
    /// line and `TrackHeaders.layoutTwoLineWidth` on two, so no control goes under the handle. The width
    /// alone picks it, never the typed name. A Bool, not the width: a row whose inputs do not
    /// change is not drawn again (a width input made the one-off header events 2 to 3 times slower).
    let showsLayout: Bool
    /// The boxes from the width gates of `TrackHeaders`. An enum of three values, not the width,
    /// as `showsLayout`.
    let boxes: HeaderBoxes
    /// The short-term text in the one-line row, from `TrackHeaders.compactLoudnessWidth`. A Bool,
    /// as `showsLayout`.
    let showsCompactLoudness: Bool
    /// The fader on line 2, from `TrackHeaders.faderTwoLineWidth`. A Bool, as `showsLayout`.
    let showsFader: Bool
    /// The fader after the meter of a live row, from `TrackHeaders.faderLiveWidth`. A Bool, as
    /// `showsLayout`.
    let showsFaderLive: Bool
    /// The follow glyph next to the `FX` button, from `TrackHeaders.followMatchWidth` on one line. A
    /// Bool, as `showsLayout`.
    let showsFollowWithMatch: Bool
    /// The pan dial after the `FX` button, from `TrackHeaders.panWidth` on one line. A Bool, as
    /// `showsLayout`.
    let showsPan: Bool
    /// A Match Voice reads this track now. A Bool, as `showsLayout`.
    let learning: Bool
    @FocusState private var focused: Bool
    /// Key: the window is key, so a selected row shows the accent tint.
    @Environment(\.controlActiveState) private var activeState

    private var style: HeaderRowStyle { HeaderRowStyle(selected: selected, emphasized: activeState == .key) }
    private var renaming: Bool { model.renamingTrack == track.id }
    /// The glyphs and their spacing come out of the name, so the width gates hold with them.
    private var glyphs: HeaderGlyphs {
        HeaderGlyphs(track, secondLine: secondLine, followFits: showsFollowWithMatch, pan: showsPan)
    }

    var body: some View {
        let _ = model.countHeaderRun(row: true)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                TrackToggles(model: model, track: track, boxes: boxes)
                if let role = track.role { RoleGlyph(role: role) }
                if glyphs.follow { FollowGlyph() }
                if taking || archived { plainName } else { nameField }
                if let sampleRate = studio?.session.sampleRate {
                    FXButton(model: model, track: track, sampleRate: sampleRate, learning: learning)
                }
                if showsPan { TrackPanDial(model: model, track: track).fixedSize().disabled(!model.canMix) }
                if showsLayout {
                    // One line: a squeezed text wraps into the lane below. It is cut only after the
                    // name is at its minimum, so the route and the state always show. Each row has the
                    // width of the wider word, so the FX buttons and the pan dials make columns.
                    ZStack(alignment: .trailing) {
                        layoutText(.mono, L10n.trackLayoutMono.text)
                        layoutText(.stereo, L10n.trackLayoutStereo.text)
                    }
                    .foregroundStyle(Color(nsColor: .headerQuietText))
                    .lineLimit(1)
                }
                if !secondLine {
                    // A lost device must show during a take at every lane height, so the route and
                    // the state stay on one line, in compact form.
                    if !taking { compactRoute } else if track.route != nil { takeRouteSymbol }
                    if studio?.liveStates[track.id] != nil {
                        CompactLiveState(
                            studio: studio, track: track.id, source: sourceLabel, showsLoudness: showsCompactLoudness)
                    }
                    if let quiet { quietSymbol(quiet) }
                }
            }
            if secondLine {
                let state = studio?.liveStates[track.id]
                // A fault state or the quiet symbol takes the place of the fader. A tall row has
                // the quiet text on line 3.
                let live = state == .recording || state == .monitoring
                let fader = (state == nil ? showsFader : live && showsFaderLive) && (quiet == nil || tall)
                HStack(spacing: 8) {
                    // During a take an unrouted row shows no route: "Choose Input…" reads as an action.
                    Group { if !taking { routeMenu.disabled(!model.canEdit) } else if track.route != nil { takeRoute } }
                        .frame(minWidth: 0, maxWidth: 240, alignment: .leading)
                        .layoutPriority(fader ? 1 : 0)
                    if state != nil {
                        LiveState(
                            studio: studio, track: track.id, source: sourceLabel, showsNoSound: !tall,
                            openSettings: model.openAudioCaptureSettings)
                    }
                    if let quiet, !tall { quietSymbol(quiet) }
                    if fader {
                        // At the trailing edge, so the faders of the rows make one column.
                        Spacer(minLength: 0)
                        TrackFader(model: model, track: track.id, name: track.name, dB: track.gain.dB)
                            .fixedSize().disabled(!model.canMix)
                    }
                }
                if tall { stateLine(state) }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 8)
        // From 80 pt, line 1 stays at the top, as in Hindenburg, Logic, and Final Cut Pro: a tall
        // row does not move its controls to the middle (run 2026-10-11-ui-polish-header C6).
        .padding(.top, tall ? 8 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: tall ? .topLeading : .leading)
        .foregroundStyle(.primary)
        .background { if let fill = style.fill { Color(nsColor: fill) } }
        .roleStrip(track.role)
        .contentShape(Rectangle())
        // The controls of the row take their own clicks.
        .onTapGesture(perform: click)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu { HeaderMenu(model: model, track: track.id) }
    }

    /// `text` in the room of the layout text, shown when `layout` is the layout of the track.
    private func layoutText(_ layout: ChannelLayout, _ text: String) -> some View {
        Text(verbatim: text).opacity(track.layout == layout ? 1 : 0).accessibilityHidden(track.layout != layout)
    }

    /// The name is the main text of the row: 13 pt, and it takes the free width. It reads as a
    /// label: a click on it selects the track, and a double-click starts the rename (ui-panel 5).
    /// The field stays in the row, so a rename keeps the layout.
    private var nameField: some View {
        TextField(L10n.trackName.text, text: name)
            .textFieldStyle(.plain)
            // An imported name ends with its source session name (decision 0075), so both ends stay.
            .truncationMode(.middle)
            .focused($focused)
            // Return ends a rename: the lanes take the focus, so a later key is not a draft. A field
            // that has the focus with no rename keeps it, so the field keeps the keys it uses.
            .onSubmit { if renaming { model.endNameEdit() } else { model.commitName(track.id) } }
            .onChange(of: focused) { if !focused { model.commitName(track.id) } }
            .disabled(!model.canEdit)
            // After an unarchive, `startRename` runs before the row has this field.
            .task(id: renaming && model.canEdit) { if renaming, model.canEdit { model.startRename(track.id) } }
            .controlSize(.regular)
            .background { if renaming { Color(nsColor: .textBackgroundColor) } }
            .overlay {
                // Over the field, so a click does not give it the text focus.
                if !renaming { Color.clear.contentShape(Rectangle()).onTapGesture(perform: click) }
            }
            .accessibilityAction(named: Text(L10n.headerRename.key)) { model.startRename(track.id) }
            .accessibilityActions {
                if track.isFollowTrack {
                    Button(action: { model.setFollowTrack(false, tracks: [track.id]) }) {
                        Text(verbatim: L10n.trackFollowTurnOff.text)
                    }
                }
            }
            // A one-line row has the arm box of 18 pt at every width, so its name gives up 6 pt.
            .frame(minWidth: glyphs.nameMinWidth, maxWidth: .infinity)
    }

    /// The name during a take or in an archived session: 13 pt in the row text color. A dimmed field
    /// reads as broken. In a take the rename stays blocked. `HeaderHost` finds no field here, so a
    /// double-click in an archived session starts the rename by the click count of the event.
    private var plainName: some View {
        Text(verbatim: track.name).font(.body).lineLimit(1).truncationMode(.middle)
            .frame(minWidth: glyphs.nameMinWidth, maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                if archived, model.headerMouseDown?.clickCount == 2 { model.startRename(track.id) } else { click() }
            }
            .accessibilityLabel(Text(L10n.trackName.key)).accessibilityValue(Text(verbatim: track.name))
            .accessibilityActions {
                if archived { Button(L10n.headerRename.key) { model.startRename(track.id) } }
            }
    }

    /// The route during a take: quiet text, as the route cannot change.
    private var takeRoute: some View {
        Text(verbatim: routeText).foregroundStyle(Color(nsColor: .headerQuietText)).lineLimit(1).truncationMode(.tail)
            .accessibilityLabel(Text(L10n.trackRouteLabel.key)).accessibilityValue(Text(verbatim: routeText))
    }

    /// The route of a one-line row during a take: the symbol, with the route text for VoiceOver
    /// and as its tooltip.
    private var takeRouteSymbol: some View {
        Image(systemName: "mic").foregroundStyle(.secondary).help(Text(verbatim: routeText))
            .accessibilityLabel(Text(L10n.trackRouteLabel.key)).accessibilityValue(Text(verbatim: routeText))
    }

    /// A click selects at once. `HeaderHost` takes the second click of a double-click on the name;
    /// on the row background that click does nothing more.
    private func click() {
        let event = model.headerMouseDown
        guard (event?.clickCount ?? 1) < 2 else { return }
        model.clickHeader(track.id, flags: event?.modifierFlags ?? [])
    }

    /// The saved name comes from the session, not from `track`: the end of an edit after a commit
    /// reads the name before this row has the new track, and it wrote the old name as a draft.
    private var name: Binding<String> {
        Binding(
            get: { model.drafts[track.id] ?? studio?.session.track(track.id)?.name ?? track.name },
            // At the start of a rename, the field sends its text with nothing typed.
            set: { text in
                guard model.drafts[track.id] != nil || text != studio?.session.track(track.id)?.name else { return }
                model.drafts[track.id] = text
            })
    }

    /// The route as a symbol menu, with the route text for VoiceOver and as its tooltip.
    private var compactRoute: some View {
        Menu {
            routeItems
        } label: {
            Image(systemName: "mic")
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .fixedSize()
        .disabled(!model.canEdit)
        .accessibilityLabel(Text(verbatim: routeText))
        .help(Text(verbatim: routeText))
    }

    private var routeMenu: some View {
        Menu {
            routeItems
        } label: {
            Text(verbatim: routeText).lineLimit(1).truncationMode(.tail)
        }
    }

    @ViewBuilder private var routeItems: some View {
        Button(L10n.trackRouteNone.key) { model.setRoute(nil, device: nil, track: track.id) }
        ForEach(Array(zip(model.devices, deviceNames(model.devices))), id: \.0.uid) { device, name in
            Section(name) {
                ForEach(routeOptions(channelCount: device.channelCount), id: \.self) { channels in
                    Button(channelsText(channels)) { model.setRoute(channels, device: device, track: track.id) }
                }
            }
        }
        Divider()
        // A15: the running apps, read off the main actor when the menu opens.
        Section(L10n.trackRouteApps.key) {
            ForEach(appMenuItems(model.apps, tapsAvailable: model.tapsAvailable), id: \.self) { item in
                switch item {
                case .app(let bundleID, let name):
                    Button {
                        model.setAppRoute(bundleID, track: track.id)
                    } label: {
                        Text(verbatim: name)
                    }
                case .unavailable:
                    Button(L10n.trackRouteAppsUnavailable.key) {}.disabled(true)
                }
            }
        }
        .onAppear { model.refreshApps() }
    }

    /// The state of a listened track that plays no monitor sound (decision 0044).
    private var quiet: HeaderStateText? {
        HeaderStateText.quiet(
            state: studio?.liveStates[track.id], quiet: studio?.quietListens.contains(track.id) ?? false,
            loopback: studio?.loopbackListens.contains(track.id) ?? false)
    }

    private func quietSymbol(_ quiet: HeaderStateText) -> some View {
        Image(systemName: "speaker.slash.fill").foregroundStyle(.orange)
            .accessibilityLabel(Text(verbatim: quiet.full)).help(Text(verbatim: quiet.full))
    }

    /// Line 3 of a row of 80 pt or more: the short state on one line, then the "Privacy…" button of
    /// an app track with no sound or no access. The full sentence wrapped to 3 to 13 lines (run
    /// 2026-10-11-ui-polish-header U5).
    @ViewBuilder private func stateLine(_ liveState: LiveTrack.State?) -> some View {
        let app = HeaderStateText.app(liveState, sourceLabel)
        if let state = app ?? quiet {
            HStack(spacing: 8) {
                Text(verbatim: state.row).foregroundStyle(.orange).lineLimit(1).truncationMode(.tail)
                    .help(Text(verbatim: state.full)).accessibilityLabel(Text(verbatim: state.full))
                if app != nil {
                    // A short title; the full name is the help and the VoiceOver name.
                    Button(L10n.trackNoSoundPrivacy.text, action: model.openAudioCaptureSettings)
                        .fixedSize()
                        .help(L10n.trackNoSoundSettings.key)
                        .accessibilityLabel(L10n.trackNoSoundSettings.key)
                }
            }
        }
    }

    /// The source of the route: a device name or an app name; empty with no route.
    private var sourceLabel: String {
        switch track.route {
        case nil: ""
        case .app(let bundleID): model.appName(bundleID)
        case .device(let uid, _): routeLabel(uid: uid, devices: model.devices)
        }
    }

    private var routeText: String {
        // "No Input" reads as a state; the label asks for the action. The item stays "No Input".
        guard let route = track.route else { return L10n.trackRouteChoose.text }
        guard case .device(_, let channels) = route else { return sourceLabel }
        return L10n.trackRoute.format(sourceLabel, channelsText(channels))
    }
}

extension SessionWindow {
    /// Counts a body run of the track headers or of one row, for the tests.
    func countHeaderRun(row: Bool) {
        if row { headerRuns.rows += 1 } else { headerRuns.headers += 1 }
    }
}

private func channelsText(_ channels: Route.Channels) -> String {
    switch channels {
    case .mono(let channel): L10n.trackRouteChannel.format(channel)
    case .stereo(let left, let right): L10n.trackRouteChannels.format(left, right)
    }
}
