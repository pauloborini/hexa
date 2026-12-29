// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import SwiftUI

/// Review and confirmed deletion view for local AI models in LM Studio,
/// Hugging Face, and Ollama. Discovered items start unchecked by default,
/// running providers trigger strong warnings, and protected developer locations
/// remain strictly read-only.
struct CleanerLocalModelsView: View {
    let items: [LocalModelItem]
    let activeProviders: Set<LocalModelProvider>
    let failedProviders: [LocalModelProvider]
    let isComputing: Bool
    let hasCompletedDiscovery: Bool
    let isRemoving: Bool
    let removalResult: LocalModelRemovalResult?
    var compact: Bool = false
    let onBack: () -> Void
    let onScan: () -> Void
    let onCancelScan: () -> Void
    let onToggleInclude: (String, Bool) -> Void
    let onRevealInFinder: (URL) -> Void
    let onConfirmRemove: ([LocalModelItem]) -> Void

    @ObservedObject private var l10n = L10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pendingRemoval: [LocalModelItem]?

    private var strings: CleanerSpaceAndModelsFeatureStrings {
        FeatureStrings.cleanerSpaceAndModels(l10n.language)
    }

    private var cardPadding: CGFloat {
        compact ? HexaTheme.Spacing.m : HexaTheme.Spacing.l
    }

    private var selectableItems: [LocalModelItem] {
        items.filter { !activeProviders.contains($0.provider) }
    }

    private var selectedItems: [LocalModelItem] {
        selectableItems.filter(\.include)
    }

    private var selectedBytes: Int64 {
        LocalModelCleaner.reviewedSize(of: selectedItems, in: items)
    }

    private var orderedActiveProviders: [LocalModelProvider] {
        LocalModelProvider.allCases.filter { activeProviders.contains($0) }
    }

    private var orderedFailedProviders: [LocalModelProvider] {
        LocalModelProvider.allCases.filter { failedProviders.contains($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            HairlineDivider()
                .padding(.horizontal, compact ? 0 : HexaTheme.Spacing.xxl)
            OverlayScrollView {
                LazyVStack(alignment: .leading, spacing: compact ? HexaTheme.Spacing.s : HexaTheme.Spacing.m) {
                    controlsBar
                    warningsSection
                    contentSection
                    if let removalResult {
                        resultSection(removalResult)
                    }
                    readOnlyAdvisoryCard
                }
                .padding(.horizontal, compact ? HexaTheme.Spacing.m : HexaTheme.Spacing.xxl)
                .padding(.top, HexaTheme.Spacing.m)
                .padding(.bottom, HexaTheme.Spacing.pageGap)
            }
            .frame(maxWidth: .infinity, minHeight: compact ? 280 : 0, maxHeight: .infinity)
            HairlineDivider()
                .padding(.horizontal, compact ? 0 : HexaTheme.Spacing.xxl)
            footer
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: isComputing)
        .alert(strings.localModelsConfirmTitle,
               isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
               presenting: pendingRemoval) { reviewed in
            Button(l10n.s.uninstallerCancel, role: .cancel) {}
            Button(strings.localModelsRemoveButton, role: .destructive) {
                onConfirmRemove(reviewed)
            }
        } message: { reviewed in
            Text(String(
                format: strings.localModelsConfirmMessageFormat,
                reviewed.count,
                Self.byteString(LocalModelCleaner.reviewedSize(of: reviewed, in: items))
            ))
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: HexaTheme.Spacing.m) {
            VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
                Text(strings.localModelsTitle)
                    .font(.hexa(.heading))
                    .foregroundStyle(HexaTheme.fgPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(strings.localModelsSubtitle)
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: HexaTheme.Spacing.s)
            Button(l10n.s.largeFilesBackToStart, action: onBack)
                .buttonStyle(HexaActionButtonStyle())
        }
        .padding(.vertical, cardPadding)
        .padding(.horizontal, compact ? HexaTheme.Spacing.m : HexaTheme.Spacing.xxl)
    }

    // MARK: - Controls

    private var controlsBar: some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.s) {
            HStack(spacing: HexaTheme.Spacing.s) {
                Button(hasCompletedDiscovery ? strings.localModelsRescanButton : strings.localModelsScanButton, action: onScan)
                    .buttonStyle(HexaActionButtonStyle())
                    .disabled(isComputing || isRemoving)

                if isRemoving {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(l10n.s.loadingMessage)
                }

                if isComputing {
                    Button(l10n.s.uninstallerCancel, action: onCancelScan)
                        .buttonStyle(HexaActionButtonStyle())
                }

                Spacer(minLength: 0)
            }

            if !items.isEmpty {
                HStack(spacing: HexaTheme.Spacing.s) {
                    Button(strings.localModelsSelectAll) {
                        for item in selectableItems where !item.include {
                            onToggleInclude(item.id, true)
                        }
                    }
                    .buttonStyle(HexaActionButtonStyle())
                    .controlSize(.small)
                    .disabled(isComputing || isRemoving || selectableItems.allSatisfy(\.include))

                    Button(strings.localModelsClearSelection) {
                        for item in items where item.include {
                            onToggleInclude(item.id, false)
                        }
                    }
                    .buttonStyle(HexaActionButtonStyle())
                    .controlSize(.small)
                    .disabled(isComputing || isRemoving || !items.contains(where: \.include))

                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - Warnings

    @ViewBuilder
    private var warningsSection: some View {
        if !orderedActiveProviders.isEmpty {
            let names = orderedActiveProviders.map { strings.providerName(for: $0) }.joined(separator: ", ")
            warningBanner(
                String(format: strings.localModelsActiveProcessWarningFormat, names)
            )
        }
        if !orderedFailedProviders.isEmpty {
            let names = orderedFailedProviders.map { strings.providerName(for: $0) }.joined(separator: ", ")
            warningBanner(
                String(format: strings.localModelsFailedProviderWarningFormat, names)
            )
        }
    }

    private func warningBanner(_ message: String) -> some View {
        HexaStatusNote(
            message: message,
            icon: "exclamationmark.triangle.fill",
            tone: .warning
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compact ? HexaTheme.Spacing.s : HexaTheme.Spacing.m)
        .background(
            RoundedRectangle(cornerRadius: HexaTheme.Radius.control, style: .continuous)
                .fill(HexaTheme.surfaceInset)
        )
        .overlay {
            RoundedRectangle(cornerRadius: HexaTheme.Radius.control, style: .continuous)
                .strokeBorder(HexaTheme.statusWarning, lineWidth: HexaTheme.hairline)
        }
    }

    // MARK: - List / States

    @ViewBuilder
    private var contentSection: some View {
        if isComputing && items.isEmpty {
            HexaBusyState(variant: .compact, message: strings.localModelsScanning)
        } else if items.isEmpty {
            if hasCompletedDiscovery && failedProviders.isEmpty && removalResult == nil {
                Text(strings.localModelsEmpty)
                    .font(.hexa(.body))
                    .foregroundStyle(HexaTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, HexaTheme.Spacing.xs)
            }
        } else {
            VStack(alignment: .leading, spacing: compact ? HexaTheme.Spacing.s : HexaTheme.Spacing.m) {
                ForEach(LocalModelProvider.allCases) { provider in
                    let groupItems = items.filter { $0.provider == provider }
                    if !groupItems.isEmpty {
                        providerGroup(provider: provider, groupItems: groupItems)
                    }
                }
            }
        }
    }

    private func providerGroup(provider: LocalModelProvider, groupItems: [LocalModelItem]) -> some View {
        let isActive = activeProviders.contains(provider)
        let providerLabel = strings.providerName(for: provider)

        return VStack(alignment: .leading, spacing: HexaTheme.Spacing.s) {
            HStack(spacing: HexaTheme.Spacing.s) {
                HexaIcons.image("cpu", size: HexaIconMetrics.label)
                    .foregroundStyle(isActive ? HexaTheme.statusWarning : HexaTheme.fgSecondary)
                    .accessibilityHidden(true)
                SectionLabel(title: providerLabel)
                Spacer(minLength: HexaTheme.Spacing.xs)
                HexaStateTag(providerLabel, kind: isActive ? .warning : .neutral)
            }

            VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
                ForEach(Array(groupItems.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        HairlineDivider()
                    }
                    modelRow(item, providerActive: isActive)
                }
            }
            .padding(cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hexaSectionCard(padded: false)
        }
    }

    private func modelRow(_ item: LocalModelItem, providerActive: Bool) -> some View {
        HStack(alignment: .center, spacing: HexaTheme.Spacing.s) {
            Toggle("", isOn: Binding(
                get: { item.include && !providerActive },
                set: { next in onToggleInclude(item.id, next) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .disabled(isComputing || isRemoving || providerActive)
            .accessibilityLabel(item.displayName)

            VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
                Text(item.displayName)
                    .font(.hexa(.body))
                    .foregroundStyle(HexaTheme.fgPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(Self.abbreviateHome(item.url))
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgTertiary)
                    .lineLimit(1)
                    .truncationMode(.head)

                if item.sharedBlobCount > 0 {
                    HexaStatusNote(
                        message: String(format: strings.localModelsSharedBlobsFormat, item.sharedBlobCount),
                        icon: "info.circle",
                        tone: .neutral
                    )
                }

                if providerActive {
                    HexaStatusNote(
                        message: strings.localModelsFailureActiveProvider,
                        icon: "exclamationmark.triangle.fill",
                        tone: .warning
                    )
                }
            }

            Spacer(minLength: HexaTheme.Spacing.s)

            Text(Self.byteString(item.size))
                .font(.hexa(.data))
                .foregroundStyle(HexaTheme.fgSecondary)
                .monospacedDigit()

            HexaIconButton(
                icon: "folder",
                label: l10n.s.cleanerRevealInFinder,
                variant: .small,
                action: { onRevealInFinder(item.url) }
            )
            .help(l10n.s.cleanerRevealInFinder)
        }
        .frame(minHeight: compact ? HexaTheme.Density.rowCompact : HexaTheme.Density.rowStandard)
        .padding(.vertical, HexaTheme.Spacing.xs)
    }

    // MARK: - Removal result & Read-only advisory

    private func resultSection(_ result: LocalModelRemovalResult) -> some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
            Text(String(
                format: strings.localModelsResultMovedFormat,
                result.deletedCount,
                Self.byteString(result.deletedBytes)
            ))
            .font(.hexa(.body))
            .foregroundStyle(HexaTheme.fgPrimary)

            if !result.failedItems.isEmpty {
                HexaStatusNote(
                    message: String(format: strings.localModelsResultFailedFormat, result.failedItems.count),
                    icon: "exclamationmark.triangle.fill",
                    tone: .warning
                )
                ForEach(result.failedItems) { failure in
                    let reason = strings.failureReasonText(for: failure.reason)
                    let message = result.partiallyDeletedIDs.contains(failure.item.id)
                        ? String(format: strings.localModelsFailurePartialFormat, reason)
                        : reason
                    Text("\(failure.item.displayName): \(message)")
                        .font(.hexa(.label))
                        .foregroundStyle(HexaTheme.statusWarning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hexaSectionCard(padded: false)
    }

    private var readOnlyAdvisoryCard: some View {
        HexaStatusNote(
            message: strings.localModelsReadOnlyAdvisory,
            icon: "lock",
            tone: .neutral
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compact ? HexaTheme.Spacing.s : HexaTheme.Spacing.m)
        .background(
            RoundedRectangle(cornerRadius: HexaTheme.Radius.control, style: .continuous)
                .fill(HexaTheme.surfaceInset)
        )
    }

    // MARK: - Footer

    private var footer: some View {
        HexaResultsFooter(
            contentPadding: cardPadding,
            horizontalPadding: compact ? HexaTheme.Spacing.m : HexaTheme.Spacing.xxl,
            primaryTitle: strings.localModelsRemoveButton,
            primaryAction: { pendingRemoval = selectedItems },
            primaryDisabled: selectedItems.isEmpty || isComputing || isRemoving,
            primaryControlSize: compact ? .regular : .large
        ) {
            Text(String(
                format: strings.localModelsSelectedFormat,
                selectedItems.count,
                items.count,
                Self.byteString(selectedBytes)
            ))
            .font(.hexa(.label))
            .foregroundStyle(HexaTheme.fgSecondary)
            .monospacedDigit()
            .lineLimit(2)
        }
    }

    // MARK: - Formatting helpers

    private static func abbreviateHome(_ url: URL) -> String {
        let home = NSHomeDirectory()
        let path = url.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private static func byteString(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
