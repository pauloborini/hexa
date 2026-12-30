// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import SwiftUI

/// Where display profiles are created and kept, on the Displays page. The
/// command center only applies them.
struct DisplayProfilesSection: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = DisplayProfileService.shared
    @ObservedObject private var brightness = BrightnessService.shared
    @AppStorage(DefaultsKey.panelDisplayProfiles) private var showInPanel = false
    @AppStorage(DefaultsKey.displayProfileShortcutsEnabled) private var shortcutsEnabled = false

    private var strings: DisplayProfileStrings { FeatureStrings.displayProfiles(l10n.language) }
    @State private var editingSlot: Int?
    private var isFull: Bool { service.profiles.count >= DisplayProfileSupport.slotCount }

    var body: some View {
        HexaSection(strings.title) {
            Text(strings.caption).hexaCaption()
            ForEach(service.profiles) { profile in
                if editingSlot == profile.slot {
                    DisplayProfileEditor(profile: profile, strings: strings) { editingSlot = nil }
                } else {
                    DisplayProfileRow(profile: profile, strings: strings) { editingSlot = profile.slot }
                }
            }
            if isFull {
                Text(String(format: strings.limitFormat, DisplayProfileSupport.slotCount)).hexaCaption()
            } else {
                Button {
                    // Straight to the name: it is the first thing to change.
                    editingSlot = service.saveCurrent(nameFormat: strings.nameFormat)
                } label: {
                    Label(strings.save, hexaIcon: "plus")
                }
                .buttonStyle(HexaActionButtonStyle())
                .disabled(brightness.applyingProfileSlot != nil
                    || brightness.currentProfileLevels().isEmpty)
            }
            if !service.profiles.isEmpty {
                HairlineDivider()
                SettingsRow(symbol: "panel-top", title: strings.showInPanel,
                            caption: strings.showInPanelCaption) {
                    Toggle(strings.showInPanel, isOn: $showInPanel)
                        .toggleStyle(HexaSwitchStyle())
                        .labelsHidden()
                }
                SettingsRow(symbol: "keyboard", title: strings.shortcuts) {
                    Toggle(strings.shortcuts, isOn: $shortcutsEnabled)
                        .toggleStyle(HexaSwitchStyle())
                        .labelsHidden()
                        .onChange(of: shortcutsEnabled) { _, _ in service.syncShortcuts() }
                }
                if shortcutsEnabled {
                    ForEach(service.profiles) { profile in
                        ShortcutPreferenceRow(role: .displayProfile(profile.slot), label: profile.name) {
                            service.syncShortcuts()
                        }
                        .id(profile.slot)
                    }
                    if service.shortcutRegistrationFailed {
                        HexaStatusNote(message: l10n.s.shortcutUnavailable)
                    }
                }
            }
        }
    }
}

/// One saved profile: its name, whether the displays show it, and the ways to
/// apply and edit it.
private struct DisplayProfileRow: View {
    let profile: DisplayProfile
    let strings: DisplayProfileStrings
    let edit: () -> Void
    @ObservedObject private var brightness = BrightnessService.shared

    var body: some View {
        HStack(spacing: HexaTheme.Spacing.s) {
            Text(profile.name)
                .font(.hexa(.body))
                .lineLimit(1)
            Spacer(minLength: HexaTheme.Spacing.s)
            if brightness.applyingProfileSlot == profile.slot {
                ProgressView().controlSize(.small)
                Text(strings.applying).hexaCaption()
            } else if brightness.isShowing(profile) {
                HexaStateTag(strings.inUse, kind: .ok)
            } else {
                Button(strings.apply) { DisplayProfileService.shared.apply(slot: profile.slot) }
                    .buttonStyle(HexaActionButtonStyle())
                    .controlSize(.small)
                    .accessibilityLabel("\(strings.apply): \(profile.name)")
            }
            HexaIconButton(icon: "pencil", label: "\(strings.edit): \(profile.name)", action: edit)
                .help(strings.edit)
        }
        .frame(minHeight: HexaTheme.Density.rowCompact)
        .disabled(brightness.applyingProfileSlot != nil)
    }
}

/// The same profile being edited. Nothing changes until Save.
private struct DisplayProfileEditor: View {
    let profile: DisplayProfile
    let strings: DisplayProfileStrings
    let close: () -> Void
    @ObservedObject private var brightness = BrightnessService.shared
    @State private var name = ""
    @State private var usesCurrentLevels = false
    @State private var confirmingDelete = false
    @FocusState private var nameFocused: Bool

    private var service: DisplayProfileService { .shared }
    private var canSave: Bool {
        DisplayProfileSupport.sanitizedName(name) != nil && brightness.applyingProfileSlot == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.s) {
            TextField(strings.nameLabel, text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .onSubmit(save)
            // Nothing to replace while the displays show what is saved.
            if usesCurrentLevels || service.differsFromDisplays(profile) {
                Toggle(strings.useCurrent, isOn: $usesCurrentLevels)
                    .toggleStyle(.checkbox)
                    .font(.hexa(.label))
            }
            HStack(spacing: HexaTheme.Spacing.s) {
                Button { confirmingDelete = true } label: {
                    Label(strings.delete, hexaIcon: "trash")
                }
                Spacer(minLength: HexaTheme.Spacing.s)
                Button(strings.cancel, action: close)
                    .keyboardShortcut(.cancelAction)
                Button(strings.confirm, action: save)
                    .buttonStyle(HexaActionButtonStyle(variant: .primary))
                    .disabled(!canSave)
            }
            .buttonStyle(HexaActionButtonStyle())
            .controlSize(.small)
        }
        .padding(HexaTheme.Spacing.m)
        .background(HexaTheme.surfaceInset, in: RoundedRectangle(cornerRadius: HexaTheme.Radius.control))
        .overlay {
            RoundedRectangle(cornerRadius: HexaTheme.Radius.control)
                .strokeBorder(HexaTheme.borderHairline, lineWidth: HexaTheme.hairline)
        }
        .onAppear {
            name = profile.name
            DispatchQueue.main.async { nameFocused = true }
        }
        .confirmationDialog(String(format: strings.deleteFormat, profile.name),
                            isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button(strings.delete, role: .destructive) {
                close()
                service.delete(slot: profile.slot)
            }
            Button(strings.cancel, role: .cancel) {}
        }
    }

    private func save() {
        guard canSave else { return }
        service.update(slot: profile.slot, name: name, usingCurrentLevels: usesCurrentLevels)
        close()
    }
}

/// The profiles as one row of buttons, for the command center. The one the
/// displays already show is marked.
struct DisplayProfileButtons: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = DisplayProfileService.shared
    @ObservedObject private var brightness = BrightnessService.shared
    @FocusState private var focusedSlot: Int?

    private var strings: DisplayProfileStrings { FeatureStrings.displayProfiles(l10n.language) }

    var body: some View {
        HStack(spacing: HexaTheme.Spacing.xs) {
            ForEach(service.profiles) { button($0) }
        }
        .disabled(brightness.applyingProfileSlot != nil)
    }

    private func button(_ profile: DisplayProfile) -> some View {
        let isApplying = brightness.applyingProfileSlot == profile.slot
        let isSelected = isApplying
            || (brightness.applyingProfileSlot == nil && brightness.isShowing(profile))
        let isFocused = focusedSlot == profile.slot
        return Button { service.apply(slot: profile.slot) } label: {
            Text(profile.name)
                .font(.hexa(.label))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(isSelected ? HexaTheme.fgPrimary : HexaTheme.fgSecondary)
                .padding(.horizontal, HexaTheme.Spacing.s)
                .frame(maxWidth: .infinity)
                .frame(height: HexaTheme.Density.rowCompact)
                .background(isSelected ? HexaTheme.selectionBg : Color.clear,
                            in: RoundedRectangle(cornerRadius: HexaTheme.Radius.control))
                .overlay {
                    RoundedRectangle(cornerRadius: HexaTheme.Radius.control)
                        .strokeBorder(isFocused ? HexaTheme.focusRing : HexaTheme.borderHairline,
                                      lineWidth: isFocused ? 2 : HexaTheme.hairline)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focusedSlot, equals: profile.slot)
        .help(isApplying ? strings.applying : profile.name)
        .accessibilityLabel("\(strings.apply): \(profile.name)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
