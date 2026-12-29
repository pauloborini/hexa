// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Combine
import Foundation

/// O serviço que executa a operação publica suas transições na fila principal.
final class ActivityCenter: ObservableObject {
    static let shared = ActivityCenter()

    enum Action: Hashable {
        case scan, clean, space, folder, largeFiles, removeLargeFiles, models, removeModels
        case analysis, tasks, uninstallScan, uninstall, checkUpdates, upgrade, externalUpdate
        case media, islandMedia, speedTest, startupScan, startupChange(StartupAction)
        case restart(UUID), eject(UUID, all: Bool)

        var feature: AppFeature {
            switch self {
            case .scan, .clean, .space, .folder, .largeFiles, .removeLargeFiles, .models, .removeModels:
                return .cleaner
            case .analysis, .tasks: return .maintenanceTasks
            case .uninstallScan, .uninstall: return .uninstaller
            case .checkUpdates, .upgrade, .externalUpdate: return .appUpdates
            case .media, .islandMedia: return .mediaTools
            case .speedTest: return .monitorNetwork
            case .startupScan, .startupChange: return .startupManager
            case .restart: return .killProcess
            case .eject: return .monitorDisk
            }
        }
    }

    enum Status {
        case queued, running, waiting, stopping, completed, partial, unconfirmed, failed, cancelled, expired

        var isActive: Bool {
            switch self {
            case .queued, .running, .waiting, .stopping: return true
            case .completed, .partial, .unconfirmed, .failed, .cancelled, .expired: return false
            }
        }
    }

    struct Entry: Identifiable {
        let id: Action
        var status: Status
        var detail: String?
        var cancel: (() -> Void)?
        let mediaTool: MediaTool?
        var progress: Double?
        var disks: [DiskEjectResult] = []
    }

    @Published private(set) var entries: [Entry] = []

    func start(_ action: Action, status: Status = .running, detail: String? = nil,
               mediaTool: MediaTool? = nil, disks: [DiskEjectResult] = [],
               cancel: (() -> Void)? = nil) {
        let entry = Entry(id: action, status: status, detail: detail, cancel: cancel,
                          mediaTool: mediaTool, disks: disks)
        // Pedidos simultâneos têm identidades distintas. Uma nova execução
        // substitui resultados anteriores da mesma ação, preservando as ativas.
        entries = [entry] + entries.filter { previous in
            guard previous.id != action else { return false }
            if previous.status.isActive { return true }
            switch (previous.id, action) {
            case (.eject, .eject), (.restart, .restart): return false
            default: return true
            }
        }
    }

    func update(_ action: Action, _ status: Status, detail: String? = nil, progress: Double? = nil) {
        guard let index = entries.firstIndex(where: { $0.id == action && $0.status.isActive }) else { return }
        var entry = entries[index]
        guard entry.status != status || entry.progress != progress || (detail != nil && entry.detail != detail) else {
            return
        }
        entry.status = status
        entry.progress = progress
        if let detail { entry.detail = detail }
        else if status == .cancelled, action.feature != .killProcess { entry.detail = nil }
        if !status.isActive || status == .stopping { entry.cancel = nil }
        entries[index] = entry
    }

    func setCancellation(_ action: Action, _ cancel: (() -> Void)? = nil) {
        guard let index = entries.firstIndex(where: { $0.id == action && $0.status.isActive }) else { return }
        entries[index].cancel = cancel
    }

    func finishEjection(_ action: Action, device: String, result: DiskEjectState) {
        guard let index = entries.firstIndex(where: { $0.id == action && $0.status.isActive }),
              let disk = entries[index].disks.firstIndex(where: { $0.device == device && $0.state == .ejecting })
        else { return }
        var entry = entries[index]
        entry.disks[disk].state = result
        if !entry.disks.contains(where: { $0.state == .ejecting }) {
            let successes = entry.disks.filter { $0.state == .ready }.count
            entry.status = successes == entry.disks.count ? .completed : (successes == 0 ? .failed : .partial)
        }
        entries[index] = entry
    }

    func dismiss(_ action: Action) {
        guard let index = entries.firstIndex(where: { $0.id == action && !$0.status.isActive }) else { return }
        entries.remove(at: index)
    }

    func clearFinished() {
        entries.removeAll { !$0.status.isActive }
    }
}
