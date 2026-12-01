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
    case running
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
        case .running: return "running"
        case .success: return "success"
        case .failure: return "failure"
        case .cancelled: return "cancelled"
        case .nothingFreed: return "nothingFreed"
        }
    }

    init?(historyOutcomeString: String?) {
        switch historyOutcomeString {
        case "idle": self = .idle
        case "running": self = .running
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
    var detail: String?
    var lastRunAt: Date? = nil
    var lastRunOutcome: MaintenanceTaskStatus? = nil
    var removedSnapshotsCount: Int? = nil
    var freedBytes: Int64? = nil
}

/// Serviço de tarefas de manutenção do sistema.
/// Execução estritamente sob demanda (DEC-002), disparada pelo usuário.
final class MaintenanceTasksService: ObservableObject {
    static let shared = MaintenanceTasksService()

    @Published private(set) var items: [MaintenanceTaskItem] = []
    @Published private(set) var isRunning = false
    /// Snapshots locais do Time Machine em `/`, o único espaço que a tarefa
    /// remove; nil enquanto não medido ou quando a leitura falha.
    @Published private(set) var localSnapshotCount: Int?
    /// Leitura dos snapshots em andamento; a linha mostra espera só enquanto não há contagem.
    @Published private(set) var isReadingLocalSnapshots = false
    @Published private(set) var lastAnalysis: Date?
    /// Lote em andamento e pedido de parada; a parada vale entre tarefas.
    @Published private(set) var isRunningBatch = false
    @Published private(set) var stopRequested = false
    let historyStore: OperationHistoryStore
    private let stopLock = NSLock()
    private var stopFlag = false

    private let workQueue = DispatchQueue(label: "com.hexa.maintenanceTasks", qos: .userInitiated)

    init(historyStore: OperationHistoryStore = .shared) {
        self.historyStore = historyStore
        resetItems()
    }

    /// Reinicia o status das tarefas e reavalia estimativas sob demanda.
    func reanalyze() {
        guard !isRunning else { return }
        resetItems()
        refreshLocalSnapshots()
        lastAnalysis = Date()
    }

    func resetItems() {
        let hasBrew = HomebrewManager.shared.brewPath != nil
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
        // A reanalysis keeps the snapshot count on screen until the new reading lands.
        let previousDetail = items.first(where: { $0.id == .freePurgeable })?.detail
        items = tasks.map { id in
            var item = MaintenanceTaskItem(
                id: id,
                isSelected: !id.isDestructive,
                detail: id == .freePurgeable ? previousDetail : nil
            )
            if let entry = historyStore.lastRun(for: id) {
                item.lastRunAt = entry.timestamp
                item.lastRunOutcome = MaintenanceTaskStatus(historyOutcomeString: entry.maintenanceOutcome)
                item.removedSnapshotsCount = entry.removedCount
                item.freedBytes = entry.freedBytes
            }
            return item
        }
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
        // Also reached from the background run of a purge: publish on the main queue.
        DispatchQueue.main.async { [weak self] in self?.isReadingLocalSnapshots = true }
        workQueue.async { [weak self] in
            let count = Self.currentLocalSnapshotCount()
            DispatchQueue.main.async {
                self?.isReadingLocalSnapshots = false
                self?.localSnapshotCount = count
                if let index = self?.items.firstIndex(where: { $0.id == .freePurgeable }) {
                    let strings = FeatureStrings.maintenanceTasks(L10n.shared.language)
                    self?.items[index].detail = count.map {
                        $0 == 0 ? strings.noLocalSnapshots : String(format: strings.localSnapshotsFormat, $0)
                    }
                }
            }
        }
    }

    private static func currentLocalSnapshotCount() -> Int? {
        let result = Shell.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"], timeout: 10)
        guard result.status == 0 else { return nil }
        return localSnapshotCount(inListing: result.output)
    }

    /// `tmutil listlocalsnapshots /` imprime um cabeçalho e uma linha por snapshot.
    static func localSnapshotCount(inListing output: String) -> Int {
        output.split(whereSeparator: \.isNewline)
            .filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("com.apple.TimeMachine.") }
            .count
    }

    /// Calcula a quantidade real de snapshots removidos (`before - after`, mínimo 0).
    static func removedSnapshotCount(before: Int, after: Int) -> Int {
        max(0, before - after)
    }

    /// Calcula os bytes realmente liberados no cache (`before - after`, mínimo 0).
    static func freedCacheBytes(before: Int64, after: Int64) -> Int64 {
        max(0, before - after)
    }

    /// Resolve o diretório de cache do Homebrew usando `HOMEBREW_CACHE` quando válido e não symlink.
    static func homebrewCacheDirectory(
        environment: [String: String] = HomebrewEnvironment.forBrew,
        home: String = NSHomeDirectory()
    ) -> URL {
        if let raw = environment["HOMEBREW_CACHE"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            let expanded: String
            if raw == "~" {
                expanded = home
            } else if raw.hasPrefix("~/") {
                expanded = (home as NSString).appendingPathComponent(String(raw.dropFirst(2)))
            } else {
                expanded = raw
            }
            if expanded.hasPrefix("/") {
                let candidate = URL(fileURLWithPath: expanded, isDirectory: true)
                if !isSymbolicLink(candidate) {
                    return candidate
                }
            }
        }
        let defaultPath = (home as NSString).appendingPathComponent("Library/Caches/Homebrew")
        return URL(fileURLWithPath: defaultPath, isDirectory: true)
    }

    /// Mede o tamanho alocado em disco sem seguir symlinks, sem cruzar mount points e sem spawnar processo externo.
    static func directoryAllocatedSize(at url: URL) -> Int64 {
        guard !isSymbolicLink(url) else { return 0 }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return allocatedFileSize(at: url)
        }
        guard let rootDevice = device(of: url) else { return 0 }
        let keys: [URLResourceKey] = [
            .isSymbolicLinkKey,
            .isDirectoryKey,
            .isRegularFileKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
        ]
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: nil
        ) else {
            return 0
        }
        let keySet = Set(keys)
        var total: Int64 = 0
        while let item = enumerator.nextObject() as? URL {
            autoreleasepool {
                // `NSDirectoryEnumerator` never enters symlinks; calling `skipDescendants()`
                // on a non-directory would leave the skip armed for the next sibling folder.
                if isSymbolicLink(item) {
                    return
                }
                let values = try? item.resourceValues(forKeys: keySet)
                if values?.isSymbolicLink == true {
                    return
                }
                if values?.isDirectory == true {
                    guard let itemDevice = device(of: item), itemDevice == rootDevice else {
                        enumerator.skipDescendants()
                        return
                    }
                    return
                }
                if values?.isRegularFile == true {
                    total += Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
                }
            }
        }
        return total
    }

    private static func device(of url: URL) -> dev_t? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return info.st_dev
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        var path = url.path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFLNK
    }

    private static func allocatedFileSize(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
        ])
        guard values?.isSymbolicLink != true, values?.isRegularFile == true else { return 0 }
        return Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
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

        workQueue.async { [weak self] in
            guard let self = self else { return }
            let result = self.executeCommand(for: id, language: language)
            let timestamp = Date()
            self.recordHistory(result, for: id, isBatch: false, timestamp: timestamp, language: language)
            DispatchQueue.main.async {
                self.applyOutcome(result, for: id, timestamp: timestamp)
                self.isRunning = false
            }
        }
    }

    /// Executa todas as tarefas selecionadas sequencialmente sob demanda.
    func runSelected() {
        guard !isRunning else { return }
        let selectedIDs = items.filter(\.isSelected).map(\.id)
        guard !selectedIDs.isEmpty else { return }
        let language = L10n.shared.language

        isRunning = true
        isRunningBatch = true
        stopLock.withLock { stopFlag = false }
        for id in selectedIDs {
            if let idx = items.firstIndex(where: { $0.id == id }) {
                items[idx].status = .running
            }
        }

        workQueue.async { [weak self] in
            guard let self = self else { return }
            for (offset, id) in selectedIDs.enumerated() {
                if self.stopLock.withLock({ self.stopFlag }) {
                    // As que não começaram voltam a aguardar.
                    let skipped = selectedIDs[offset...]
                    DispatchQueue.main.async {
                        for idx in self.items.indices where skipped.contains(self.items[idx].id) {
                            self.items[idx].status = .idle
                        }
                    }
                    break
                }
                let result = self.executeCommand(for: id, language: language)
                let timestamp = Date()
                self.recordHistory(result, for: id, isBatch: true, timestamp: timestamp, language: language)
                DispatchQueue.main.async {
                    self.applyOutcome(result, for: id, timestamp: timestamp)
                }
            }
            DispatchQueue.main.async {
                self.isRunning = false
                self.isRunningBatch = false
                self.stopRequested = false
            }
        }
    }

    /// Pede a parada do lote: a tarefa em curso termina e as seguintes não começam.
    func stopAfterCurrent() {
        guard isRunningBatch, !stopRequested else { return }
        stopLock.withLock { stopFlag = true }
        stopRequested = true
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
            // Sucesso só quando algum snapshot local saiu de fato.
            defer { refreshLocalSnapshots() }
            guard let before = Self.currentLocalSnapshotCount() else {
                return TaskExecutionOutcome(status: .failure)
            }
            guard before > 0 else {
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
            guard let after = Self.currentLocalSnapshotCount() else {
                return TaskExecutionOutcome(status: .failure)
            }
            let removed = Self.removedSnapshotCount(before: before, after: after)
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
        let measurement = HomebrewManager.lane.sync { () -> (status: Int32, freedBytes: Int64) in
            let environment = environmentProvider()
            let cacheURL = Self.homebrewCacheDirectory(environment: environment)
            let beforeBytes = Self.directoryAllocatedSize(at: cacheURL)
            let result = BoundedProcessRunner.run(
                brewPath,
                ["cleanup", "-s", "--prune=all"],
                timeout: 10 * 60,
                maxOutputBytes: 4 * 1024 * 1024,
                environment: environment
            )
            let afterBytes = Self.directoryAllocatedSize(at: cacheURL)
            let freedBytes = Self.freedCacheBytes(before: beforeBytes, after: afterBytes)
            return (result.status, freedBytes)
        }
        guard measurement.status == 0 else {
            return TaskExecutionOutcome(status: .failure)
        }
        return TaskExecutionOutcome(status: .success, freedBytes: measurement.freedBytes)
    }
}
