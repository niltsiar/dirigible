import DirigibleAudio
import DirigibleCore
import SwiftUI

/// The route of a header row: the input menu, its symbol form, and the quiet form of a take.
extension TrackRow {
    /// The route during a take: quiet text, as the route cannot change.
    var takeRoute: some View {
        Text(verbatim: buttonText).foregroundStyle(Color(nsColor: .headerQuietText)).lineLimit(1).truncationMode(.tail)
            .help(Text(verbatim: routeText))
            .accessibilityLabel(Text(L10n.trackRouteLabel.key)).accessibilityValue(Text(verbatim: routeText))
    }

    /// The route of a one-line row during a take: the symbol, with the route text for VoiceOver
    /// and as its tooltip.
    var takeRouteSymbol: some View {
        Image(systemName: "mic").foregroundStyle(.secondary).help(Text(verbatim: routeText))
            .accessibilityLabel(Text(L10n.trackRouteLabel.key)).accessibilityValue(Text(verbatim: routeText))
    }

    /// The route as a symbol menu, with the route text for VoiceOver and as its tooltip.
    var compactRoute: some View {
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

    var routeMenu: some View {
        Menu {
            routeItems
        } label: {
            Text(verbatim: buttonText).lineLimit(1).truncationMode(.tail)
        }
        .accessibilityLabel(Text(verbatim: routeText))
        .help(Text(verbatim: routeText))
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

    /// The source of the route: a device name or an app name; empty with no route.
    var sourceLabel: String {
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

    private var buttonText: String {
        guard case .device(let uid, let channels) = track.route else { return routeText }
        return routeButtonText(channels, uid: uid, devices: model.devices)
    }
}

/// The text of the input button: the channel first, because a narrow button cuts the end of its text.
/// Channel 1 of a connected device with one input needs no channel.
func routeButtonText(
    _ channels: Route.Channels, uid: String, devices: [InputDevice], text: (L10n) -> String = { $0.text }
) -> String {
    let device = routeLabel(uid: uid, devices: devices, text: text)
    if channels == .mono(1), devices.first(where: { $0.uid == uid })?.channelCount == 1 { return device }
    return switch channels {
    case .mono(let channel): String(format: text(.trackRouteShort), channel, device)
    case .stereo(let left, let right): String(format: text(.trackRouteShortPair), left, right, device)
    }
}

private func channelsText(_ channels: Route.Channels) -> String {
    switch channels {
    case .mono(let channel): L10n.trackRouteChannel.format(channel)
    case .stereo(let left, let right): L10n.trackRouteChannels.format(left, right)
    }
}
