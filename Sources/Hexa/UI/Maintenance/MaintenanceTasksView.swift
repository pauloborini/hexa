// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import SwiftUI

struct MaintenanceTasksView: View {
    @ObservedObject private var service = MaintenanceTasksService.shared
    @ObservedObject private var l10n = L10n.shared
    /// Execução que inclui tarefa destrutiva, à espera da confirmação.
    @State private var pendingRun: PendingRun?

    private struct PendingRun {
        let tasks: [MaintenanceTaskID]
        let batch: Bool
    }

    private var strings: MaintenanceTasksFeatureStrings { FeatureStrings.maintenanceTasks(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.l) {
            summaryRow
                .padding(.bottom, HexaTheme.Spacing.s)
            tasksList
            footerActions
        }
        .padding(.horizontal, HexaTheme.Spacing.xxl)
        .onAppear {
            service.refreshHistory()
            if service.lastAnalysis == nil, service.localSnapshotCount == nil { service.refreshLocalSnapshots() }
        }
        .alert(strings.confirmRunTitle,
               isPresented: Binding(get: { pendingRun != nil },
                                    set: { if !$0 { pendingRun = nil } }),
               presenting: pendingRun) { run in
            Button(l10n.s.uninstallerCancel, role: .cancel) {}
            Button(strings.executeButton, role: run.tasks.contains(where: \.isDestructive) ? .destructive : nil) {
                if run.batch {
                    service.runSelected(confirmedTasks: run.tasks)
                } else if let id = run.tasks.first {
                    service.runTask(id)
                }
            }
        } message: { run in
            let lines = run.tasks.map { id in
                let title = taskTitle(for: id)
                return taskEffect(for: id).map { title + ": " + $0 } ?? title
            }
            let tip = run.tasks.count > 1 && run.tasks.contains(where: \.requiresAdmin)
                ? [strings.batchCancellation] : []
            Text((lines + tip).joined(separator: "\n\n"))
        }
    }

    /// Lotes com senha explicitam quais tarefas continuam após cancelar uma autorização.
    private func request(_ tasks: [MaintenanceTaskID], batch: Bool) {
        if tasks.contains(where: \.isDestructive) || (tasks.count > 1 && tasks.contains(where: \.requiresAdmin)) {
            pendingRun = PendingRun(tasks: tasks, batch: batch)
        } else if batch {
            service.runSelected(confirmedTasks: tasks)
        } else if let id = tasks.first {
            service.runTask(id)
        }
    }

    private var summaryRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: HexaTheme.Spacing.s) {
            Text(lastAnalysisLine)
                .font(.hexa(.label))
                .foregroundStyle(HexaTheme.fgSecondary)

            Spacer(minLength: 0)

            Button {
                service.reanalyze()
            } label: {
                Label(strings.reanalyzeButton, hexaIcon: "arrow.clockwise")
                    .font(.hexa(.body))
            }
            .buttonStyle(HexaActionButtonStyle())
            .controlSize(.small)
            .disabled(service.isRunning || service.isReadingLocalSnapshots)
        }
    }

    private var lastAnalysisLine: String {
        if service.isReadingLocalSnapshots { return l10n.s.loadingMessage }
        guard let last = service.lastAnalysis else { return strings.neverAnalyzed }
        guard service.localSnapshotCount != nil else { return strings.measurementUnavailable }
        return String(format: strings.lastAnalysisFormat, relativeDateString(for: last))
    }

    private func relativeDateString(for date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = l10n.language.formattingLocale()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private var snapshotDetail: String? {
        if service.isReadingLocalSnapshots { return nil }
        guard let count = service.localSnapshotCount else { return strings.measurementUnavailable }
        return count == 0 ? strings.noLocalSnapshots : String(format: strings.localSnapshotsFormat, count)
    }

    private var tasksList: some View {
        VStack(spacing: HexaTheme.Spacing.s) {
            ForEach(service.items) { item in
                taskRow(item)
            }
        }
    }

    private func taskRow(_ item: MaintenanceTaskItem) -> some View {
        HexaCard {
            HStack(alignment: .center, spacing: HexaTheme.Spacing.m) {
                Toggle("", isOn: Binding(
                    get: { item.isSelected },
                    set: { _ in service.toggleSelection(for: item.id) }
                ))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(service.isRunning)
                .accessibilityLabel(taskTitle(for: item.id))

                HexaIcons.image(item.id.symbolName, size: HexaIconMetrics.standard)
                    .foregroundStyle(HexaTheme.fgPrimary)

                VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
                    HStack(spacing: HexaTheme.Spacing.xs) {
                        Text(taskTitle(for: item.id))
                            .font(.hexa(.body))
                            .foregroundStyle(HexaTheme.fgPrimary)

                        infoButton(for: item.id)
                    }

                    if item.id == .freePurgeable {
                        // O efeito fica visível também depois de medir o espaço.
                        HStack(spacing: HexaTheme.Spacing.xs) {
                            if service.isReadingLocalSnapshots {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(HexaTheme.fgSecondary)
                                    .accessibilityLabel(l10n.s.loadingMessage)
                            }
                            Text([snapshotDetail, taskDescription(for: item.id)].compactMap { $0 }.joined(separator: " · "))
                                .font(.hexa(.label))
                                .foregroundStyle(HexaTheme.fgSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Text(taskDescription(for: item.id))
                            .font(.hexa(.label))
                            .foregroundStyle(HexaTheme.fgSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if item.id.requiresAdmin || item.id.isLongRunning {
                        HStack(spacing: HexaTheme.Spacing.xs) {
                            if item.id.requiresAdmin {
                                taskBadge(strings.badgeRequiresAdmin, icon: "lock")
                            }
                            if item.id.isLongRunning {
                                taskBadge(strings.badgeLongRunning, icon: "hourglass")
                            }
                        }
                    }

                    Text(historyMetadataLine(for: item))
                        .font(.hexa(.label))
                        .foregroundStyle(HexaTheme.fgTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                statusOrActionView(item)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func taskBadge(_ text: String, icon: String) -> some View {
        HStack(spacing: HexaTheme.Spacing.xs) {
            HexaIcons.image(icon, size: HexaIconMetrics.small)
                .foregroundStyle(HexaTheme.fgTertiary)
            Text(text)
                .font(.hexa(.label))
                .foregroundStyle(HexaTheme.fgTertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, HexaTheme.Spacing.s)
        .padding(.vertical, HexaTheme.Spacing.xs)
        .background(
            RoundedRectangle(cornerRadius: HexaTheme.Radius.control)
                .strokeBorder(HexaTheme.borderHairline, lineWidth: HexaTheme.hairline)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }

    private func historyMetadataLine(for item: MaintenanceTaskItem) -> String {
        guard let lastRunAt = item.lastRunAt else {
            return strings.lastRunNever
        }
        let lastRunPart = String(format: strings.lastRunFormat, relativeDateString(for: lastRunAt))
        let resultPart = measuredResultText(for: item)
        return [lastRunPart, resultPart].compactMap { $0 }.joined(separator: " · ")
    }

    private func measuredResultText(for item: MaintenanceTaskItem) -> String? {
        switch item.id {
        case .freePurgeable:
            if let removed = item.removedSnapshotsCount {
                if removed > 0 {
                    return String(format: strings.snapshotsRemovedFormat, removed)
                }
                if item.lastRunOutcome == .nothingFreed {
                    return strings.statusNothingFreed
                }
                return String(format: strings.snapshotsRemovedFormat, removed)
            }
            return item.lastRunOutcome.flatMap { lastRunOutcomeLabel($0, for: item.id) }
        case .cleanupHomebrew:
            if let freed = item.freedBytes {
                let formatted = ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)
                return String(format: strings.homebrewFreedFormat, formatted)
            }
            return item.lastRunOutcome.flatMap { lastRunOutcomeLabel($0, for: item.id) }
        case .flushDNS, .purgeInactiveMemory, .rebuildLaunchServices, .rebuildSpotlight:
            return item.lastRunOutcome.flatMap { lastRunOutcomeLabel($0, for: item.id) }
        }
    }

    private func lastRunOutcomeLabel(_ outcome: MaintenanceTaskStatus, for id: MaintenanceTaskID) -> String? {
        switch outcome {
        case .success:
            return taskSuccessLabel(for: id)
        case .failure:
            return strings.statusFailed
        case .cancelled:
            return strings.statusCancelled
        case .nothingFreed:
            return strings.statusNothingFreed
        case .unmeasured:
            return strings.statusSuccess + " · " + strings.measurementUnavailable
        case .idle, .queued, .running:
            return nil
        }
    }

    @ViewBuilder
    private func statusOrActionView(_ item: MaintenanceTaskItem) -> some View {
        switch item.status {
        case .queued:
            HexaStateTag(strings.statusQueued)
        case .running:
            ProgressView()
                .controlSize(.small)
                .tint(HexaTheme.fgSecondary)
        case .idle, .success, .failure, .cancelled, .nothingFreed, .unmeasured:
            VStack(alignment: .trailing, spacing: HexaTheme.Spacing.xs) {
                if item.status == .failure {
                    HexaStateTag(strings.statusFailed, kind: .danger)
                } else if item.status == .cancelled {
                    HexaStateTag(strings.statusCancelled, kind: .warning)
                } else if item.status == .success {
                    HexaStateTag(taskSuccessLabel(for: item.id), kind: .ok)
                } else if item.status == .nothingFreed {
                    HexaStateTag(strings.statusNothingFreed, kind: .warning)
                } else if item.status == .unmeasured {
                    HexaStateTag(strings.measurementUnavailable, kind: .warning)
                }
                Button(action: { request([item.id], batch: false) }) {
                    Text(strings.executeButton)
                }
                .buttonStyle(HexaActionButtonStyle(variant: .secondary))
                .controlSize(.small)
                .disabled(service.isRunning)
            }
        }
    }

    private func infoButton(for id: MaintenanceTaskID) -> some View {
        HexaIcons.image("info.circle", size: HexaIconMetrics.small)
            .foregroundStyle(HexaTheme.fgTertiary)
            .help(taskTooltip(for: id))
    }

    private var footerActions: some View {
        HStack {
            let selectedCount = service.items.filter(\.isSelected).count
            Text(String(format: strings.selectedCountFormat, selectedCount, service.items.count))
                .font(.hexa(.label))
                .foregroundStyle(HexaTheme.fgSecondary)

            Spacer()

            if service.isRunning {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, HexaTheme.Spacing.s)
            }

            if service.isRunningBatch {
                Button(action: { service.stopAfterCurrent() }) {
                    Text(strings.stopButton)
                }
                .buttonStyle(HexaActionButtonStyle(variant: .secondary))
                .disabled(service.stopRequested)
            }

            Button(action: { request(service.items.filter(\.isSelected).map(\.id), batch: true) }) {
                Text(strings.runSelectedButton)
            }
            .buttonStyle(HexaActionButtonStyle(variant: .primary))
            .disabled(service.isRunning || selectedCount == 0)
        }
    }

    private func taskSuccessLabel(for id: MaintenanceTaskID) -> String {
        switch id {
        case .flushDNS:
            return strings.statusDNSFlushed
        case .freePurgeable:
            return strings.statusPurgeableFreed
        case .purgeInactiveMemory:
            return strings.statusMemoryFreed
        case .rebuildLaunchServices:
            return strings.statusLaunchServicesRebuilt
        case .rebuildSpotlight:
            return strings.statusSpotlightReindexed
        case .cleanupHomebrew:
            return strings.statusHomebrewCleaned
        }
    }

    private func taskTitle(for id: MaintenanceTaskID) -> String {
        switch id {
        case .flushDNS:
            return strings.taskFlushDNSTitle
        case .freePurgeable:
            return strings.taskFreePurgeableTitle
        case .purgeInactiveMemory:
            return strings.taskPurgeMemoryTitle
        case .rebuildLaunchServices:
            return strings.taskLaunchServicesTitle
        case .rebuildSpotlight:
            return strings.taskSpotlightTitle
        case .cleanupHomebrew:
            return strings.taskHomebrewCleanupTitle
        }
    }

    private func taskDescription(for id: MaintenanceTaskID) -> String {
        switch id {
        case .flushDNS:
            return strings.taskFlushDNSDesc
        case .freePurgeable:
            return strings.effectFreePurgeable
        case .purgeInactiveMemory:
            return strings.taskPurgeMemoryDesc
        case .rebuildLaunchServices:
            return strings.taskLaunchServicesDesc
        case .rebuildSpotlight:
            return strings.taskSpotlightDesc
        case .cleanupHomebrew:
            return strings.taskHomebrewCleanupDesc
        }
    }

    private func taskEffect(for id: MaintenanceTaskID) -> String? {
        switch id {
        case .freePurgeable:
            return strings.effectFreePurgeable
        case .rebuildSpotlight:
            return strings.effectSpotlight
        case .cleanupHomebrew:
            return strings.effectHomebrew
        case .flushDNS, .purgeInactiveMemory, .rebuildLaunchServices:
            return nil
        }
    }

    private func taskTooltip(for id: MaintenanceTaskID) -> String {
        switch id {
        case .flushDNS:
            return strings.taskFlushDNSTooltip
        case .freePurgeable:
            return strings.taskFreePurgeableTooltip
        case .purgeInactiveMemory:
            return strings.taskPurgeMemoryTooltip
        case .rebuildLaunchServices:
            return strings.taskLaunchServicesTooltip
        case .rebuildSpotlight:
            return strings.taskSpotlightTooltip
        case .cleanupHomebrew:
            return strings.taskHomebrewCleanupTooltip
        }
    }
}
