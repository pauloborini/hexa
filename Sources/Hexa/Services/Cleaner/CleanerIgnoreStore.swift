// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Darwin
import Foundation

/// Persistent ignore list for Cleaner scans and exclusions.
///
/// Paths are normalized syntactically without resolving ancestor system links
/// such as `/var -> /private/var`, while symbolic links at the target path
/// (including broken links) are rejected via `lstat`. Disk reads and writes
/// happen strictly on demand through `PrivateFileStore` (`0700`/`0600`).
final class CleanerIgnoreStore {
    static let shared = CleanerIgnoreStore()

    let directoryURL: URL?
    let fileName: String

    private let lock = NSLock()
    private var loaded = false
    private var paths: [String] = []
    private var pathLookup: Set<String> = []

    init(directoryURL: URL? = PrivateFileStore.containerURL,
         fileName: String = "cleaner-ignore-list.json") {
        self.directoryURL = directoryURL
        self.fileName = fileName
    }

    /// Loads persisted ignore paths lazily on first access.
    /// Absent or corrupted JSON degrades cleanly to an empty list without crashing;
    /// symlink targets or directories are rejected.
    @discardableResult
    func loadIfNeeded() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return loadIfNeededLocked()
    }

    /// Normalizes and adds an absolute non-symlink path to the ignore list.
    @discardableResult
    func add(_ path: String) -> Bool {
        guard let normalized = Self.normalizePath(path) else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard loadIfNeededLocked() else { return false }
        if pathLookup.contains(normalized) {
            return true
        }
        let previousPaths = paths
        let previousLookup = pathLookup
        pathLookup.insert(normalized)
        paths = Array(pathLookup).sorted()
        guard persistLocked() else {
            paths = previousPaths
            pathLookup = previousLookup
            return false
        }
        return true
    }

    /// Normalizes and adds an absolute file URL to the ignore list.
    @discardableResult
    func add(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        return add(url.path)
    }

    /// Removes a normalized path from the ignore list.
    @discardableResult
    func remove(_ path: String) -> Bool {
        guard let normalized = Self.canonicalPath(path) else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard loadIfNeededLocked() else { return false }
        guard pathLookup.contains(normalized) else { return false }
        let previousPaths = paths
        let previousLookup = pathLookup
        pathLookup.remove(normalized)
        paths = Array(pathLookup).sorted()
        guard persistLocked() else {
            paths = previousPaths
            pathLookup = previousLookup
            return false
        }
        return true
    }

    /// Removes a file URL from the ignore list.
    @discardableResult
    func remove(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        return remove(url.path)
    }

    /// Restores an ignored path back into scans by removing it from the ignore list.
    @discardableResult
    func restore(_ path: String) -> Bool {
        remove(path)
    }

    /// Restores an ignored file URL back into scans by removing it from the ignore list.
    @discardableResult
    func restore(_ url: URL) -> Bool {
        remove(url)
    }

    /// Removes all paths from the ignore list and updates disk storage if present.
    func clear() {
        lock.lock()
        defer { lock.unlock() }
        guard loadIfNeededLocked() else { return }
        let previousPaths = paths
        let previousLookup = pathLookup
        let fileExists = hasExistingFileLocked()
        guard !previousPaths.isEmpty || fileExists else { return }
        paths = []
        pathLookup = []
        if !persistLocked() {
            paths = previousPaths
            pathLookup = previousLookup
        }
    }

    /// Returns whether the exact normalized file URL is present in the ignore list.
    func contains(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        return contains(path: url.path)
    }

    /// Returns whether the exact normalized path is present in the ignore list.
    func contains(path: String) -> Bool {
        guard let normalized = Self.normalizePath(path) else { return false }
        lock.lock()
        defer { lock.unlock() }
        _ = loadIfNeededLocked()
        return pathLookup.contains(normalized)
    }

    /// Returns whether the path itself or any of its ancestor directories is ignored.
    func isIgnored(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        return isIgnored(path: url.path)
    }

    /// Returns whether the path itself or any of its ancestor directories is ignored.
    func isIgnored(path: String) -> Bool {
        guard let normalized = Self.normalizePath(path) else { return false }
        lock.lock()
        defer { lock.unlock() }
        _ = loadIfNeededLocked()
        if pathLookup.contains(normalized) {
            return true
        }
        return paths.contains { normalized.hasPrefix($0 + "/") }
    }

    /// Returns all ignored paths sorted deterministically.
    func allPaths() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        _ = loadIfNeededLocked()
        return paths
    }

    /// Returns all ignored paths as a normalized set for O(1) scan filtering.
    func pathSet() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        _ = loadIfNeededLocked()
        return pathLookup
    }

    /// Validates and standardizes an absolute path, rejecting blanks, NUL bytes,
    /// relative paths, root `/`, and target symlinks (including broken links).
    static func normalizePath(_ rawPath: String) -> String? {
        guard let normalized = canonicalPath(rawPath),
              !isSymbolicLink(atPath: normalized)
        else { return nil }
        return normalized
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

    private static func canonicalPath(_ rawPath: String) -> String? {
        guard !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !rawPath.contains("\0"),
              rawPath.hasPrefix("/")
        else { return nil }
        let rawURL = URL(fileURLWithPath: rawPath)
        guard rawURL.standardized.path != "/" else { return nil }
        let normalized = rawURL.standardizedFileURL.path
        guard !normalized.isEmpty,
              normalized != "/",
              normalized.hasPrefix("/"),
              !normalized.contains("\0")
        else { return nil }
        return normalized
    }

    private static func isSymbolicLink(atPath path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFLNK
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
            paths = []
            pathLookup = []
            return false
        }
        guard Self.isSafeDirectoryLocation(directoryURL) else {
            paths = []
            pathLookup = []
            return false
        }

        var fileInfo = stat()
        if lstat(fileURL.path, &fileInfo) != 0 {
            guard errno == ENOENT else {
                paths = []
                pathLookup = []
                return false
            }
            paths = []
            pathLookup = []
            loaded = true
            return true
        }

        guard Self.isSafeExistingRegularFile(fileURL) else {
            paths = []
            pathLookup = []
            return false
        }

        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            var sanitized: Set<String> = []
            for entry in decoded {
                if let normalized = Self.normalizePath(entry) {
                    sanitized.insert(normalized)
                }
            }
            pathLookup = sanitized
            paths = Array(sanitized).sorted()
        } else {
            pathLookup = []
            paths = []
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
        guard let data = try? encoder.encode(paths) else { return false }
        return PrivateFileStore.write(data, to: fileURL)
    }
}
