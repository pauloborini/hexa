// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import SwiftUI

/// Purely in-memory filter and sort bar for Large Files search results.
/// Never triggers disk scans or touches the filesystem.
struct CleanerLargeFilesFilterBar: View {
    let availableFolders: [String]
    @Binding var filter: LargeFiles.Filter
    let filteredCount: Int
    let totalCount: Int
    let filteredBytes: Int64
    var compact: Bool = false

    @ObservedObject private var l10n = L10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var strings: CleanerSpaceAndModelsFeatureStrings {
        FeatureStrings.cleanerSpaceAndModels(l10n.language)
    }

    private var hasActiveFilter: Bool {
        filter != LargeFiles.Filter()
    }

    private var displayedFolders: [String] {
        guard let selected = filter.topFolder, !availableFolders.contains(selected) else {
            return availableFolders
        }
        return [selected] + availableFolders
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? HexaTheme.Spacing.s : HexaTheme.Spacing.m) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: HexaTheme.Spacing.m) {
                    folderPicker
                    categoryPicker
                    sortPicker
                }

                VStack(alignment: .leading, spacing: HexaTheme.Spacing.s) {
                    HStack(alignment: .bottom, spacing: HexaTheme.Spacing.s) {
                        folderPicker
                        categoryPicker
                    }
                    sortPicker
                }
            }

            HairlineDivider()

            ViewThatFits(in: .horizontal) {
                HStack(spacing: HexaTheme.Spacing.s) {
                    counterLabel
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: HexaTheme.Spacing.xs)
                    if hasActiveFilter {
                        clearButton
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }

                VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
                    counterLabel
                        .fixedSize(horizontal: false, vertical: true)
                    if hasActiveFilter {
                        HStack {
                            Spacer(minLength: 0)
                            clearButton
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
            }
            .frame(minHeight: HexaTheme.Density.rowCompact)
        }
        .padding(compact ? HexaTheme.Spacing.m : HexaTheme.Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hexaSectionCard(padded: false)
    }

    // MARK: - Pickers

    private var folderPicker: some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
            Text(strings.filterFolderLabel)
                .font(.hexa(.micro))
                .foregroundStyle(HexaTheme.fgTertiary)
            Picker(strings.filterFolderLabel, selection: $filter.topFolder) {
                Text(strings.filterAllFolders).tag(String?.none)
                ForEach(displayedFolders, id: \.self) { folder in
                    Text(folder).tag(Optional(folder))
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityLabel(strings.filterFolderLabel)
        }
    }

    private var categoryPicker: some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
            Text(strings.filterTypeLabel)
                .font(.hexa(.micro))
                .foregroundStyle(HexaTheme.fgTertiary)
            Picker(strings.filterTypeLabel, selection: $filter.category) {
                Text(strings.filterAllTypes).tag(LargeFiles.FileTypeCategory?.none)
                ForEach(LargeFiles.FileTypeCategory.allCases) { category in
                    Text(strings.categoryLabel(for: category)).tag(Optional(category))
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityLabel(strings.filterTypeLabel)
        }
    }

    private var sortPicker: some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
            Text(strings.filterSortLabel)
                .font(.hexa(.micro))
                .foregroundStyle(HexaTheme.fgTertiary)
            Picker(strings.filterSortLabel, selection: $filter.sortOrder) {
                ForEach(LargeFiles.SortOrder.allCases) { order in
                    Text(strings.sortOrderLabel(for: order)).tag(order)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityLabel(strings.filterSortLabel)
        }
    }

    // MARK: - Footer

    private var counterLabel: some View {
        HStack(spacing: HexaTheme.Spacing.s) {
            HexaIcons.image("slider.horizontal.3", size: HexaIconMetrics.small)
                .foregroundStyle(HexaTheme.fgTertiary)
                .accessibilityHidden(true)

            Text(String(
                format: strings.filterCounterFormat,
                filteredCount,
                totalCount,
                Self.byteString(filteredBytes)
            ))
            .font(.hexa(.data))
            .foregroundStyle(HexaTheme.fgSecondary)
            .monospacedDigit()
        }
    }

    private var clearButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                filter = LargeFiles.Filter()
            }
        } label: {
            Label(strings.filterClearButton, hexaIcon: "xmark.circle.fill")
                .font(.hexa(.label))
                .lineLimit(1)
        }
        .buttonStyle(HexaActionButtonStyle())
        .controlSize(.small)
        .accessibilityLabel(strings.filterClearButton)
    }

    private static func byteString(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
