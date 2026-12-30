// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import SwiftUI

/// The Cleaning Mode page: what it does, how to get out, and the button.
struct CleaningModeView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = CleaningModeService.shared
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(DefaultsKey.panelUtilityCleaningMode) private var showInPanel = false

    private var strings: CleaningModeStrings { FeatureStrings.cleaningMode(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.l) {
            // Sem rótulo: o título da página já está no scaffold (DEC-017).
            HexaCard {
                Text(strings.caption).foregroundStyle(HexaTheme.fgSecondary)
                Text(String(format: strings.exitFormat, CleaningModeService.holdSeconds,
                            CleaningModeService.limitMinutes))
                Text(strings.limits).hexaCaption()
                Button { service.start() } label: {
                    Label(strings.start, hexaIcon: AppFeature.cleaningMode.symbolName)
                }
                .buttonStyle(HexaActionButtonStyle(variant: .primary))
                .disabled(!permissions.accessibility)
                if let message = failureMessage {
                    HexaStatusNote(message: message)
                }
                HairlineDivider()
                SettingsRow(symbol: "panel-top", title: FeatureStrings.menuBarAppearance(l10n.language).quickActionsSection) {
                    Toggle(FeatureStrings.menuBarAppearance(l10n.language).quickActionsSection, isOn: $showInPanel)
                        .toggleStyle(HexaSwitchStyle())
                        .labelsHidden()
                }
            }
            if !permissions.accessibility {
                HexaSection(l10n.s.permissionAccessibility) {
                    Text(strings.needsAccessibility).hexaCaption()
                    HexaAccessButton(icon: "hand.raised", title: l10n.s.permissionOpenSettings) {
                        permissions.requestAccessibility()
                    }
                }
            }
        }
        .padding(.horizontal, HexaTheme.Spacing.xxl)
    }

    /// The missing permission has a section of its own.
    private var failureMessage: String? {
        switch service.failure {
        case .secureInput: return strings.secureInput
        case .tap: return strings.failed
        case .accessibility, nil: return nil
        }
    }
}

/// What every display shows during a session: the way out and the time left.
struct CleaningModeOverlay: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = CleaningModeService.shared

    private var strings: CleaningModeStrings { FeatureStrings.cleaningMode(l10n.language) }

    var body: some View {
        VStack(spacing: HexaTheme.Spacing.l) {
            Text(strings.overlayTitle)
                .font(.hexa(.featureTitle))
                .foregroundStyle(HexaTheme.fgPrimary)
            Text(service.isHolding
                 ? strings.overlayHolding
                 : String(format: strings.overlayExitFormat, CleaningModeService.holdSeconds))
                .font(.hexa(.heading))
                .foregroundStyle(HexaTheme.fgPrimary)
            if let endsAt = service.endsAt, endsAt > .now {
                HStack(spacing: HexaTheme.Spacing.xs) {
                    Text(strings.overlayRemaining).font(.hexa(.label))
                    Text(timerInterval: Date.now...endsAt).font(.hexa(.data))
                }
                .foregroundStyle(HexaTheme.fgSecondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding(HexaTheme.Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
