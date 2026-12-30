// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import AppKit
import Foundation
import ServiceManagement
import SwiftUI

/// Startup Manager, embedded in the workspace: an on-demand inventory of
/// the user and system launchd roots. The first visit loads the inventory.
/// Later visits keep the result until a new scan is requested. System items are listed
/// read-only and only the user's own items can be disabled or restored,
/// always behind the destructive confirmation below.
struct StartupManagerView: View {
    @ObservedObject private var service = StartupManagerService.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var pendingAction: PendingAction?
    @State private var expandedIDs: Set<String> = []

    private var strings: StartupManagerFeatureStrings {
        FeatureStrings.startupManager(l10n.language)
    }

    private enum PendingAction {
        case disable(StartupEntry)
        case restore(StartupEntry)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            HairlineDivider()
                .padding(.horizontal, HexaTheme.Spacing.xxl)
            if service.phase == .failed && !service.entries.isEmpty {
                staleNoteBar
            }
            if service.lastActionError != nil {
                actionErrorNote
            }
            content
            HairlineDivider()
                .padding(.horizontal, HexaTheme.Spacing.xxl)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            if service.phase == .idle { await service.refresh(userRequested: false) }
        }
        .alert(alertTitle,
               isPresented: Binding(get: { pendingAction != nil },
                                     set: { if !$0 { pendingAction = nil } }),
               presenting: pendingAction) { action in
            Button(l10n.s.uninstallerCancel, role: .cancel) {}
            Button(confirmButtonTitle(action), role: .destructive) {
                perform(action)
                pendingAction = nil
            }
        } message: { action in
            Text(alertMessage(for: action))
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.s) {
            HStack(spacing: HexaTheme.Spacing.s) {
                HexaIcons.image("magnifyingglass").foregroundStyle(HexaTheme.fgSecondary)
                TextField(strings.searchPlaceholder, text: $service.query)
                    .textFieldStyle(.plain)
                    .layoutPriority(1)
                Spacer(minLength: HexaTheme.Spacing.s)
                Text(String(format: strings.itemCountFormat, service.filteredEntries.count))
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(HexaTheme.Spacing.s)
            .background(HexaTheme.surfaceInset,
                          in: RoundedRectangle(cornerRadius: HexaTheme.Radius.control))

            HStack(spacing: HexaTheme.Spacing.s) {
                HexaSegmentControl([
                    (StartupScopeFilter.all, strings.filterAll),
                    (StartupScopeFilter.user, strings.filterUser),
                    (StartupScopeFilter.system, strings.filterSystem),
                    (StartupScopeFilter.orphans, strings.filterOrphans),
                    (StartupScopeFilter.disabled, strings.filterDisabled)
                ], selection: $service.scopeFilter)
                Spacer(minLength: HexaTheme.Spacing.s)
                Button(strings.scanButton) {
                    Task { await service.refresh() }
                }
                .buttonStyle(HexaActionButtonStyle())
                .controlSize(.small)
                .disabled(!service.canChangeInventory)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.vertical, HexaTheme.Spacing.l)
        .padding(.horizontal, HexaTheme.Spacing.xxl)
    }

    // MARK: Notes

    /// A failed re-scan keeps the previous rows on screen and says they
    /// are old, instead of blanking a list the user is still reading.
    private var staleNoteBar: some View {
        HStack(spacing: HexaTheme.Spacing.s) {
            HexaStatusNote(message: [unavailableRootsNote, strings.staleNote].compactMap { $0 }.joined(separator: "\n"),
                           icon: "exclamationmark.triangle", tone: .neutral)
            Spacer(minLength: HexaTheme.Spacing.s)
            Button(strings.retryLoad) {
                Task { await service.refresh() }
            }
            .buttonStyle(HexaActionButtonStyle())
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, HexaTheme.Spacing.xxl)
        .padding(.vertical, HexaTheme.Spacing.s)
    }

    private var unavailableRootsNote: String? {
        guard !service.unavailableRoots.isEmpty else { return nil }
        return String(format: strings.unavailableRootsFormat, service.unavailableRoots.joined(separator: ", "))
    }

    /// The service clears `lastActionError` when the next action starts,
    /// so this note goes away on its own after the next attempt.
    private var actionErrorNote: some View {
        let message = service.lastActionError == .incompleteTransition
            ? strings.incompleteTransitionMessage : strings.actionFailedMessage
        return HexaStatusNote(message: strings.actionFailedTitle + ". " + message,
                       icon: "exclamationmark.triangle", tone: .warning)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, HexaTheme.Spacing.xxl)
            .padding(.vertical, HexaTheme.Spacing.s)
    }

    // MARK: States

    @ViewBuilder
    private var content: some View {
        if service.entries.isEmpty {
            switch service.phase {
            case .scanning, .idle:
                HexaBusyState(variant: .workspace, message: strings.scanningMessage)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded:
                emptyState
            case .failed:
                loadFailureState
            }
        } else if service.filteredEntries.isEmpty {
            if trimmedQuery.isEmpty {
                emptyScopeState
            } else {
                noResultsState()
            }
        } else {
            list
        }
    }

    private var trimmedQuery: String {
        service.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var emptyState: some View {
        VStack(spacing: HexaTheme.Spacing.s) {
            HexaIcons.image("magnifyingglass", size: 25).foregroundStyle(HexaTheme.fgTertiary)
            Text(strings.emptyStateTitle)
                .font(.hexa(.body)).foregroundStyle(HexaTheme.fgSecondary)
            Text(strings.emptyStateMessage)
                .font(.hexa(.label)).foregroundStyle(HexaTheme.fgTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, HexaTheme.Spacing.xxl)
    }

    private func noResultsState() -> some View {
        VStack(spacing: HexaTheme.Spacing.s) {
            HexaIcons.image("magnifyingglass", size: 25).foregroundStyle(HexaTheme.fgTertiary)
            Text(strings.noResultsTitle)
                .font(.hexa(.body)).foregroundStyle(HexaTheme.fgSecondary)
            Text(strings.noResultsMessage)
                .font(.hexa(.label)).foregroundStyle(HexaTheme.fgTertiary)
                .multilineTextAlignment(.center)
            Button(strings.clearSearch) { service.query = "" }
                .buttonStyle(HexaActionButtonStyle())
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, HexaTheme.Spacing.xxl)
    }

    private var emptyScopeState: some View {
        VStack(spacing: HexaTheme.Spacing.s) {
            HexaIcons.image("magnifyingglass", size: 25).foregroundStyle(HexaTheme.fgTertiary)
            Text(strings.emptyScopeTitle)
                .font(.hexa(.body)).foregroundStyle(HexaTheme.fgSecondary)
            Text(strings.emptyScopeMessage)
                .font(.hexa(.label)).foregroundStyle(HexaTheme.fgTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, HexaTheme.Spacing.xxl)
    }

    private var loadFailureState: some View {
        VStack(spacing: HexaTheme.Spacing.m) {
            HexaIcons.image("exclamationmark.triangle", size: 25)
                .foregroundStyle(HexaTheme.fgTertiary)
            Text(strings.loadFailedTitle)
                .font(.hexa(.body)).foregroundStyle(HexaTheme.fgSecondary)
            HexaStatusNote(message: unavailableRootsNote ?? strings.loadFailedMessage, icon: nil, tone: .neutral)
                .multilineTextAlignment(.center)
            Button(strings.retryLoad) {
                Task { await service.refresh() }
            }
            .buttonStyle(HexaActionButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, HexaTheme.Spacing.xxl)
    }

    // MARK: List

    private var list: some View {
        ScrollViewReader { proxy in
            OverlayScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(service.filteredEntries) { entry in
                        entryRow(entry).id(entry.id)
                    }
                }
                .padding(.horizontal, HexaTheme.Spacing.xxl)
                .padding(.bottom, HexaTheme.Spacing.pageGap)
            }
            .onChange(of: service.revealID, initial: true) { _, id in
                guard let id else { return }
                proxy.scrollTo(id, anchor: .center)
                service.revealID = nil
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func entryRow(_ entry: StartupEntry) -> some View {
        let isActing = service.actingID == entry.id
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
            HStack(alignment: .top, spacing: HexaTheme.Spacing.s) {
                VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
                    HStack(spacing: HexaTheme.Spacing.xs) {
                        Text(displayName(for: entry))
                            .font(.hexa(.body))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        tags(for: entry)
                    }
                    Text(caption(for: entry))
                        .font(.hexa(.label))
                        .foregroundStyle(HexaTheme.fgTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                rowActions(entry, isActing: isActing)
            }
            if isActing {
                HStack(spacing: HexaTheme.Spacing.xs) {
                    ProgressView().controlSize(.small)
                    Text(strings.actingMessage)
                        .font(.hexa(.label)).foregroundStyle(HexaTheme.fgSecondary)
                }
            }
            HexaDisclosure(isExpanded: expandedBinding(for: entry)) {
                Text(entry.item.plistURL.lastPathComponent)
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } content: {
                detail(for: entry)
                    .task(id: service.statusRefreshRevision) {
                        guard entry.item.domain == .userAgents else { return }
                        await service.refreshStatus(for: entry.id)
                    }
            }
        }
        .padding(.vertical, HexaTheme.Spacing.s)
        .contentShape(Rectangle())
    }

    private func expandedBinding(for entry: StartupEntry) -> Binding<Bool> {
        Binding(
            get: { expandedIDs.contains(entry.id) },
            set: { newValue in
                if newValue {
                    expandedIDs.insert(entry.id)
                } else {
                    expandedIDs.remove(entry.id)
                }
            })
    }

    @ViewBuilder
    private func tags(for entry: StartupEntry) -> some View {
        HStack(spacing: HexaTheme.Spacing.xs) {
            switch entry.classification {
            case .orphan:
                HexaStateTag(strings.tagOrphan)
            case .undecidable:
                HexaStateTag(strings.tagUndecidable)
            case .protected:
                HexaStateTag(strings.tagProtected)
            case .normal:
                EmptyView()
            }
            if entry.item.isDisabledByHexa {
                HexaStateTag(strings.tagDisabled)
            }
            if entry.item.parseFailed {
                HexaStateTag(strings.tagParseFailed)
            }
        }
    }

    private func rowActions(_ entry: StartupEntry, isActing: Bool) -> some View {
        HStack(spacing: HexaTheme.Spacing.s) {
            if canDisable(entry) {
                Button(strings.disableButton) {
                    pendingAction = .disable(entry)
                }
                .disabled(!service.canChangeInventory)
            } else if canRestore(entry) {
                Button(strings.restoreButton) {
                    pendingAction = .restore(entry)
                }
                .disabled(!service.canChangeInventory)
            }
            HexaAccessButton(icon: "folder", title: strings.revealInFinder) {
                NSWorkspace.shared.activateFileViewerSelecting([entry.item.plistURL])
            }
        }
        .buttonStyle(HexaActionButtonStyle())
        .controlSize(.small)
        .disabled(isActing)
        .fixedSize(horizontal: true, vertical: false)
    }

    /// Write actions exist only in the user's own domain: system items
    /// are listed read-only and never gain a disable or restore button.
    private func canDisable(_ entry: StartupEntry) -> Bool {
        entry.item.identity != nil && StartupPlanner.disablePlan(
            for: entry.item, classification: entry.classification, uid: getuid()) != nil
    }

    private func canRestore(_ entry: StartupEntry) -> Bool {
        entry.item.identity != nil && StartupPlanner.restorePlan(for: entry.item) != nil
    }

    // MARK: Detail

    @ViewBuilder
    private func detail(for entry: StartupEntry) -> some View {
        let item = entry.item
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
            HexaKeyValueRow(label: domainText(for: entry), value: item.plistURL.path)
            ForEach(item.executables, id: \.self) { executable in
                Text(executable)
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HexaKeyValueRow(label: strings.detailRunAtLoad,
                            value: item.runAtLoad ? strings.valueYes : strings.valueNo)
            HexaKeyValueRow(label: strings.detailKeepAlive, value: keepAliveText(item.keepAlive))
            if let calendar = item.calendar {
                HexaKeyValueRow(label: strings.detailStartCalendar, value: calendarText(calendar))
            }
            if let startInterval = item.startInterval {
                HexaKeyValueRow(label: strings.detailStartInterval,
                                value: String(format: "%.0f", startInterval))
            }
            if item.disabledInPlist {
                HexaKeyValueRow(label: strings.tagDisabled, value: nil)
            }
            if item.domain == .userAgents {
                let (label, code) = statusText(for: entry.jobStatus)
                HexaKeyValueRow(label: label, value: code.map { String(format: strings.lastExitCodeFormat, $0) })
            }
        }
    }

    private func keepAliveText(_ keepAlive: StartupKeepAlive) -> String {
        switch keepAlive {
        case .disabled: return strings.valueNo
        case .enabled: return strings.valueYes
        case .conditions(let fields):
            return fields.isEmpty ? strings.keepAliveConditional : fields.joined(separator: ", ")
        }
    }

    private func calendarText(_ calendar: StartupCalendar) -> String {
        switch calendar {
        case .fields(let fields): return fields.joined(separator: ", ")
        case .scheduleCount(let count): return String(format: strings.scheduleCountFormat, count)
        case .scheduled: return strings.calendarScheduled
        }
    }

    private func statusText(for status: StartupJobStatus?) -> (String, Int?) {
        switch status {
        case .loaded(let details):
            let label: String
            switch details.state {
            case "running": label = strings.statusRunning
            case "waiting", "not running", "spawn scheduled": label = strings.statusNotRunning
            default: label = strings.statusLoaded
            }
            return (label, details.lastExitCode)
        case .absent: return (strings.statusNotLoaded, nil)
        case .unknown, nil: return (strings.statusUnknown, nil)
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.s) {
            HexaStatusNote(message: strings.nativeLoginItemsNote, icon: nil, tone: .neutral)
                .frame(maxWidth: .infinity, alignment: .leading)
            HexaAccessButton(icon: "gearshape", title: strings.openNativeLoginItems) {
                SMAppService.openSystemSettingsLoginItems()
            }
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, HexaTheme.Spacing.xxl)
        .padding(.top, HexaTheme.Spacing.s)
        .padding(.bottom, HexaTheme.Spacing.l)
    }

    // MARK: Confirmation

    private var alertTitle: String {
        guard let pendingAction else { return "" }
        switch pendingAction {
        case .disable: return strings.confirmDisableTitle
        case .restore: return strings.confirmRestoreTitle
        }
    }

    private func alertMessage(for action: PendingAction) -> String {
        switch action {
        case .disable: return strings.confirmDisableMessage
        case .restore: return strings.confirmRestoreMessage
        }
    }

    private func confirmButtonTitle(_ action: PendingAction) -> String {
        switch action {
        case .disable: return strings.disableButton
        case .restore: return strings.restoreButton
        }
    }

    private func perform(_ action: PendingAction) {
        switch action {
        case let .disable(entry):
            Task { await service.apply(.disable, to: entry) }
        case let .restore(entry):
            Task { await service.apply(.restore, to: entry) }
        }
    }

    // MARK: Display helpers

    private func displayName(for entry: StartupEntry) -> String {
        if let label = entry.item.label,
           !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return label
        }
        var name = entry.item.plistURL.lastPathComponent
        if name.hasSuffix(".plist.disabled") {
            name = String(name.dropLast(".plist.disabled".count))
        } else if name.hasSuffix(".plist") {
            name = String(name.dropLast(".plist".count))
        }
        return name.isEmpty ? strings.untitledItem : name
    }

    private func domainText(for entry: StartupEntry) -> String {
        switch entry.item.domain {
        case .userAgents: return strings.domainUserAgents
        case .systemAgents: return strings.domainSystemAgents
        case .systemDaemons: return strings.domainSystemDaemons
        }
    }

    private func caption(for entry: StartupEntry) -> String {
        var parts = [domainText(for: entry)]
        if let firstExecutable = entry.item.executables.first {
            parts.append(firstExecutable)
        }
        return parts.joined(separator: " · ")
    }
}
