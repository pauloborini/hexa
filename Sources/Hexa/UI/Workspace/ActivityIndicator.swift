// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import SwiftUI

struct ActivityIndicator: View {
    @ObservedObject private var activities = ActivityCenter.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var presented = false
    var revealed: ActivityCenter.Action? = nil

    private var strings: ActivityStrings { .localized(l10n.language) }

    private var entries: [ActivityCenter.Entry] {
        activities.entries.filter { entry in
            entry.id != .islandMedia || NotchSupport.showsFiles()
        }
    }

    private var active: [ActivityCenter.Entry] { entries.filter { $0.status.isActive } }
    private var finished: [ActivityCenter.Entry] { entries.filter { !$0.status.isActive } }

    private var summary: String {
        let waiting = active.filter { $0.status == .waiting }
        if active.count == 1, case .restart = active[0].id {
            return title(active[0]) + " · " + status(active[0])
        }
        if !waiting.isEmpty { return "\(waiting.count) · " + strings.waiting }
        if active.count == 1 {
            switch active[0].id {
            case .eject:
                let disks = active[0].disks
                let subject = disks.count == 1 ? disks[0].name : "\(disks.count)"
                return l10n.s.diskEjecting + " · " + subject
            case .space, .folder: return strings.calculating
            case .scan: return l10n.s.cleanerScanning
            case .clean: return active[0].status == .stopping ? strings.stopping : l10n.s.cleanerCleaning
            case .largeFiles: return l10n.s.largeFilesSearching
            case .checkUpdates, .externalUpdate: return FeatureStrings.appUpdates(l10n.language).checking
            case .speedTest: return l10n.s.monitorItemNetTest + " · " + (active[0].detail ?? l10n.s.speedTestTesting)
            case .media, .islandMedia:
                let entry = active[0]
                if let progress = entry.progress {
                    let percent = progress.formatted(.percent.precision(.fractionLength(0)))
                    return [title(entry), entry.detail, percent].compactMap { $0 }.joined(separator: " · ")
                }
                return title(entry)
            default: return title(active[0])
            }
        }
        if !active.isEmpty { return "\(active.count) · " + strings.active }
        return "\(finished.count) · " + strings.finished
    }

    var body: some View {
        if let revealed {
            if let entry = entries.first(where: { $0.id == revealed }) {
                HStack(alignment: .top, spacing: HexaTheme.Spacing.s) {
                    ViewThatFits(in: .vertical) {
                        details(entry).fixedSize(horizontal: false, vertical: true)
                        ScrollView { details(entry) }
                    }
                    .frame(maxHeight: HexaTheme.Density.rowStandard * 4)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    let description = l10n.s.menuClose + " · " + accessibleTitle(entry)
                    HexaIconButton(icon: "xmark", label: description, variant: .small) {
                        FeatureWorkspaceState.shared.revealedActivity = nil
                        activities.dismiss(revealed)
                    }
                    .help(description)
                }
                .padding(.horizontal, HexaTheme.Spacing.xxl)
                .padding(.bottom, HexaTheme.Spacing.l)
            }
        } else if !entries.isEmpty {
            let waiting = active.contains { $0.status == .waiting }
            Button { presented.toggle() } label: {
                HStack(spacing: HexaTheme.Spacing.s) {
                    if waiting {
                        HexaIcons.image("exclamationmark.circle", size: 14)
                    } else if active.isEmpty {
                        HexaIcons.image(finished.allSatisfy { $0.status == .completed }
                                        ? "checkmark.circle" : "exclamationmark.circle", size: 14)
                    } else {
                        ProgressView().controlSize(.mini)
                    }
                    Text(summary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    HexaIcons.image("chevron.down", size: 10)
                }
                .font(.hexa(.label))
                .foregroundStyle(HexaTheme.fgPrimary)
                .padding(.horizontal, HexaTheme.Spacing.s)
                .frame(height: HexaTheme.Density.rowCompact)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: FeatureWorkspaceMetrics.scaffoldWidth / 2, alignment: .trailing)
            .help(strings.title + " · " + summary)
            .accessibilityLabel(strings.title)
            .accessibilityValue(summary)
            .popover(isPresented: $presented, arrowEdge: .top) {
                popoverContent
            }
        }
    }

    var popoverContent: some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.m) {
            Text(strings.title).font(.hexa(.heading)).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .vertical) {
                list.fixedSize(horizontal: false, vertical: true)
                ScrollView { list }
            }
            .frame(maxHeight: HexaTheme.Density.rowStandard * 10)
            .fixedSize(horizontal: false, vertical: true)
            if !finished.isEmpty {
                Button(strings.clear) { activities.clearFinished() }
                    .buttonStyle(HexaActionButtonStyle(variant: .secondary))
                    .controlSize(.small)
            }
        }
        .padding(HexaTheme.Spacing.l)
        .frame(width: FeatureWorkspaceMetrics.scaffoldWidth * 0.65)
        .background(HexaTheme.surfaceBase)
        .foregroundStyle(HexaTheme.fgPrimary)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.s) {
            group(strings.active, active)
            group(strings.finished, finished)
        }
    }

    @ViewBuilder
    private func group(_ heading: String, _ entries: [ActivityCenter.Entry]) -> some View {
        if !entries.isEmpty {
            SectionLabel(heading)
            ForEach(entries) { entry in
                HStack(spacing: HexaTheme.Spacing.s) {
                    Button {
                        presented = false
                        FeatureWorkspaceState.shared.resumeActivity(entry.id)
                    } label: {
                        HStack(spacing: HexaTheme.Spacing.s) {
                            details(entry)
                            Spacer(minLength: 0)
                            HexaIcons.image("chevron.right", size: 12)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if let cancel = entry.cancel {
                        let label = entry.id == .tasks ? FeatureStrings.maintenanceTasks(l10n.language).stopButton
                            : l10n.s.uninstallerCancel
                        let description = label + " · " + accessibleTitle(entry)
                        HexaIconButton(icon: "xmark", label: description, variant: .small, action: cancel)
                            .help(description)
                    } else if !entry.status.isActive {
                        let description = l10n.s.menuClose + " · " + accessibleTitle(entry)
                        HexaIconButton(icon: "xmark", label: description, variant: .small) {
                            activities.dismiss(entry.id)
                        }
                        .help(description)
                    }
                }
                .padding(.vertical, HexaTheme.Spacing.xs)
            }
        }
    }

    private func details(_ entry: ActivityCenter.Entry) -> some View {
        VStack(alignment: .leading, spacing: HexaTheme.Spacing.xs) {
            Text(title(entry))
                .font(.hexa(.body))
                .fixedSize(horizontal: false, vertical: true)
            Text(status(entry))
                .font(.hexa(.label))
                .foregroundStyle(HexaTheme.fgSecondary)
                .lineLimit(2)
            ForEach(entry.disks) { disk in
                Text(diskName(disk) + " · " + diskStatus(disk))
                    .font(.hexa(.label))
                    .foregroundStyle(HexaTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func diskName(_ disk: DiskEjectResult) -> String {
        let repeated = entries.contains { entry in
            entry.disks.contains { $0.name == disk.name && $0.device != disk.device }
        }
        return repeated ? disk.name + " (" + disk.device + ")" : disk.name
    }

    private func accessibleTitle(_ entry: ActivityCenter.Entry) -> String {
        ([title(entry)] + entry.disks.map(diskName)).joined(separator: " · ")
    }

    private func diskStatus(_ disk: DiskEjectResult) -> String {
        switch disk.state {
        case .ejecting: return l10n.s.diskEjecting
        case .ready: return strings.ejected
        case .failed(let reason): return l10n.s.diskEjectFailed + " · " + reason
        }
    }

    private func title(_ entry: ActivityCenter.Entry) -> String {
        let s = l10n.s
        switch entry.id {
        case .scan: return s.cleanerName + " · " + s.cleanerScan
        case .clean: return s.cleanerName + " · " + s.cleanerClean
        case .space: return s.spaceInventoryTitle
        case .folder: return FeatureStrings.cleanerSpaceAndModels(l10n.language).drilldownOpenFolder
        case .largeFiles: return s.largeFilesTitle
        case .removeLargeFiles: return s.largeFilesTitle + " · " + s.largeFilesRemove
        case .models: return FeatureStrings.cleanerSpaceAndModels(l10n.language).localModelsTitle
        case .removeModels: return FeatureStrings.cleanerSpaceAndModels(l10n.language).localModelsTitle + " · " + s.largeFilesRemove
        case .analysis:
            let tasks = FeatureStrings.maintenanceTasks(l10n.language)
            return tasks.pageTitle + " · " + tasks.reanalyzeButton
        case .tasks: return FeatureStrings.maintenanceTasks(l10n.language).pageTitle
        case .uninstallScan: return s.uninstallerName + " · " + s.cleanerScan
        case .uninstall: return s.uninstallerName + " · " + s.uninstallerRemoving
        case .checkUpdates: return FeatureStrings.appUpdates(l10n.language).pageTitle
        case .upgrade: return s.homebrewOperationUpgradeAll
        case .externalUpdate: return strings.external
        case .media, .islandMedia:
            let origin = entry.id == .islandMedia ? FeatureStrings.notch(l10n.language).title : s.mediaName
            return [origin, entry.mediaTool?.segmentTitle(s)].compactMap { $0 }.joined(separator: " · ")
        case .restart:
            let restart = FeatureStrings.killProcess(l10n.language).restartButton
            return [restart, entry.detail].compactMap { $0 }.joined(separator: " · ")
        case .eject(_, let all): return all ? s.diskEjectAll : s.diskEject
        case .speedTest: return s.monitorItemNetTest
        case .startupScan:
            let startup = FeatureStrings.startupManager(l10n.language)
            return startup.pageTitle + " · " + startup.scanButton
        case .startupChange(let action):
            let startup = FeatureStrings.startupManager(l10n.language)
            return startup.pageTitle + " · " + (action == .disable ? startup.disableButton : startup.restoreButton)
        }
    }

    private func status(_ entry: ActivityCenter.Entry) -> String {
        let tasks = FeatureStrings.maintenanceTasks(l10n.language)
        let label: String
        switch entry.status {
        case .queued: label = tasks.statusQueued
        case .stopping: label = strings.stopping
        case .running:
            switch entry.id {
            case .space, .folder: label = strings.calculating
            case .scan: label = l10n.s.cleanerScanning
            case .clean: label = l10n.s.cleanerCleaning
            case .largeFiles: label = l10n.s.largeFilesSearching
            case .models: label = FeatureStrings.cleanerSpaceAndModels(l10n.language).localModelsScanning
            case .checkUpdates, .externalUpdate: label = FeatureStrings.appUpdates(l10n.language).checking
            case .media, .islandMedia:
                label = entry.progress.map { $0.formatted(.percent.precision(.fractionLength(0))) }
                    ?? l10n.s.mediaRunning
            case .startupScan: label = FeatureStrings.startupManager(l10n.language).scanningMessage
            case .startupChange: label = FeatureStrings.startupManager(l10n.language).actingMessage
            case .restart: label = strings.reopening
            case .eject: label = l10n.s.diskEjecting
            case .speedTest: label = l10n.s.speedTestTesting
            default: label = strings.active
            }
        case .waiting:
            if case .restart = entry.id { label = strings.waitingForQuit }
            else { label = strings.waiting }
        case .completed: label = tasks.statusSuccess
        case .partial: label = strings.partial
        case .unconfirmed: label = strings.unconfirmed
        case .failed: label = tasks.statusFailed
        case .cancelled: label = tasks.statusCancelled
        case .expired: label = strings.expired
        }
        if case .restart = entry.id { return label }
        return [label, entry.detail].compactMap { $0 }.joined(separator: " · ")
    }
}
