// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Darwin
import Foundation

/// A single persisted local history entry across Cleaner, Uninstaller, and Maintenance.
struct OperationHistoryEntry: Codable, Equatable, Identifiable {
    enum Module: String, Codable, Equatable, CaseIterable {
        case cleaner
        case uninstaller
        case maintenance
    }

    let id: UUID
    let module: Module
    let timestamp: Date
    let title: String
    let detail: String?
    let maintenanceTaskID: String?
    let maintenanceOutcome: String?
    let movedBytes: Int64?
    let freedBytes: Int64?
    let removedCount: Int?
    let failedCount: Int?
    let source: String?

    init(
        id: UUID = UUID(),
        module: Module,
        timestamp: Date = Date(),
        title: String,
        detail: String? = nil,
        maintenanceTaskID: String? = nil,
        maintenanceOutcome: String? = nil,
        movedBytes: Int64? = nil,
        freedBytes: Int64? = nil,
        removedCount: Int? = nil,
        failedCount: Int? = nil,
        source: String? = nil
    ) {
        self.id = id
        self.module = module
        self.timestamp = timestamp
        self.title = title
        self.detail = detail
        self.maintenanceTaskID = maintenanceTaskID
        self.maintenanceOutcome = maintenanceOutcome
        self.movedBytes = movedBytes
        self.freedBytes = freedBytes
        self.removedCount = removedCount
        self.failedCount = failedCount
        self.source = source
    }
}

/// Bounded, local-only rotated history log (maximum 30 most recent entries)
/// stored via `PrivateFileStore` (`0700`/`0600`) with strictly on-demand I/O.
final class OperationHistoryStore {
    static let shared = OperationHistoryStore()
    static let maxEntries = 30

    let directoryURL: URL?
    let fileName: String

    private let lock = NSLock()
    private var loaded = false
    private var storedEntries: [OperationHistoryEntry] = []

    init(directoryURL: URL? = PrivateFileStore.containerURL,
         fileName: String = "operation-history.json") {
        self.directoryURL = directoryURL
        self.fileName = fileName
    }

    /// Loads persisted history entries lazily on first access.
    /// Absent or corrupted JSON degrades cleanly to an empty list without crashing;
    /// symlink targets or directories are rejected.
    @discardableResult
    func loadIfNeeded() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return loadIfNeededLocked()
    }

    /// Records an entry, keeping up to `maxEntries` sorted newest-first
    /// (with newly inserted entries placed ahead on tied timestamps).
    func record(_ entry: OperationHistoryEntry) {
        lock.lock()
        defer { lock.unlock() }
        guard loadIfNeededLocked() else { return }
        let previous = storedEntries
        storedEntries = Self.normalizedEntries([entry] + storedEntries)
        if !persistLocked() {
            storedEntries = previous
        }
    }

    /// Convenience helper for recording a Maintenance task execution keyed by `MaintenanceTaskID`.
    func recordMaintenance(
        task: MaintenanceTaskID,
        outcome: String,
        detail: String? = nil,
        freedBytes: Int64? = nil,
        timestamp: Date = Date(),
        title: String? = nil,
        source: String? = nil
    ) {
        let resolvedTitle: String
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedTitle = title
        } else {
            resolvedTitle = task.rawValue
        }
        let entry = OperationHistoryEntry(
            module: .maintenance,
            timestamp: timestamp,
            title: resolvedTitle,
            detail: detail,
            maintenanceTaskID: task.rawValue,
            maintenanceOutcome: outcome,
            freedBytes: freedBytes,
            source: source
        )
        record(entry)
    }

    /// Returns recorded entries ordered newest-first, optionally filtered by module.
    func entries(for module: OperationHistoryEntry.Module? = nil) -> [OperationHistoryEntry] {
        lock.lock()
        defer { lock.unlock() }
        _ = loadIfNeededLocked()
        guard let module else { return storedEntries }
        return storedEntries.filter { $0.module == module }
    }

    /// Returns the most recent execution entry for the given maintenance task, if any.
    func lastRun(for task: MaintenanceTaskID) -> OperationHistoryEntry? {
        lock.lock()
        defer { lock.unlock() }
        _ = loadIfNeededLocked()
        return storedEntries.first {
            $0.module == .maintenance && $0.maintenanceTaskID == task.rawValue
        }
    }

    /// Clears all entries or only entries belonging to the specified module.
    func clear(module: OperationHistoryEntry.Module? = nil) {
        lock.lock()
        defer { lock.unlock() }
        guard loadIfNeededLocked() else { return }
        let previous = storedEntries
        if let module {
            storedEntries.removeAll { $0.module == module }
            guard storedEntries != previous else { return }
        } else {
            let fileExists = hasExistingFileLocked()
            guard !storedEntries.isEmpty || fileExists else { return }
            storedEntries = []
        }
        if !persistLocked() {
            storedEntries = previous
        }
    }

    // MARK: - Private

    private var targetFileURL: URL? {
        guard let directoryURL,
              directoryURL.isFileURL,
              !fileName.isEmpty,
              !fileName.contains("/"),
              !fileName.contains("\0")
        else { return nil }
        return directoryURL.appendingPathComponent(fileName, isDirectory: false)
    }

    private static func normalizedEntries(_ entries: [OperationHistoryEntry]) -> [OperationHistoryEntry] {
        let sorted = entries.enumerated().sorted { lhs, rhs in
            if lhs.element.timestamp != rhs.element.timestamp {
                return lhs.element.timestamp > rhs.element.timestamp
            }
            return lhs.offset < rhs.offset
        }
        return Array(sorted.prefix(maxEntries).map(\.element))
    }

    private static func isSafeDirectoryLocation(_ url: URL) -> Bool {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            return errno == ENOENT
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { return false }
        var freshURL = url
        freshURL.removeAllCachedResourceValues()
        if let values = try? freshURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            return values.isDirectory == true && values.isSymbolicLink != true
        }
        return true
    }

    private static func isSafeExistingRegularFile(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG
        else { return false }
        var freshURL = url
        freshURL.removeAllCachedResourceValues()
        if let values = try? freshURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) {
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
        return true
    }

    private func hasExistingFileLocked() -> Bool {
        guard let fileURL = targetFileURL else { return false }
        var info = stat()
        return lstat(fileURL.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    private func loadIfNeededLocked() -> Bool {
        if loaded { return true }
        guard let directoryURL, let fileURL = targetFileURL else {
            storedEntries = []
            return false
        }
        guard Self.isSafeDirectoryLocation(directoryURL) else {
            storedEntries = []
            return false
        }

        var fileInfo = stat()
        if lstat(fileURL.path, &fileInfo) != 0 {
            guard errno == ENOENT else {
                storedEntries = []
                return false
            }
            storedEntries = []
            loaded = true
            return true
        }

        guard Self.isSafeExistingRegularFile(fileURL) else {
            storedEntries = []
            return false
        }

        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([OperationHistoryEntry].self, from: data) {
            storedEntries = Self.normalizedEntries(decoded)
        } else {
            storedEntries = []
        }
        loaded = true
        return true
    }

    private func persistLocked() -> Bool {
        guard let directoryURL, let fileURL = targetFileURL else { return false }
        guard Self.isSafeDirectoryLocation(directoryURL) else { return false }
        guard PrivateFileStore.createDirectory(at: directoryURL) else { return false }

        var dirInfo = stat()
        guard lstat(directoryURL.path, &dirInfo) == 0,
              (dirInfo.st_mode & S_IFMT) == S_IFDIR,
              Self.isSafeDirectoryLocation(directoryURL)
        else { return false }

        var fileInfo = stat()
        if lstat(fileURL.path, &fileInfo) == 0 {
            guard Self.isSafeExistingRegularFile(fileURL) else { return false }
        } else if errno != ENOENT {
            return false
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(storedEntries) else { return false }
        return PrivateFileStore.write(data, to: fileURL)
    }
}
