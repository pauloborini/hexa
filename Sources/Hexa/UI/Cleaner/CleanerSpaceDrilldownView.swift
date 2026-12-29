// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import SwiftUI

/// Read-only hierarchical directory drilldown for the Cleaner Space Map.
/// Allows stepping into folders, revealing items in Finder, and bridging to
/// Cleaner, Large files (pre-filtered), or Local models without any direct
/// removal controls.
struct CleanerSpaceDrilldownView: View {
    let stack: [SpaceDirectorySnapshot]
    let isComputing: Bool
    var compact: Bool = false
    let onBackToRoot: () -> Void
    let onSelectLevel: (Int) -> Void
    let onDrillInto: (URL) -> Void
    let onRevealInFinder: (URL) -> Void
    let onBridgeToCleaner: () -> Void
    let onBridgeToLargeFiles: (String) -> Void
    let onBridgeToLocalModels: () -> Void
    let onCancel: () -> Void
    let denialReasonText: (SpaceMapDenial.Reason) -> String

    @ObservedObject private var l10n = L10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedBreadcrumb: BreadcrumbTarget?

    private enum BreadcrumbTarget: Hashable {
        case root
        case level(Int)
    }

    private var strings: CleanerSpaceAndModelsFeatureStrings {
        FeatureStrings.cleanerSpaceAndModels(l10n.language)
    }

    private var currentSnapshot: SpaceDirectorySnapshot? {
        stack.last
    }

    private var cardPadding: CGFloat {
        compact ? HexaTheme.Spacing.m : HexaTheme.Spacing.l
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? HexaTheme.Spacing.s : HexaTheme.Spacing.m) {
            breadcrumbBar
            HexaStatusNote(message: strings.drilldownReadOnlyHint, icon: "info.circle", tone: .neutral)

            if isComputing && currentSnapshot == nil {
                HexaBusyState(
                    variant: compact ? .compact : .workspace,
                    message: l10n.s.loadingMessage,
                    actionTitle: l10n.s.uninstallerCancel,
                    action: onCancel
                )
            } else if let snapshot = currentSnapshot {
                snapshotContent(snapshot)
            } else {
                emptyState
            }
        }
        .padding(cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hexaSectionCard(padded: false)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: stack.count)
    }

    // MARK: - Breadcrumb

    private var breadcrumbBar: some View {
        HStack(spacing: HexaTheme.Spacing.s) {
            HexaIconButton(
                icon: "chevron.left",
                label: strings.drilldownBackOneLevel,
                variant: .small,
                action: stepBackOneLevel
            )
            .help(strings.drilldownBackOneLevel)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: HexaTheme.Spacing.xs) {
                    breadcrumbButton(
                        title: strings.drilldownRootTitle,
                        target: .root,
                        isCurrent: stack.isEmpty,
                        action: onBackToRoot
                    )

                    ForEach(Array(stack.enumerated()), id: \.offset) { index, level in
                        HexaIcons.image("chevron.right", size: HexaIconMetrics.small)
                            .foregroundStyle(HexaTheme.fgTertiary)
                            .accessibilityHidden(true)

                        let name = folderDisplayName(level.directory)
                        let isCurrent = index == stack.count - 1
                        breadcrumbButton(
                            title: name,
                            target: .level(index),
                            isCurrent: isCurrent,
                            action: { onSelectLevel(index) }
                        )
                    }
                }
                .padding(.vertical, HexaTheme.Spacing.xs)
            }
        }
    }

    private func breadcrumbButton(
        title: String,
        target: BreadcrumbTarget,
        isCurrent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.hexa(.label))
                .foregroundStyle(isCurrent ? HexaTheme.fgPrimary : HexaTheme.fgSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, HexaTheme.Spacing.s)
                .frame(minHeight: HexaTheme.Density.rowCompact)
                .background {
                    RoundedRectangle(cornerRadius: HexaTheme.Radius.control, style: .continuous)
                        .fill(isCurrent ? HexaTheme.selectionBg : HexaTheme.surfaceInset)
                }
                .overlay {
                    if focusedBreadcrumb == target {
                        RoundedRectangle(cornerRadius: HexaTheme.Radius.control, style: .continuous)
                            .strokeBorder(HexaTheme.focusRing, lineWidth: 2)
                            .padding(HexaTheme.hairline)
                    }
                }
        }
        .buttonStyle(.plain)
        .focused($focusedBreadcrumb, equals: target)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }

    private func stepBackOneLevel() {
        if stack.count > 1 {
            onSelectLevel(stack.count - 2)
        } else {
            onBackToRoot()
        }
    }

    // MARK: - Snapshot content

    @ViewBuilder
    private func snapshotContent(_ snapshot: SpaceDirectorySnapshot) -> some View {
        HStack(spacing: HexaTheme.Spacing.s) {
            Text(String(format: strings.drilldownMeasuredFormat, Self.byteString(snapshot.measuredTotal)))
                .font(.hexa(.data))
                .foregroundStyle(HexaTheme.fgSecondary)
                .monospacedDigit()
            Spacer(minLength: HexaTheme.Spacing.s)
            if isComputing {
                HStack(spacing: HexaTheme.Spacing.s) {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(l10n.s.loadingMessage)
                    Button(l10n.s.uninstallerCancel, action: onCancel)
                        .buttonStyle(HexaActionButtonStyle())
                        .controlSize(.small)
                }
            }
        }

        if snapshot.cancelled {
            HexaStatusNote(
                message: l10n.s.spaceInventoryCancelled,
                icon: "exclamationmark.triangle.fill",
                tone: .warning
            )
        }

        if !snapshot.denials.isEmpty {
            VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
                ForEach(snapshot.denials) { denial in
                    HexaStatusNote(
                        message: String(
                            format: l10n.s.spaceInventoryDeniedFormat,
                            Self.abbreviateHome(denial.url),
                            denialReasonText(denial.reason)
                        ),
                        icon: "exclamationmark.triangle.fill",
                        tone: .warning
                    )
                }
            }
        }

        if snapshot.isEmpty && !snapshot.cancelled && !isComputing {
            emptyState
        } else if !snapshot.entries.isEmpty {
            HairlineDivider()
            LazyVStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
                ForEach(Array(snapshot.entries.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 {
                        HairlineDivider()
                    }
                    DrilldownEntryRow(
                        entry: entry,
                        compact: compact,
                        strings: strings,
                        revealLabel: l10n.s.cleanerRevealInFinder,
                        partialLabel: l10n.s.spaceInventoryPartialMark,
                        onDrillInto: onDrillInto,
                        onRevealInFinder: onRevealInFinder,
                        onBridgeToCleaner: onBridgeToCleaner,
                        onBridgeToLargeFiles: onBridgeToLargeFiles,
                        onBridgeToLocalModels: onBridgeToLocalModels
                    )
                }
            }
        }
    }

    private var emptyState: some View {
        Text(strings.drilldownEmptyDirectory)
            .font(.hexa(.body))
            .foregroundStyle(HexaTheme.fgSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, HexaTheme.Spacing.xs)
    }

    // MARK: - Formatting helpers

    private func folderDisplayName(_ url: URL) -> String {
        let name = url.lastPathComponent
        return name.isEmpty ? url.path : name
    }

    fileprivate static func abbreviateHome(_ url: URL) -> String {
        let home = NSHomeDirectory()
        let path = url.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    fileprivate static func byteString(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct DrilldownEntryRow: View {
    let entry: SpaceDirectoryEntry
    let compact: Bool
    let strings: CleanerSpaceAndModelsFeatureStrings
    let revealLabel: String
    let partialLabel: String
    let onDrillInto: (URL) -> Void
    let onRevealInFinder: (URL) -> Void
    let onBridgeToCleaner: () -> Void
    let onBridgeToLargeFiles: (String) -> Void
    let onBridgeToLocalModels: () -> Void

    @FocusState private var isFocused: Bool
    @State private var isHovered = false

    private var displayName: String {
        let name = entry.url.lastPathComponent
        return name.isEmpty ? entry.url.path : name
    }

    private var minRowHeight: CGFloat {
        compact ? HexaTheme.Density.rowCompact : HexaTheme.Density.rowStandard
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
            HStack(spacing: HexaTheme.Spacing.s) {
                leadingView

                Text(CleanerSpaceDrilldownView.byteString(entry.size))
                    .font(.hexa(.data))
                    .foregroundStyle(HexaTheme.fgSecondary)
                    .monospacedDigit()

                HexaIconButton(
                    icon: "folder",
                    label: revealLabel,
                    variant: .small,
                    action: { onRevealInFinder(entry.url) }
                )
                .help(revealLabel)
            }

            if entry.partial || entry.actionHint != nil {
                HStack(spacing: HexaTheme.Spacing.s) {
                    if entry.partial {
                        HexaStateTag(partialLabel, kind: .warning)
                    }
                    if let hint = entry.actionHint {
                        bridgeButton(for: hint)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, HexaIconMetrics.label + HexaTheme.Spacing.s)
            }
        }
        .padding(.vertical, HexaTheme.Spacing.xs)
    }

    @ViewBuilder
    private var leadingView: some View {
        if entry.isDirectory {
            Button {
                onDrillInto(entry.url)
            } label: {
                HStack(spacing: HexaTheme.Spacing.s) {
                    HexaIcons.image("folder", size: HexaIconMetrics.label)
                        .foregroundStyle(isHovered ? HexaTheme.fgPrimary : HexaTheme.fgSecondary)
                    Text(displayName)
                        .font(.hexa(.body))
                        .foregroundStyle(HexaTheme.fgPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: HexaTheme.Spacing.xs)
                    HexaIcons.image("chevron.right", size: HexaIconMetrics.small)
                        .foregroundStyle(HexaTheme.fgTertiary)
                }
                .padding(.horizontal, HexaTheme.Spacing.xs)
                .frame(maxWidth: .infinity, minHeight: minRowHeight, alignment: .leading)
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: HexaTheme.Radius.control, style: .continuous)
                            .fill(HexaTheme.selectionBg.opacity(0.5))
                    }
                }
                .overlay {
                    if isFocused {
                        RoundedRectangle(cornerRadius: HexaTheme.Radius.control, style: .continuous)
                            .strokeBorder(HexaTheme.focusRing, lineWidth: 2)
                            .padding(HexaTheme.hairline)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: HexaTheme.Radius.control, style: .continuous))
            }
            .buttonStyle(.plain)
            .focused($isFocused)
            .onHover { isHovered = $0 }
            .accessibilityLabel("\(strings.drilldownOpenFolder): \(displayName)")
        } else {
            HStack(spacing: HexaTheme.Spacing.s) {
                HexaIcons.image("doc.text", size: HexaIconMetrics.label)
                    .foregroundStyle(HexaTheme.fgSecondary)
                    .accessibilityHidden(true)
                Text(displayName)
                    .font(.hexa(.body))
                    .foregroundStyle(HexaTheme.fgPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: HexaTheme.Spacing.xs)
            }
            .padding(.horizontal, HexaTheme.Spacing.xs)
            .frame(maxWidth: .infinity, minHeight: minRowHeight, alignment: .leading)
        }
    }

    @ViewBuilder
    private func bridgeButton(for hint: SpaceMapActionHint) -> some View {
        switch hint {
        case .cleaner:
            bridgeActionButton(title: strings.bridgeToCleanerButton, action: onBridgeToCleaner)
        case .largeFiles(let topFolder):
            bridgeActionButton(title: strings.bridgeToLargeFilesButton) {
                onBridgeToLargeFiles(topFolder)
            }
        case .localModels:
            bridgeActionButton(title: strings.bridgeToLocalModelsButton, action: onBridgeToLocalModels)
        }
    }

    private func bridgeActionButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: HexaTheme.Spacing.xs) {
                Text(title)
                    .font(.hexa(.label))
                    .lineLimit(1)
                HexaIcons.image("arrow.up.right", size: HexaIconMetrics.small)
                    .foregroundStyle(HexaTheme.fgSecondary)
            }
        }
        .buttonStyle(HexaActionButtonStyle())
        .controlSize(.small)
        .accessibilityLabel(title)
    }
}
