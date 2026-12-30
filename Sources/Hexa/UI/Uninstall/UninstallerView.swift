// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import SwiftUI

/// The uninstaller, embedded as a Settings page: drop an app (or pick one),
/// review the leftover files it found with their sizes, then move the selected
/// ones to the Trash and see the space recovered.
struct UninstallerView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var uninstaller = AppUninstaller.shared
    @ObservedObject private var homebrew = HomebrewManager.shared
    @ObservedObject private var permissions = Permissions.shared
    @State private var dropTargeted = false
    @State private var showingAppPicker = false
    @State private var pendingHomebrewRemoval: AppUninstaller.HomebrewRemovalConfirmation?
    @State private var pendingQuit: AppUninstaller.QuitConfirmation?
    @State private var showHomebrewDetails = false
    @State private var showRecentHistory = false

    private var evidenceStrings: UninstallerEvidenceFeatureStrings {
        FeatureStrings.uninstallerEvidence(l10n.language)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { uninstaller.refreshHistory() }
            .alert(l10n.s.homebrewConfirmUninstallTitle,
                   isPresented: Binding(get: { pendingHomebrewRemoval != nil },
                                        set: { if !$0 { pendingHomebrewRemoval = nil } }),
                   presenting: pendingHomebrewRemoval) { confirmation in
                Button(l10n.s.uninstallerCancel, role: .cancel) {}
                Button(l10n.s.homebrewUninstall, role: .destructive) {
                    pendingHomebrewRemoval = nil
                    uninstaller.removeSelectedWithHomebrew(confirmation: confirmation)
                }
            } message: { confirmation in
                Text(confirmation.message(l10n.s))
            }
            .alert(l10n.s.uninstallerQuitTitle,
                   isPresented: Binding(get: { pendingQuit != nil },
                                        set: { if !$0 { pendingQuit = nil } }),
                   presenting: pendingQuit) { review in
                Button(l10n.s.uninstallerCancel, role: .cancel) { pendingQuit = nil }
                Button(l10n.s.uninstallerQuitAndRemove, role: .destructive) {
                    pendingQuit = nil
                    uninstaller.removeSelected(review: review)
                }
            } message: { review in
                Text(String(format: l10n.s.uninstallerQuitBodyFormat, review.names))
            }
            .alert(l10n.s.uninstallerForceQuitTitle,
                   isPresented: Binding(get: { uninstaller.pendingForceQuit != nil },
                                        set: { if !$0 { uninstaller.keepRunningApps() } }),
                   presenting: uninstaller.pendingForceQuit) { confirmation in
                Button(l10n.s.uninstallerCancel, role: .cancel) { uninstaller.keepRunningApps() }
                Button(l10n.s.uninstallerForceQuitAndRemove, role: .destructive) {
                    uninstaller.forceQuitAndRemove(confirmation)
                }
            } message: { confirmation in
                Text(String(format: l10n.s.uninstallerForceQuitBodyFormat, confirmation.review.names))
            }
    }

    @ViewBuilder
    private var content: some View {
        switch uninstaller.phase {
        case .empty: emptyState
        case .scanning: busyState(l10n.s.uninstallerScanning)
        case .results: resultsState
        case .removing: busyState(l10n.s.uninstallerRemoving)
        case let .done(movedToTrash, freedPermanently, failed):
            doneState(movedToTrash: movedToTrash, freedPermanently: freedPermanently, failed: failed)
        }
    }

    // MARK: Empty / drop

    private var emptyState: some View {
        OverlayScrollView {
            VStack(alignment: .leading, spacing: HexaTheme.Spacing.xxl) {
                HexaCard {
                    VStack(alignment: .leading, spacing: HexaTheme.Spacing.m) {
                        dropZone
                        if let error = uninstaller.errorMessage, !error.isEmpty {
                            HexaStatusNote(message: error, icon: "exclamationmark.triangle.fill")
                        }
                        Text(l10n.s.uninstallerEmptyNote)
                            .font(.hexa(.label))
                            .foregroundStyle(HexaTheme.fgTertiary)
                        if !permissions.fullDiskAccess {
                            HairlineDivider()
                            FullDiskAccessNote()
                        }
                    }
                }
                if !uninstaller.recentHistory.isEmpty {
                    recentHistorySection
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, HexaTheme.Spacing.xxl)
            .padding(.bottom, HexaTheme.Spacing.pageGap)
        }
        .sheet(isPresented: $showingAppPicker) {
            AppPickerView(allowsMultipleSelection: true,
                          title: l10n.s.uninstallerPickerMultiTitle,
                          onCancel: {
                              showingAppPicker = false
                          },
                          onSelect: { url in
                              showingAppPicker = false
                              uninstaller.select(appURL: url)
                          },
                          onSelectMultiple: { urls in
                              showingAppPicker = false
                              uninstaller.select(appURLs: urls)
                          },
                          loadApps: { UninstallerSupport.offeredApplications() })
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            return uninstaller.select(appURLs: UninstallerSupport.droppedSelectionURLs(urls))
        } isTargeted: { dropTargeted = $0 }
    }

    private var recentHistorySection: some View {
        HexaDisclosure(isExpanded: $showRecentHistory, indentsContent: false) {
            HStack(spacing: HexaTheme.Spacing.xs) {
                HexaIcons.image("clock.arrow.circlepath", size: HexaIconMetrics.label)
                    .foregroundStyle(HexaTheme.fgSecondary)
                Text(evidenceStrings.recentHistoryTitle)
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgSecondary)
                Text("\(uninstaller.recentHistory.count)")
                    .font(.hexa(.micro))
                    .foregroundStyle(HexaTheme.fgTertiary)
                    .monospacedDigit()
            }
            .accessibilityLabel(evidenceStrings.recentHistoryTitle)
        } content: {
            HexaCard {
                VStack(alignment: .leading, spacing: HexaTheme.Spacing.s) {
                    ForEach(Array(uninstaller.recentHistory.prefix(10).enumerated()), id: \.element.id) { index, entry in
                        if index > 0 {
                            HairlineDivider()
                        }
                        historyRow(entry)
                    }
                    HairlineDivider()
                    HStack {
                        Spacer(minLength: 0)
                        Button(evidenceStrings.clearHistoryButton) {
                            uninstaller.clearHistory()
                        }
                        .buttonStyle(HexaActionButtonStyle())
                        .controlSize(.small)
                        .accessibilityLabel(evidenceStrings.clearHistoryButton)
                    }
                }
            }
        }
    }

    private func historyRow(_ entry: OperationHistoryEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: HexaTheme.Spacing.s) {
            VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
                Text(entry.title)
                    .font(.hexa(.body))
                    .foregroundStyle(HexaTheme.fgPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(evidenceStrings.historySummary(
                    removedCount: entry.removedCount,
                    movedBytes: entry.movedBytes,
                    freedBytes: entry.freedBytes,
                    failedCount: entry.failedCount
                ))
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: HexaTheme.Spacing.s)
            Text(AppUninstaller.relativeTimestamp(for: entry.timestamp, language: l10n.language))
                .font(.hexa(.label))
                .foregroundStyle(HexaTheme.fgTertiary)
                .lineLimit(1)
        }
    }

    private var dropZone: some View {
        HStack(spacing: HexaTheme.Spacing.m) {
            HexaIcons.image("arrow.down.app", size: 16)
                .foregroundStyle(dropTargeted ? HexaTheme.fgPrimary : HexaTheme.fgSecondary)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
                Text(l10n.s.uninstallerDropTitle)
                    .font(.hexa(.body))
                    .foregroundStyle(HexaTheme.fgPrimary)
                Text(l10n.s.uninstallerDropSubtitle)
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgSecondary)
            }
            Spacer(minLength: 0)
            Button(l10n.s.uninstallerChoose) { choose() }
                .buttonStyle(HexaActionButtonStyle())
                .controlSize(.regular)
        }
        .padding(HexaTheme.Spacing.m)
        .background(
            RoundedRectangle(cornerRadius: HexaTheme.Radius.panel, style: .continuous)
                .strokeBorder(
                    dropTargeted ? HexaTheme.fgPrimary : HexaTheme.borderHairline,
                    style: StrokeStyle(lineWidth: 1, dash: dropTargeted ? [6, 4] : [])
                )
                .background(
                    RoundedRectangle(cornerRadius: HexaTheme.Radius.panel, style: .continuous)
                        .fill(dropTargeted ? HexaTheme.fgPrimary.opacity(0.06) : HexaTheme.surfaceInset)
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: HexaTheme.Radius.panel, style: .continuous))
        .onTapGesture { choose() }
    }

    // MARK: Busy

    private func busyState(_ message: String) -> some View {
        HexaBusyState(
            variant: .workspace,
            message: message,
            actionTitle: uninstaller.phase == .scanning ? l10n.s.uninstallerCancel : nil,
            action: uninstaller.phase == .scanning ? { uninstaller.reset() } : nil
        ) {
            if let target = uninstaller.target {
                HStack(spacing: HexaTheme.Spacing.s) {
                    Image(nsImage: target.icon).resizable().frame(width: 18, height: 18)
                    Text(uninstaller.targets.map(\.name).joined(separator: ", ")).font(.hexa(.body))
                        .lineLimit(2)
                }
            }
        }
    }

    // MARK: Results

    private var resultsState: some View {
        VStack(spacing: 0) {
            targetHeader
            if !uninstaller.items.isEmpty {
                selectionBar
            }
            HairlineDivider()
                .padding(.horizontal, HexaTheme.Spacing.xxl)
            OverlayScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(AppUninstaller.Category.allCases, id: \.self) { category in
                        let group = uninstaller.items.filter { $0.category == category }
                        if !group.isEmpty {
                            Section {
                                ForEach(group) { item in row(item) }
                            } header: {
                                sectionTitle(label(for: category))
                                    .padding(.top, HexaTheme.Spacing.s)
                                    .padding(.bottom, HexaTheme.Spacing.xs)
                            }
                        }
                    }
                }
                .padding(.horizontal, HexaTheme.Spacing.xxl)
                .padding(.bottom, HexaTheme.Spacing.pageGap)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HairlineDivider()
                .padding(.horizontal, HexaTheme.Spacing.xxl)
            removalNotices
            if let issue = evidenceStrings.scanWarning(uninstaller.scanIssues) {
                HexaStatusNote(message: issue, icon: "exclamationmark.triangle.fill")
            }
            if let error = uninstaller.errorMessage, !error.isEmpty {
                HexaStatusNote(message: error, icon: "exclamationmark.triangle.fill")
            }
            homebrewStatus
            footer
        }
    }

    private var selectionBar: some View {
        HStack(spacing: HexaTheme.Spacing.s) {
            Button(l10n.s.menuSelectAll) { uninstaller.selectAll() }
                .disabled(uninstaller.selectionLocked || uninstaller.items.allSatisfy(\.include))
            Button(l10n.s.uninstallerClearSelection) { uninstaller.selectNone() }
                .disabled(uninstaller.selectionLocked || !uninstaller.items.contains(where: \.include))
            Spacer(minLength: 0)
        }
        .buttonStyle(.link)
        .font(.hexa(.label))
        .padding(.horizontal, HexaTheme.Spacing.xxl)
        .padding(.bottom, HexaTheme.Spacing.s)
    }

    private var targetHeader: some View {
        HStack(spacing: HexaTheme.Spacing.m) {
            if let target = uninstaller.target {
                Image(nsImage: target.icon).resizable().frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
                    Text(uninstaller.targets.map(\.name).joined(separator: ", ")).font(.hexa(.heading))
                        .lineLimit(1)
                    Text(uninstaller.targets.count == 1
                         ? (target.bundleID ?? target.url.path)
                         : uninstaller.targets.map { $0.bundleID ?? $0.url.path }.joined(separator: ", "))
                        .font(.hexa(.label)).foregroundStyle(HexaTheme.fgSecondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: HexaTheme.Spacing.xs) {
                Text(Self.byteString(uninstaller.totalSize))
                    .font(.hexa(.heading))
                Text(l10n.s.uninstallerFoundTitle).font(.hexa(.micro)).foregroundStyle(HexaTheme.fgSecondary)
            }
            HexaIconButton(icon: "xmark.circle.fill",
                           label: l10n.s.uninstallerCancel,
                           variant: .regular,
                           action: { uninstaller.reset() })
                .disabled(uninstaller.isRemovingWithHomebrew)
        }
        .padding(.vertical, HexaTheme.Spacing.l)
        .padding(.horizontal, HexaTheme.Spacing.xxl)
    }

    private func row(_ item: AppUninstaller.Leftover) -> some View {
        let evidence = AppUninstaller.formattedEvidence(for: item, strings: evidenceStrings)
        return HStack(spacing: HexaTheme.Spacing.s) {
            Toggle("", isOn: includeBinding(item))
                .disabled(uninstaller.selectionLocked)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .accessibilityLabel(item.name)
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable().frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
                Text(item.name).font(.hexa(.body)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: HexaTheme.Spacing.xs) {
                    if item.confidence == .related {
                        Label(l10n.s.cleanerOptionalSection, hexaIcon: "questionmark.circle")
                            .foregroundStyle(HexaTheme.statusWarning)
                    }
                    Text(uninstaller.targets.count > 1 && item.targetName != nil
                         ? "\(item.targetName ?? "") · \(prettyPath(item.url))"
                         : prettyPath(item.url))
                        .foregroundStyle(HexaTheme.fgTertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .font(.hexa(.label))
                Text(evidence)
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(evidence)
                if UninstallerSupport.isHiddenHomeRoot(item.url, home: NSHomeDirectory()) {
                    Text(l10n.s.uninstallerHiddenHomeLegend)
                        .font(.hexa(.label))
                        .foregroundStyle(HexaTheme.fgSecondary)
                }
            }
            Spacer()
            HexaIconButton(icon: "folder",
                           label: l10n.s.cleanerRevealInFinder,
                           variant: .small,
                           action: { NSWorkspace.shared.activateFileViewerSelecting([item.url]) })
                .help(l10n.s.cleanerRevealInFinder)
            Text(Self.byteString(item.size))
                .font(.hexa(.label)).foregroundStyle(HexaTheme.fgSecondary)
                .monospacedDigit()
        }
        .padding(.vertical, 2) // geometria de plataforma (spec §4): densidade de linha de lista
    }

    private var footer: some View {
        HexaResultsFooter(
            horizontalPadding: HexaTheme.Spacing.xxl,
            secondaryTitle: l10n.s.uninstallerCancel,
            secondaryAction: { uninstaller.reset() },
            secondaryDisabled: uninstaller.isRemovingWithHomebrew,
            primaryTitle: removeButtonTitle,
            primaryAction: {
                if !uninstaller.selectedHomebrewPackages.isEmpty {
                    if let confirmation = uninstaller.homebrewRemovalConfirmation {
                        pendingHomebrewRemoval = confirmation
                    } else {
                        uninstaller.reportInvalidHomebrewConfirmation()
                    }
                } else {
                    let review = uninstaller.quitConfirmation
                    if review.apps.isEmpty {
                        uninstaller.removeSelected(review: review)
                    } else {
                        pendingQuit = review
                    }
                }
            },
            primaryDisabled: uninstaller.selectionLocked || !uninstaller.items.contains(where: \.include)
                             || (!uninstaller.selectedHomebrewPackages.isEmpty && homebrew.isBusy)
        ) {
            VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
                Text(String(format: l10n.s.uninstallerSelectedFormat,
                            uninstaller.items.filter(\.include).count, uninstaller.items.count))
                    .font(.hexa(.body))
                Text(Self.byteString(uninstaller.selectedSize))
                    .font(.hexa(.label)).foregroundStyle(HexaTheme.fgSecondary)
            }
        }
    }

    private var removeButtonTitle: String {
        uninstaller.selectedHomebrewPackages.isEmpty ? l10n.s.uninstallerRemove : l10n.s.homebrewUninstall
    }

    @ViewBuilder
    private var removalNotices: some View {
        if uninstaller.removalNotices.contains(.systemExtension) {
            HexaStatusNote(message: l10n.s.uninstallerSystemExtensionNote,
                           icon: "exclamationmark.triangle.fill")
                .padding(.horizontal, HexaTheme.Spacing.xxl)
                .padding(.vertical, HexaTheme.Spacing.s)
        }
        if uninstaller.removalNotices.contains(.loginItem) {
            HexaStatusNote(message: l10n.s.uninstallerLoginItemNote,
                           icon: "exclamationmark.triangle.fill")
                .padding(.horizontal, HexaTheme.Spacing.xxl)
                .padding(.vertical, HexaTheme.Spacing.s)
        }
    }

    @ViewBuilder
    private var homebrewStatus: some View {
        let packages = uninstaller.selectedHomebrewPackages
        if !packages.isEmpty {
            let packageIDs = Set(packages.map(\.id))
            if let status = homebrew.operationStatus,
               status.action == .uninstall,
               !packageIDs.isDisjoint(with: Set(status.packages.map(\.id))) {
                HomebrewOperationStatusView(status: status,
                                            log: homebrew.log,
                                            terminalFallbackCommand: homebrew.terminalFallbackCommand,
                                            compact: false,
                                            showDetails: $showHomebrewDetails,
                                            onCancel: homebrew.cancelOperation,
                                            onClear: homebrew.clearLog,
                                            onOpenTerminal: uninstaller.openTerminalFallback)
                    .padding(.vertical, HexaTheme.Spacing.m)
                    .padding(.horizontal, HexaTheme.Spacing.xxl)
                if let tap = homebrew.untrustedTap {
                    HomebrewTrustCard(tap: tap)
                        .padding(.horizontal, HexaTheme.Spacing.xxl)
                        .padding(.bottom, HexaTheme.Spacing.m)
                }
                if let error = homebrew.errorMessage, uninstaller.errorMessage == nil, !error.isEmpty {
                    HexaStatusNote(message: error, icon: "exclamationmark.triangle.fill")
                        .padding(.horizontal, HexaTheme.Spacing.xxl)
                        .padding(.bottom, HexaTheme.Spacing.m)
                }
            } else {
                Label(String(format: l10n.s.uninstallerHomebrewPackageFormat,
                             packages.map(\.displayName).joined(separator: ", ")),
                      hexaIcon: "shippingbox")
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgSecondary)
                    .padding(.horizontal, HexaTheme.Spacing.xxl)
                    .padding(.vertical, HexaTheme.Spacing.s)
            }
            if uninstaller.homebrewAwaitingTerminal {
                Button(l10n.s.uninstallerTerminalContinue) {
                    uninstaller.continueAfterTerminal()
                }
                .buttonStyle(HexaActionButtonStyle())
                .padding(.horizontal, HexaTheme.Spacing.xxl)
                .padding(.bottom, HexaTheme.Spacing.m)
            }
            HairlineDivider()
                .padding(.horizontal, HexaTheme.Spacing.xxl)
        }
    }

    // MARK: Done

    private func doneState(movedToTrash: Int64, freedPermanently: Int64,
                           failed: [AppUninstaller.Leftover]) -> some View {
        VStack(spacing: HexaTheme.Spacing.l) {
            Spacer()
            HexaIcons.image(UninstallerSupport.doneSymbol(hasLeftovers: !failed.isEmpty), size: 54)
                .foregroundStyle(failed.isEmpty ? HexaTheme.statusOk : HexaTheme.statusWarning)
            Text(l10n.s.uninstallerDoneTitle).font(.hexa(.display(20)))
            if movedToTrash > 0 {
                Text(String(format: l10n.s.movedToTrashFormat, Self.byteString(movedToTrash)))
                    .font(.hexa(.body)).foregroundStyle(HexaTheme.fgSecondary)
            }
            if freedPermanently > 0 {
                Text(String(format: l10n.s.freedPermanentlyFormat, Self.byteString(freedPermanently)))
                    .font(.hexa(.body)).foregroundStyle(HexaTheme.fgSecondary)
            }
            if !failed.isEmpty {
                UninstallFailureNote(items: failed).frame(width: 360)
                Button(evidenceStrings.reviewFailed) { uninstaller.retryFailed() }
                    .buttonStyle(HexaActionButtonStyle())
            }
            Button(l10n.s.uninstallerAnother) { uninstaller.reset() }
                .controlSize(.large)
                .buttonStyle(HexaActionButtonStyle())
                .padding(.top, HexaTheme.Spacing.xs)
            Spacer()
        }
        .padding(HexaTheme.Spacing.xxl)
    }

    // MARK: Helpers

    private func includeBinding(_ item: AppUninstaller.Leftover) -> Binding<Bool> {
        Binding(
            get: { uninstaller.items.first(where: { $0.id == item.id })?.include ?? false },
            set: { uninstaller.setInclude($0, for: item.id) }
        )
    }

    private func choose() {
        uninstaller.clearErrorMessage()
        showingAppPicker = true
    }

    private func prettyPath(_ url: URL) -> String {
        url.deletingLastPathComponent().path
            .replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private func label(for category: AppUninstaller.Category) -> String {
        switch category {
        case .app: return l10n.s.uninstallerCatApp
        case .support: return l10n.s.uninstallerCatSupport
        case .caches: return l10n.s.uninstallerCatCaches
        case .preferences: return l10n.s.uninstallerCatPreferences
        case .containers: return l10n.s.uninstallerCatContainers
        case .logs: return l10n.s.uninstallerCatLogs
        case .state: return l10n.s.uninstallerCatState
        case .other: return l10n.s.uninstallerCatOther
        }
    }

    private static func byteString(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
