// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import AppKit
import SwiftUI

/// Detailed summary of items that could not be removed during a Cleaner run,
/// showing abbreviated paths, localized failure reasons, and a Full Disk Access
/// note when sandboxed container paths require that permission.
struct CleanerFailureNote: View {
    let items: [JunkCleaner.FailedItem]
    var compact: Bool = false

    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showAll = false
    @FocusState private var toggleFocus: Bool

    private static let defaultVisibleCount = 6

    var body: some View {
        if !items.isEmpty {
            let strings = FeatureStrings.cleanerManagement(l10n.language)
            let spacing = compact ? HexaTheme.Spacing.xs : HexaTheme.Spacing.s
            let visibleItems = showAll ? items : Array(items.prefix(Self.defaultVisibleCount))

            VStack(alignment: .leading, spacing: spacing) {
                VStack(alignment: .leading, spacing: spacing) {
                    HStack(spacing: HexaTheme.Spacing.s) {
                        HexaIcons.image("exclamationmark.triangle.fill", size: HexaIconMetrics.label)
                            .foregroundStyle(HexaTheme.statusWarning)
                            .accessibilityHidden(true)
                        Text(String(format: strings.failuresTitleFormat, items.count))
                            .font(.hexa(.label))
                            .foregroundStyle(HexaTheme.statusWarning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(String(format: strings.failuresTitleFormat, items.count))

                    ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            HairlineDivider()
                        }
                        failureRow(item, strings: strings)
                    }

                    if items.count > Self.defaultVisibleCount {
                        let remaining = items.count - Self.defaultVisibleCount
                        let toggleLabel = showAll
                            ? strings.failuresShowLess
                            : String(format: strings.failuresMoreFormat, remaining)
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                showAll.toggle()
                            }
                        } label: {
                            HStack(spacing: HexaTheme.Spacing.xs) {
                                Text(toggleLabel)
                                    .font(.hexa(.label))
                                    .foregroundStyle(HexaTheme.fgSecondary)
                                HexaIcons.image("chevron.right", size: HexaIconMetrics.small)
                                    .foregroundStyle(HexaTheme.fgSecondary)
                                    .rotationEffect(.degrees(showAll ? 90 : 0))
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, HexaTheme.Spacing.xs)
                            .frame(minHeight: HexaTheme.Density.rowCompact)
                            .overlay {
                                if toggleFocus {
                                    RoundedRectangle(cornerRadius: HexaTheme.Radius.control)
                                        .strokeBorder(HexaTheme.focusRing, lineWidth: 2)
                                        .padding(1)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .focused($toggleFocus)
                        .accessibilityLabel(toggleLabel)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(compact ? HexaTheme.Spacing.s : HexaTheme.Spacing.m)
                .hexaCardSurface(
                    increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
                )

                if !permissions.fullDiskAccess,
                   UninstallerSupport.failureNeedsFullDiskAccess(paths: items.map(\.url.path)) {
                    FullDiskAccessNote(compact: compact, reason: l10n.s.uninstallerFailedNeedsFDA)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func failureRow(
        _ item: JunkCleaner.FailedItem,
        strings: CleanerManagementFeatureStrings
    ) -> some View {
        let abbreviated = Self.abbreviatedPath(item.url.path)
        let displayName = item.url.lastPathComponent.isEmpty ? abbreviated : item.url.lastPathComponent
        let reasonText = strings.failureReasonText(for: item.failureReason)

        return VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
            Text(displayName)
                .font(.hexa(.label))
                .foregroundStyle(HexaTheme.fgPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(abbreviated)
                .font(.hexa(.label))
                .foregroundStyle(HexaTheme.fgTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(item.url.path)
            Text(reasonText)
                .font(.hexa(.label))
                .foregroundStyle(HexaTheme.fgSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(displayName), \(abbreviated), \(reasonText)")
    }

    /// Replaces the user's home directory prefix with `~` without touching
    /// unrelated substrings.
    static func abbreviatedPath(_ path: String, home: String = NSHomeDirectory()) -> String {
        guard !home.isEmpty else { return path }
        if path == home { return "~" }
        let normalizedHome = home.hasSuffix("/") ? home : home + "/"
        if path.hasPrefix(normalizedHome) {
            return "~/" + String(path.dropFirst(normalizedHome.count))
        }
        return path
    }
}

/// Discreet collapsible section showing recent persisted Cleaner runs with
/// source labels, relative timestamps, byte/item counts, and an on-demand clear action.
struct CleanerHistorySection: View {
    let entries: [OperationHistoryEntry]
    var compact: Bool = false
    let onClear: () -> Void

    @ObservedObject private var l10n = L10n.shared
    @State private var isExpanded = false

    private var maxVisibleEntries: Int { compact ? 5 : 10 }

    var body: some View {
        if !entries.isEmpty {
            let strings = FeatureStrings.cleanerManagement(l10n.language)

            HexaDisclosure(isExpanded: $isExpanded, indentsContent: false) {
                HStack(spacing: HexaTheme.Spacing.xs) {
                    HexaIcons.image("clock", size: HexaIconMetrics.label)
                        .foregroundStyle(HexaTheme.fgSecondary)
                        .accessibilityHidden(true)
                    Text(strings.recentHistoryTitle)
                        .font(.hexa(.label))
                        .foregroundStyle(HexaTheme.fgSecondary)
                        .lineLimit(1)
                    Text("\(entries.count)")
                        .font(.hexa(.micro))
                        .foregroundStyle(HexaTheme.fgTertiary)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(strings.recentHistoryTitle), \(entries.count)")
            } content: {
                historyContent(strings: strings)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func historyContent(strings: CleanerManagementFeatureStrings) -> some View {
        let rows = VStack(alignment: .leading, spacing: compact ? HexaTheme.Spacing.xs : HexaTheme.Spacing.s) {
            ForEach(Array(entries.prefix(maxVisibleEntries).enumerated()), id: \.element.id) { index, entry in
                if index > 0 {
                    HairlineDivider()
                }
                historyRow(entry, strings: strings)
            }
            HairlineDivider()
            HStack {
                Spacer(minLength: 0)
                Button(strings.clearHistoryButton, action: onClear)
                    .buttonStyle(HexaActionButtonStyle(variant: .secondary))
                    .controlSize(.small)
                    .accessibilityLabel(strings.clearHistoryButton)
            }
        }

        if compact {
            rows
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(HexaTheme.Spacing.s)
                .hexaCardSurface(
                    increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
                )
        } else {
            HexaCard {
                rows
            }
        }
    }

    private func historyRow(
        _ entry: OperationHistoryEntry,
        strings: CleanerManagementFeatureStrings
    ) -> some View {
        let sourceLabel = strings.historySourceLabel(for: entry.source)
        let timestampText = AppUninstaller.relativeTimestamp(for: entry.timestamp, language: l10n.language)
        let summaryText = strings.historySummary(
            removedCount: entry.removedCount,
            movedBytes: entry.movedBytes,
            freedBytes: entry.freedBytes,
            failedCount: entry.failedCount
        )
        let hasFailures = (entry.failedCount ?? 0) > 0

        return VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
            HStack(alignment: .center, spacing: HexaTheme.Spacing.s) {
                HexaStateTag(sourceLabel, kind: hasFailures ? .warning : .neutral)
                Spacer(minLength: HexaTheme.Spacing.xs)
                Text(timestampText)
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgTertiary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            Text(summaryText)
                .font(.hexa(.label))
                .monospacedDigit()
                .foregroundStyle(HexaTheme.fgSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = entry.detail, !detail.isEmpty {
                Text(detail)
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgTertiary)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, compact ? HexaTheme.Spacing.xs : 0)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(([sourceLabel, timestampText, summaryText] + [entry.detail].compactMap { $0 }).joined(separator: ", "))
    }
}

/// Settings section listing paths excluded from future Cleaner scans, allowing
/// per-item restoration or clearing the entire list with confirmation.
struct CleanerIgnoreListSettingsSection: View {
    let paths: [String]
    let onRestore: (String) -> Void
    let onClear: () -> Void
    let onAddItems: ([URL]) -> Void

    @ObservedObject private var l10n = L10n.shared
    @State private var confirmingClear = false

    var body: some View {
        let strings = FeatureStrings.cleanerManagement(l10n.language)

        HexaSection(strings.ignoreListSectionTitle) {
            VStack(alignment: .leading, spacing: HexaTheme.Spacing.m) {
                Text(strings.ignoreListCaption)
                    .hexaCaption()

                HairlineDivider()

                if paths.isEmpty {
                    HStack(spacing: HexaTheme.Spacing.s) {
                        HexaIcons.image("eye.slash", size: HexaIconMetrics.label)
                            .foregroundStyle(HexaTheme.fgTertiary)
                            .accessibilityHidden(true)
                        Text(strings.ignoreListEmpty)
                            .font(.hexa(.label))
                            .foregroundStyle(HexaTheme.fgTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(minHeight: HexaTheme.Density.rowCompact, alignment: .leading)
                    .accessibilityElement(children: .combine)

                    HStack {
                        Spacer(minLength: 0)
                        addButton(strings: strings)
                    }
                } else {
                    VStack(alignment: .leading, spacing: HexaTheme.Spacing.s) {
                        ForEach(Array(paths.enumerated()), id: \.offset) { index, path in
                            if index > 0 {
                                HairlineDivider()
                            }
                            ignoreRow(path: path, strings: strings)
                        }
                    }

                    HairlineDivider()

                    HStack(spacing: HexaTheme.Spacing.s) {
                        Spacer(minLength: 0)
                        addButton(strings: strings)
                        Button {
                            confirmingClear = true
                        } label: {
                            Label(strings.clearIgnoreListButton, hexaIcon: "trash")
                        }
                        .buttonStyle(HexaActionButtonStyle(variant: .secondary))
                        .controlSize(.small)
                        .accessibilityLabel(strings.clearIgnoreListButton)
                    }
                }
            }
        }
        .alert(strings.confirmClearIgnoreTitle, isPresented: $confirmingClear) {
            Button(l10n.s.uninstallerCancel, role: .cancel) {}
            Button(strings.clearIgnoreListButton, role: .destructive) {
                onClear()
            }
        } message: {
            Text(strings.confirmClearIgnoreMessage)
        }
    }

    private func addButton(strings: CleanerManagementFeatureStrings) -> some View {
        Button {
            presentAddPanel(strings)
        } label: {
            Label(strings.addItemsToIgnoreListButton, hexaIcon: "plus")
        }
        .buttonStyle(HexaActionButtonStyle(variant: .secondary))
        .controlSize(.small)
        .accessibilityLabel(strings.addItemsToIgnoreListButton)
    }

    private func presentAddPanel(_ strings: CleanerManagementFeatureStrings) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
        panel.prompt = strings.addItemsToIgnoreListButton
        guard panel.runModal() == .OK else { return }
        onAddItems(panel.urls)
    }

    private func ignoreRow(path: String, strings: CleanerManagementFeatureStrings) -> some View {
        let abbreviated = CleanerFailureNote.abbreviatedPath(path)

        return HStack(spacing: HexaTheme.Spacing.s) {
            HexaIcons.image("folder", size: HexaIconMetrics.label)
                .foregroundStyle(HexaTheme.fgSecondary)
                .accessibilityHidden(true)
            Text(abbreviated)
                .font(.hexa(.body))
                .foregroundStyle(HexaTheme.fgPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(path)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(abbreviated)
            Button {
                onRestore(path)
            } label: {
                Label(strings.restoreItemButton, hexaIcon: "arrow.uturn.backward")
            }
            .buttonStyle(HexaActionButtonStyle(variant: .secondary))
            .controlSize(.small)
            .accessibilityLabel("\(strings.restoreItemButton): \(abbreviated)")
        }
        .frame(minHeight: HexaTheme.Density.rowCompact)
    }
}
