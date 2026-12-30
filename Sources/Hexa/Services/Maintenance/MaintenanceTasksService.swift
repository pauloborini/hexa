// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Combine
import Darwin
import Foundation

enum MaintenanceTaskID: String, CaseIterable, Identifiable {
    case flushDNS
    case freePurgeable
    case purgeInactiveMemory
    case rebuildLaunchServices
    case rebuildSpotlight
    case cleanupHomebrew

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .flushDNS: return "network"
        case .freePurgeable: return "internaldrive"
        case .purgeInactiveMemory: return "memorychip"
        case .rebuildLaunchServices: return "app.badge"
        case .rebuildSpotlight: return "magnifyingglass"
        case .cleanupHomebrew: return "cup.and.saucer"
        }
    }

    /// Tarefas que apagam dados ou pesam por horas: nascem desmarcadas e
    /// passam por confirmação que diz o efeito.
    var isDestructive: Bool {
        switch self {
        case .freePurgeable, .rebuildSpotlight, .cleanupHomebrew: return true
        case .flushDNS, .purgeInactiveMemory, .rebuildLaunchServices: return false
        }
    }

    /// Tarefas que solicitam privilégios de administrador pelo prompt do sistema.
    var requiresAdmin: Bool {
        switch self {
        case .flushDNS, .purgeInactiveMemory, .rebuildSpotlight: return true
        case .freePurgeable, .rebuildLaunchServices, .cleanupHomebrew: return false
        }
    }

    /// Tarefas demoradas que podem levar minutos ou horas para concluir.
    var isLongRunning: Bool {
        switch self {
        case .rebuildLaunchServices, .rebuildSpotlight, .cleanupHomebrew: return true
        case .flushDNS, .freePurgeable, .purgeInactiveMemory: return false
        }
    }
}

enum MaintenanceTaskStatus: Equatable {
    case idle
    case queued
    case running
    case unmeasured
    case success
    case failure
    case cancelled
    /// Rodou sem erro, mas não havia o que remover.
    case nothingFreed
}

extension MaintenanceTaskStatus {
    var historyOutcomeString: String {
        switch self {
        case .idle: return "idle"
        case .queued: return "queued"
        case .running: return "running"
        case .unmeasured: return "unmeasured"
        case .success: return "success"
        case .failure: return "failure"
        case .cancelled: return "cancelled"
        case .nothingFreed: return "nothingFreed"
        }
    }

    init?(historyOutcomeString: String?) {
        switch historyOutcomeString {
        case "idle": self = .idle
        case "queued": self = .queued
        case "running": self = .running
        case "unmeasured": self = .unmeasured
        case "success": self = .success
        case "failure": self = .failure
        case "cancelled": self = .cancelled
        case "nothingFreed": self = .nothingFreed
        default: return nil
        }
    }
}

struct TaskExecutionOutcome: Equatable {
    let status: MaintenanceTaskStatus
    let removedSnapshots: Int?
    let freedBytes: Int64?

    init(
        status: MaintenanceTaskStatus,
        removedSnapshots: Int? = nil,
        freedBytes: Int64? = nil
    ) {
        self.status = status
        self.removedSnapshots = removedSnapshots
        self.freedBytes = freedBytes
    }
}

struct MaintenanceTaskItem: Identifiable {
    let id: MaintenanceTaskID
    var isSelected: Bool = true
    var status: MaintenanceTaskStatus = .idle
    var lastRunAt: Date? = nil
    var lastRunOutcome: MaintenanceTaskStatus? = nil
    var removedSnapshotsCount: Int? = nil
    var freedBytes: Int64? = nil
}

/// Serviço de tarefas de manutenção do sistema.
/// Execução estritamente sob demanda (DEC-002), disparada pelo usuário.
final class MaintenanceTasksService: ObservableObject {
    static let shared = MaintenanceTasksService(activities: .shared)

    @Published private(set) var items: [MaintenanceTaskItem] = []
    @Published private(set) var isRunning = false
    /// Snapshots locais do Time Machine em `/`, o único espaço que a tarefa
    /// remove; nil enquanto não medido ou quando a leitura falha.
    @Published private(set) var localSnapshotCount: Int?
    /// Mantém a análise pendente até a consulta dos snapshots terminar.
    @Published private(set) var isReadingLocalSnapshots = false
    /// Início da última reanálise solicitada pelo usuário.
    @Published private(set) var lastAnalysis: Date?
    /// Lote em andamento e pedido de parada; a parada vale entre tarefas.
    @Published private(set) var isRunningBatch = false
    @Published private(set) var stopRequested = false
    let historyStore: OperationHistoryStore

    private let workQueue = DispatchQueue(label: "com.hexa.maintenanceTasks", qos: .userInitiated)

    private let activities: ActivityCenter?

    init(historyStore: OperationHistoryStore = .shared, activities: ActivityCenter? = nil) {
        self.activities = activities
        self.historyStore = historyStore
        resetItems()
    }

    /// Reinicia o status das tarefas e reavalia estimativas sob demanda.
    func reanalyze() {
        guard !isRunning else { return }
        resetItems()
        refreshHistory()
        activities?.start(.analysis)
        refreshLocalSnapshots()
        lastAnalysis = Date()
    }

    func resetItems() {
        let hasBrew = HomebrewCommandBuilder.trustedBrewPath() != nil
        var tasks: [MaintenanceTaskID] = [
            .flushDNS,
            .freePurgeable,
            .purgeInactiveMemory,
            .rebuildLaunchServices,
            .rebuildSpotlight,
        ]
        if hasBrew {
            tasks.append(.cleanupHomebrew)
        }
        items = tasks.map { MaintenanceTaskItem(id: $0, isSelected: !$0.isDestructive) }
    }

    /// Atualiza os metadados da última execução a partir do histórico local (DEC-002, DEC-051).
    func refreshHistory() {
        let snapshots = Dictionary(uniqueKeysWithValues: items.compactMap { item -> (MaintenanceTaskID, OperationHistoryEntry)? in
            guard let entry = historyStore.lastRun(for: item.id) else { return nil }
            return (item.id, entry)
        })
        let apply = {
            for idx in self.items.indices {
                let id = self.items[idx].id
                let entry = snapshots[id]
                self.items[idx].lastRunAt = entry?.timestamp
                self.items[idx].lastRunOutcome = MaintenanceTaskStatus(historyOutcomeString: entry?.maintenanceOutcome)
                self.items[idx].removedSnapshotsCount = entry?.removedCount
                self.items[idx].freedBytes = entry?.freedBytes
            }
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    /// Conta sob demanda os snapshots locais que "Liberar espaço purgável"
    /// remove. O restante do purgável o macOS libera sozinho e fica fora.
    func refreshLocalSnapshots() {
        guard !isReadingLocalSnapshots else { return }
        isReadingLocalSnapshots = true
        workQueue.async { [weak self] in
            let count = Self.currentLocalSnapshots()?.count
            DispatchQueue.main.async {
                self?.localSnapshotCount = count
                self?.isReadingLocalSnapshots = false
                self?.activities?.update(.analysis, count == nil ? .failed : .completed)
            }
        }
    }

    private static func currentLocalSnapshots() -> Set<String>? {
        let limit = 4 * 1024 * 1024
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "C"
        let result = BoundedProcessRunner.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"],
                                              timeout: 10, maxOutputBytes: limit, environment: environment)
        guard result.status == 0, result.output.count < limit,
              let output = String(data: result.output, encoding: .utf8) else { return nil }
        return localSnapshotIDs(inListing: output)
    }

    private static func localSnapshotIDs(inListing output: String) -> Set<String>? {
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let header = lines.first,
              header == "Snapshots for disk /:" || header == "Snapshots for volume group containing disk /:" else {
            return nil
        }
        var ids = Set<String>()
        for line in lines.dropFirst() {
            if line.hasPrefix("com.apple.os.update-") { continue }
            let pattern = #"^com\.apple\.TimeMachine\.[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}(\.(local|backup))?$"#
            guard line.range(of: pattern, options: .regularExpression) != nil else { return nil }
            ids.insert(line)
        }
        return ids
    }

    static func localSnapshotCount(inListing output: String) -> Int? {
        localSnapshotIDs(inListing: output)?.count
    }

    /// Redução observada no tamanho do cache entre duas medições.
    static func freedCacheBytes(before: Int64, after: Int64) -> Int64 {
        max(0, before - after)
    }

    /// Mede apenas o cache informado pelo mesmo brew, sem seguir links nem atravessar volumes.
    private static func cacheMeasurement(
        brewPath: String, environment: [String: String]
    ) -> (url: URL, identity: UninstallerSupport.FileIdentity, bytes: Int64)? {
        let result = BoundedProcessRunner.run(
            brewPath, ["--cache"], timeout: 30, maxOutputBytes: 4096, environment: environment
        )
        guard result.status == 0, let output = String(data: result.output, encoding: .utf8) else { return nil }
        let path = output.trimmingCharacters(in: .newlines)
        guard path.hasPrefix("/"), !path.contains("\n"), !path.contains("\0"),
              path != "/", path != NSHomeDirectory() else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard url.standardizedFileURL.path == path,
              UninstallerSupport.isSafeDirectoryLocation(url),
              let identity = UninstallerSupport.fileIdentity(at: url),
              let bytes = directoryAllocatedSize(at: url),
              UninstallerSupport.fileIdentity(at: url) == identity else { return nil }
        return (url, identity, bytes)
    }

    static func directoryAllocatedSize(at url: URL) -> Int64? {
        var root = stat()
        guard lstat(url.path, &root) == 0, root.st_mode & S_IFMT == S_IFDIR else { return nil }
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        var incomplete = false
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(keys), options: [],
            errorHandler: { _, _ in incomplete = true; return false }
        ) else { return nil }
        var total: Int64 = 0
        var links = Set<UninstallerSupport.FileIdentity>()
        while let item = enumerator.nextObject() as? URL {
            var info = stat()
            guard lstat(item.path, &info) == 0 else { return nil }
            if info.st_mode & S_IFMT == S_IFDIR, info.st_dev != root.st_dev {
                enumerator.skipDescendants()
                continue
            }
            guard info.st_mode & S_IFMT == S_IFREG else { continue }
            if info.st_nlink > 1 {
                let identity = UninstallerSupport.FileIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino))
                guard links.insert(identity).inserted else { continue }
            }
            let size: Int? = autoreleasepool {
                let values = try? item.resourceValues(forKeys: keys)
                return values?.totalFileAllocatedSize ?? values?.fileAllocatedSize
            }
            guard let size else { return nil }
            total += Int64(size)
        }
        return incomplete ? nil : total
    }

    func toggleSelection(for id: MaintenanceTaskID) {
        guard !isRunning, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isSelected.toggle()
    }

    /// Executa uma tarefa individual sob demanda.
    func runTask(_ id: MaintenanceTaskID) {
        guard !isRunning, let index = items.firstIndex(where: { $0.id == id }) else { return }
        let language = L10n.shared.language
        isRunning = true
        items[index].status = .running
        activities?.start(.tasks)

        workQueue.async { [weak self] in
            guard let self = self else { return }
            let result = self.executeCommand(for: id, language: language)
            let timestamp = Date()
            self.recordHistory(result, for: id, isBatch: false, timestamp: timestamp, language: language)
            DispatchQueue.main.async {
                self.applyOutcome(result, for: id, timestamp: timestamp)
                self.activities?.update(.tasks, Self.activityStatus([result.status]))
                self.isRunning = false
            }
        }
    }

    /// Executa todas as tarefas selecionadas sequencialmente sob demanda.
    func runSelected(confirmedTasks: [MaintenanceTaskID]? = nil) {
        guard !isRunning else { return }
        let selectedIDs: [MaintenanceTaskID]
        if let confirmedTasks {
            let confirmed = Set(confirmedTasks)
            selectedIDs = items.map(\.id).filter(confirmed.contains)
        } else {
            selectedIDs = items.filter(\.isSelected).map(\.id)
        }
        guard !selectedIDs.isEmpty else { return }
        let language = L10n.shared.language

        isRunning = true
        isRunningBatch = true
        activities?.start(.tasks, status: .queued) { [weak self] in self?.stopAfterCurrent() }
        stopRequested = false
        for id in selectedIDs {
            if let idx = items.firstIndex(where: { $0.id == id }) {
                items[idx].status = .queued
            }
        }

        workQueue.async { [weak self] in
            guard let self = self else { return }
            var outcomes: [MaintenanceTaskStatus] = []
            for (offset, id) in selectedIDs.enumerated() {
                let started = DispatchQueue.main.sync {
                    guard !self.stopRequested,
                          let index = self.items.firstIndex(where: { $0.id == id }) else {
                        let skipped = selectedIDs[offset...]
                        for idx in self.items.indices where skipped.contains(self.items[idx].id) {
                            self.items[idx].status = .idle
                        }
                        return false
                    }
                    self.items[index].status = .running
                    self.activities?.update(.tasks, .running)
                    return true
                }
                guard started else { break }
                let result = self.executeCommand(for: id, language: language)
                let timestamp = Date()
                outcomes.append(result.status)
                self.recordHistory(result, for: id, isBatch: true, timestamp: timestamp, language: language)
                DispatchQueue.main.async {
                    self.applyOutcome(result, for: id, timestamp: timestamp)
                }
            }
            if outcomes.count < selectedIDs.count { outcomes.append(.cancelled) }
            let status = Self.activityStatus(outcomes)
            DispatchQueue.main.async {
                self.activities?.update(.tasks, status)
                self.isRunning = false
                self.isRunningBatch = false
                self.stopRequested = false
            }
        }
    }

    private static func activityStatus(_ outcomes: [MaintenanceTaskStatus]) -> ActivityCenter.Status {
        if outcomes.allSatisfy({ $0 == .cancelled }) { return .cancelled }
        if outcomes.allSatisfy({ $0 == .failure }) { return .failed }
        if outcomes.contains(where: { $0 == .failure || $0 == .cancelled || $0 == .unmeasured }) {
            return .partial
        }
        return .completed
    }

    /// Pede a parada do lote: a tarefa em curso termina e as seguintes não começam.
    func stopAfterCurrent() {
        guard isRunningBatch, !stopRequested else { return }
        stopRequested = true
        activities?.setCancellation(.tasks)
    }

    /// Registra o resultado de uma execução no histórico local e atualiza o item em memória.
    func recordOutcome(
        _ result: TaskExecutionOutcome,
        for id: MaintenanceTaskID,
        isBatch: Bool,
        timestamp: Date = Date(),
        language: AppLanguage = L10n.shared.language
    ) {
        recordHistory(result, for: id, isBatch: isBatch, timestamp: timestamp, language: language)
        if Thread.isMainThread {
            applyOutcome(result, for: id, timestamp: timestamp)
        } else {
            DispatchQueue.main.async {
                self.applyOutcome(result, for: id, timestamp: timestamp)
            }
        }
    }

    private func recordHistory(
        _ result: TaskExecutionOutcome,
        for id: MaintenanceTaskID,
        isBatch: Bool,
        timestamp: Date,
        language: AppLanguage
    ) {
        let detailText = Self.historyDetail(for: id, result: result, language: language)
        let entry = OperationHistoryEntry(
            module: .maintenance,
            timestamp: timestamp,
            title: id.rawValue,
            detail: detailText,
            maintenanceTaskID: id.rawValue,
            maintenanceOutcome: result.status.historyOutcomeString,
            freedBytes: result.freedBytes,
            removedCount: result.removedSnapshots,
            source: isBatch ? "batch" : "single"
        )
        historyStore.record(entry)
    }

    private func applyOutcome(
        _ result: TaskExecutionOutcome,
        for id: MaintenanceTaskID,
        timestamp: Date
    ) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].status = result.status
        items[idx].lastRunAt = timestamp
        items[idx].lastRunOutcome = result.status
        items[idx].removedSnapshotsCount = result.removedSnapshots
        items[idx].freedBytes = result.freedBytes
    }

    private static func historyDetail(
        for id: MaintenanceTaskID,
        result: TaskExecutionOutcome,
        language: AppLanguage
    ) -> String? {
        let strings = FeatureStrings.maintenanceTasks(language)
        switch id {
        case .freePurgeable:
            if let removed = result.removedSnapshots, removed > 0 {
                return String(format: strings.snapshotsRemovedFormat, removed)
            }
            if result.status == .nothingFreed {
                return strings.statusNothingFreed
            }
            return nil
        case .cleanupHomebrew:
            if let freed = result.freedBytes, freed > 0 {
                let formatted = ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)
                return String(format: strings.homebrewFreedFormat, formatted)
            }
            return nil
        case .flushDNS, .purgeInactiveMemory, .rebuildLaunchServices, .rebuildSpotlight:
            return nil
        }
    }

    private func executeCommand(for id: MaintenanceTaskID, language: AppLanguage) -> TaskExecutionOutcome {
        let strings = FeatureStrings.maintenanceTasks(language)
        if id.requiresAdmin {
            DispatchQueue.main.async {
                self.activities?.update(.tasks, .waiting)
            }
        }
        switch id {
        case .flushDNS:
            // O cache do Directory Services e o do mDNSResponder, que é o que
            // os apps consultam; o segundo só reinicia como administrador.
            switch AdminShell.runSyncOutcome(
                "/usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder",
                prompt: strings.taskFlushDNSAdminPrompt) {
            case .granted: return TaskExecutionOutcome(status: .success)
            case .cancelled: return TaskExecutionOutcome(status: .cancelled)
            case .failed: return TaskExecutionOutcome(status: .failure)
            }

        case .freePurgeable:
            // A comparação identifica snapshots ausentes, sem atribuir causa nem estimar bytes.
            defer { DispatchQueue.main.async { self.refreshLocalSnapshots() } }
            guard let before = Self.currentLocalSnapshots() else {
                return TaskExecutionOutcome(status: .failure)
            }
            guard !before.isEmpty else {
                return TaskExecutionOutcome(status: .nothingFreed, removedSnapshots: 0)
            }
            let result = Shell.run(
                "/usr/bin/tmutil",
                ["thinlocalsnapshots", "/", "10000000000", "4"],
                timeout: 30
            )
            guard result.status == 0 else {
                return TaskExecutionOutcome(status: .failure)
            }
            guard let after = Self.currentLocalSnapshots() else {
                return TaskExecutionOutcome(status: .unmeasured)
            }
            let removed = before.subtracting(after).count
            return TaskExecutionOutcome(
                status: removed > 0 ? .success : .nothingFreed,
                removedSnapshots: removed
            )

        case .purgeInactiveMemory:
            switch AdminShell.runSyncOutcome("/usr/sbin/purge", prompt: strings.taskPurgeMemoryAdminPrompt) {
            case .granted: return TaskExecutionOutcome(status: .success)
            case .cancelled: return TaskExecutionOutcome(status: .cancelled)
            case .failed: return TaskExecutionOutcome(status: .failure)
            }

        case .rebuildLaunchServices:
            let lsregisterPath = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
            // `-seed` alone acts only on a database that was never seeded.
            // `-f` registers every app in the domains again and `-gc` drops the
            // records of apps that are gone, which is what clears the duplicates.
            // No `-delete`: the database stays in place and no restart is needed.
            let result = Shell.run(
                lsregisterPath,
                ["-gc", "-f", "-r", "-all", "local,system,user"],
                timeout: 5 * 60
            )
            return TaskExecutionOutcome(status: result.status == 0 ? .success : .failure)

        case .rebuildSpotlight:
            switch AdminShell.runSyncOutcome("/usr/bin/mdutil -E /", prompt: strings.taskSpotlightAdminPrompt) {
            case .granted: return TaskExecutionOutcome(status: .success)
            case .cancelled: return TaskExecutionOutcome(status: .cancelled)
            case .failed: return TaskExecutionOutcome(status: .failure)
            }

        case .cleanupHomebrew:
            return Self.cleanupHomebrewOutcome()
        }
    }

    static func cleanupHomebrewOutcome(
        brewPath: String? = HomebrewCommandBuilder.trustedBrewPath(),
        environmentProvider: () -> [String: String] = { HomebrewEnvironment.forBrew }
    ) -> TaskExecutionOutcome {
        guard let brewPath else {
            return TaskExecutionOutcome(status: .failure)
        }
        // Same lane and environment as every other brew command (DEC-004):
        // never alongside an upgrade, and on the cache the person configured.
        // A large cache takes minutes, so the limit only stops a hung run.
        return HomebrewManager.lane.sync {
            let environment = environmentProvider()
            let before = cacheMeasurement(brewPath: brewPath, environment: environment)
            let result = BoundedProcessRunner.run(
                brewPath,
                ["cleanup", "-s", "--prune=all"],
                timeout: 10 * 60,
                maxOutputBytes: 4 * 1024 * 1024,
                environment: environment
            )
            guard result.status == 0 else { return TaskExecutionOutcome(status: .failure) }
            guard let before, let after = cacheMeasurement(brewPath: brewPath, environment: environment),
                  before.url == after.url, before.identity == after.identity else {
                return TaskExecutionOutcome(status: .unmeasured)
            }
            let bytes = freedCacheBytes(before: before.bytes, after: after.bytes)
            return TaskExecutionOutcome(status: .success, freedBytes: bytes)
        }
    }
}
