// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import SwiftUI

/// One end of the system's sound, with everything the switching surfaces need
/// to list its devices and change it.
private struct SoundRoute: Identifiable {
    struct Device: Identifiable, Equatable {
        let uid: String
        let name: String
        var id: String { uid }
    }

    let id: String
    let symbol: String
    let title: String
    let tooltip: String
    let emptyText: String
    let unavailableText: String
    let favoritesKey: String
    let devices: [Device]
    let current: String?
    let select: (String) -> Void

    static func output(_ mixer: AppVolumeMixer, _ s: Strings) -> SoundRoute {
        SoundRoute(id: "output", symbol: "speaker.wave.2.fill",
                   title: s.mixerSystemOutputTitle, tooltip: s.mixerSystemOutputTooltip,
                   emptyText: s.mixerSystemOutputNoDevices,
                   unavailableText: s.mixerOutputUnavailable,
                   favoritesKey: DefaultsKey.soundFavoriteOutputs,
                   // The mixer puts the device in use first; a menu keeps
                   // every device in its place.
                   devices: mixer.outputDevices.filter(\.canBeDefaultOutput)
                       .map { Device(uid: $0.uid, name: $0.name) }
                       .sorted { ($0.name, $0.uid) < ($1.name, $1.uid) },
                   current: mixer.currentOutputDeviceUID,
                   select: { mixer.setDefaultOutputDeviceUID($0) })
    }

    static func input(_ mixer: AppVolumeMixer, _ strings: SoundStrings) -> SoundRoute {
        SoundRoute(id: "input", symbol: "mic",
                   title: strings.input, tooltip: strings.inputTooltip,
                   emptyText: strings.noInputs,
                   unavailableText: strings.inputUnavailable,
                   favoritesKey: DefaultsKey.soundFavoriteInputs,
                   devices: mixer.inputDevices.map { Device(uid: $0.uid, name: $0.name) },
                   current: mixer.currentInputDeviceUID,
                   select: { mixer.setInputDeviceUID($0) })
    }
}

/// Every device of one route in a menu.
private struct SoundRoutePicker: View {
    let route: SoundRoute

    var body: some View {
        Picker(route.tooltip, selection: Binding(get: { route.current ?? "" },
                                                 set: { if !$0.isEmpty { route.select($0) } })) {
            if !route.devices.contains(where: { $0.uid == route.current }) {
                Text(route.devices.isEmpty ? route.emptyText : route.unavailableText)
                    .tag(route.current ?? "")
            }
            ForEach(route.devices) { device in
                Text(device.name).tag(device.uid)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .disabled(route.devices.isEmpty)
        .help(route.tooltip)
    }
}

/// The system input on the Mixer page, beside the output it already had.
struct SoundInputSection: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var mixer = AppVolumeMixer.shared

    private var strings: SoundStrings { FeatureStrings.sound(l10n.language) }

    var body: some View {
        HexaSection(strings.input) {
            HStack(spacing: HexaTheme.Spacing.s) {
                Label(strings.input, hexaIcon: "mic")
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgSecondary)
                Spacer(minLength: HexaTheme.Spacing.s)
                SoundRoutePicker(route: .input(mixer, strings)).frame(width: 164)
            }
            if let error = mixer.inputSwitchError {
                HexaStatusNote(message: String(format: strings.inputErrorFormat, error))
            }
        }
    }
}

/// Turns the panel's sound block on and picks the devices it lists.
struct SoundPanelSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var mixer = AppVolumeMixer.shared
    @AppStorage(DefaultsKey.panelQuickSound) private var showInPanel = false
    @AppStorage(DefaultsKey.soundFavoriteOutputs) private var favoriteOutputs = ""
    @AppStorage(DefaultsKey.soundFavoriteInputs) private var favoriteInputs = ""

    private var strings: SoundStrings { FeatureStrings.sound(l10n.language) }

    var body: some View {
        HexaSection(strings.title) {
            SettingsRow(symbol: "panel-top", title: strings.showInPanel,
                        caption: strings.showInPanelCaption) {
                Toggle(strings.showInPanel, isOn: $showInPanel)
                    .toggleStyle(HexaSwitchStyle())
                    .labelsHidden()
            }
            if showInPanel {
                HairlineDivider()
                Text(strings.favoritesCaption).hexaCaption()
                favorites(.output(mixer, l10n.s), stored: $favoriteOutputs)
                favorites(.input(mixer, strings), stored: $favoriteInputs)
            }
        }
    }

    private func favorites(_ route: SoundRoute, stored: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
            Label(route.title, hexaIcon: route.symbol)
                .font(.hexa(.label))
                .foregroundStyle(HexaTheme.fgSecondary)
            if route.devices.isEmpty {
                Text(route.emptyText).hexaCaption()
            }
            ForEach(route.devices) { device in
                Toggle(device.name, isOn: Binding(
                    get: { SoundFavorites.uids(in: stored.wrappedValue).contains(device.uid) },
                    set: { _ in
                        stored.wrappedValue = SoundFavorites.toggling(device.uid, in: stored.wrappedValue)
                    }))
                    .toggleStyle(.checkbox)
                    .font(.hexa(.label))
            }
        }
    }
}

/// The command center's sound block: the volume, then output and input side by
/// side, each a menu of the chosen devices.
struct QuickSoundCard: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var mixer = AppVolumeMixer.shared
    @AppStorage(DefaultsKey.soundFavoriteOutputs) private var favoriteOutputs = ""
    @AppStorage(DefaultsKey.soundFavoriteInputs) private var favoriteInputs = ""

    private var strings: SoundStrings { FeatureStrings.sound(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.s) {
            // Outputs without a volume of their own, common over HDMI, have
            // nothing to slide.
            if let volume = mixer.systemOutputVolume {
                volumeRow(volume)
            }
            HStack(spacing: HexaTheme.Spacing.l) {
                SoundRouteMenu(route: .output(mixer, l10n.s), chosen: favoriteOutputs)
                SoundRouteMenu(route: .input(mixer, strings), chosen: favoriteInputs)
            }
            if let error = mixer.outputSwitchError {
                HexaStatusNote(message: String(format: l10n.s.mixerSystemOutputErrorFormat, error))
            }
            if let error = mixer.inputSwitchError {
                HexaStatusNote(message: String(format: strings.inputErrorFormat, error))
            }
        }
        .padding(HexaTheme.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HexaTheme.surfaceInset, in: RoundedRectangle(cornerRadius: HexaTheme.Radius.control))
        .overlay {
            RoundedRectangle(cornerRadius: HexaTheme.Radius.control)
                .strokeBorder(HexaTheme.borderHairline, lineWidth: HexaTheme.hairline)
        }
        .onAppear { mixer.refreshApps() }
    }

    private func volumeRow(_ volume: Double) -> some View {
        let isMuted = mixer.systemOutputMuted == true
        return HStack(spacing: HexaTheme.Spacing.s) {
            HexaIconButton(icon: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                           label: isMuted ? l10n.s.actionUnmute : l10n.s.actionMute) {
                mixer.requestOutputAdjustment(muted: !isMuted)
            }
            .disabled(mixer.systemOutputMuted == nil)
            .help(isMuted ? l10n.s.actionUnmute : l10n.s.actionMute)
            Slider(value: Binding(get: { volume },
                                  set: { mixer.requestOutputAdjustment(volume: $0) }), in: 0...1)
                .controlSize(.small)
                .accessibilityLabel(l10n.s.mixerSystemOutputTitle)
            Text("\(Int((volume * 100).rounded()))%")
                .font(.hexa(.data))
                .monospacedDigit()
                .foregroundStyle(HexaTheme.fgSecondary)
                .frame(minWidth: 38, alignment: .trailing)
        }
    }
}

/// One route as a labelled menu that fills its half of the block, so both
/// halves keep their width whatever the devices are called.
private struct SoundRouteMenu: View {
    let route: SoundRoute
    let chosen: String
    @FocusState private var focused: Bool

    private var offered: [SoundRoute.Device] {
        let uids = SoundFavorites.offered(from: route.devices.map(\.uid), chosen: chosen,
                                          current: route.current)
        return route.devices.filter { uids.contains($0.uid) }
    }

    private var currentName: String {
        route.devices.first { $0.uid == route.current }?.name
            ?? (route.devices.isEmpty ? route.emptyText : route.unavailableText)
    }

    var body: some View {
        HStack(spacing: HexaTheme.Spacing.s) {
            Label(route.title, hexaIcon: route.symbol)
                .font(.hexa(.label))
                .foregroundStyle(HexaTheme.fgSecondary)
                .fixedSize()
            Menu {
                Picker(route.tooltip, selection: Binding(get: { route.current ?? "" },
                                                         set: { route.select($0) })) {
                    ForEach(offered) { Text($0.name).tag($0.uid) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: HexaTheme.Spacing.xs) {
                    Text(currentName)
                        .font(.hexa(.label))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    HexaIcons.image("chevrons-up-down", size: 11)
                        .foregroundStyle(HexaTheme.fgSecondary)
                }
                .foregroundStyle(HexaTheme.fgPrimary)
                .padding(.horizontal, HexaTheme.Spacing.s)
                .frame(maxWidth: .infinity)
                .frame(height: HexaTheme.Density.rowCompact)
                .overlay {
                    RoundedRectangle(cornerRadius: HexaTheme.Radius.control)
                        .strokeBorder(focused ? HexaTheme.focusRing : HexaTheme.borderHairline,
                                      lineWidth: focused ? 2 : HexaTheme.hairline)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .focused($focused)
            .disabled(route.devices.isEmpty)
            .help("\(route.tooltip): \(currentName)")
            .accessibilityLabel(route.tooltip)
            .accessibilityValue(currentName)
        }
        .frame(maxWidth: .infinity)
    }
}
