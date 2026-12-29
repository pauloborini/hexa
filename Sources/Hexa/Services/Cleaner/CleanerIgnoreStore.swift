// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Darwin
import Foundation

/// Persistent ignore list for Cleaner scans and exclusions.
///
/// Normalizes aliases and existing ancestors while rejecting symbolic links
/// at the selected path. Disk access is on demand through `PrivateFileStore`.
final class CleanerIgnoreStore {
    static let shared = CleanerIgnoreStore()

    let directoryURL: URL?
    let fileName: String

    private let lock = NSLock()
    private var loaded = false
    private var paths: [String] = []
    private var pathLookup: Set<String> = []
    private var loadedVersion: FileVersion?

    private struct FileVersion: Equatable {
        let device: dev_t
        let inode: ino_t
        let seconds: time_t
        let nanoseconds: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            seconds = info.st_ctimespec.tv_sec
            nanoseconds = info.st_ctimespec.tv_nsec
        }
    }

    /// A batch starts on the serial deletion queue. Once a read fails, the
    /// rest of this batch stays blocked even if the file is repaired.
    final class DeletionCheck {
        private let store: CleanerIgnoreStore
        private let reserved = CleanerPolicy.reservedBrewCaches()
        private(set) var failed: Bool

        init(_ store: CleanerIgnoreStore) {
            self.store = store
            failed = !store.refresh()
        }

        func paths() -> Set<String>? {
            guard !failed, let paths = store.pathsForDeletion() else {
                failed = true
                return nil
            }
            return paths.union(reserved)
        }
    }

    /// Detect replacement and in-place changes without decoding the JSON
    /// for each file in a large batch.
    private func pathsForDeletion() -> Set<String>? {
        lock.lock()
        defer { lock.unlock() }
        guard let url = targetFileURL else { return nil }
        var info = stat()
        if lstat(url.path, &info) == 0 {
            if loadedVersion != FileVersion(info) { loaded = false }
        } else {
            guard errno == ENOENT, loadedVersion == nil else { return nil }
        }
        guard loadIfNeededLocked() else { return nil }
        return pathLookup
    }

    init(directoryURL: URL? = PrivateFileStore.containerURL,
         fileName: String = "cleaner-ignore-list.json") {
        self.directoryURL = directoryURL
        self.fileName = fileName
    }

    /// Loads persisted ignore paths lazily on first access.
    /// A missing file is valid on a new installation. Never replace unreadable exclusions.
    @discardableResult
    func loadIfNeeded() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return loadIfNeededLocked()
    }

    /// Revalidate the on-disk list before each scan or destructive batch.
    func refresh() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        loaded = false
        return loadIfNeededLocked()
    }

    /// Normalizes and adds an absolute non-symlink path to the ignore list.
    @discardableResult
    func add(_ path: String) -> Bool {
        guard let normalized = Self.normalizePath(path) else { return false }
        lock.lock()
        defer { lock.unlock() }
        loaded = false
        guard loadIfNeededLocked() else { return false }
        if storedPath(matching: normalized) != nil {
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
        guard let lexical = Self.canonicalPath(path) else { return false }
        lock.lock()
        defer { lock.unlock() }
        loaded = false
        guard loadIfNeededLocked() else { return false }
        guard let normalized = storedPath(matching: lexical) ?? storedPath(matching: Self.resolvedPath(lexical))
        else { return false }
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
        loaded = false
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
        return storedPath(matching: normalized) != nil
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
        if Self.matches(normalized, in: pathLookup) {
            return true
        }
        let folded = Self.foldedPath(normalized)
        return paths.contains {
            let ignored = Self.foldedPath($0)
            return folded == ignored || folded.hasPrefix(ignored + "/")
        } && Self.isCaseInsensitive(at: normalized)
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
        return resolvedPath(normalized)
    }

    // MARK: - Private

    private func storedPath(matching path: String) -> String? {
        if pathLookup.contains(path) { return path }
        let folded = Self.foldedPath(path)
        guard let match = paths.first(where: { Self.foldedPath($0) == folded }),
              Self.isCaseInsensitive(at: path) else { return nil }
        return match
    }

    static func foldedPath(_ path: String) -> String {
        path.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }

    static func matches(_ path: String, in paths: Set<String>, includingDescendants: Bool = false) -> Bool {
        paths.contains(path) || paths.contains {
            path.hasPrefix($0 + "/") || (includingDescendants && $0.hasPrefix(path + "/"))
        }
    }

    /// Query the containing volume. A missing leaf inherits the nearest
    /// accessible ancestor's naming behavior.
    static func isCaseInsensitive(at path: String) -> Bool {
        var url = URL(fileURLWithPath: path, isDirectory: false)
        while true {
            if let values = try? url.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]),
               let sensitive = values.volumeSupportsCaseSensitiveNames {
                return !sensitive
            }
            let parent = url.deletingLastPathComponent()
            guard !parent.path.isEmpty, parent.path != url.path else { return false }
            url = parent
        }
    }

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

    static func resolvedPath(_ path: String) -> String {
        var existing = path
        while true {
            if let resolved = UninstallerSupport.resolvedExistingPath(existing) {
                return resolved == "/" && existing == "/" ? path : resolved + path.dropFirst(existing.count)
            }
            let parent = (existing as NSString).deletingLastPathComponent
            guard !parent.isEmpty, parent != existing else { return path }
            existing = parent
        }
    }

    private static func isSymbolicLink(atPath path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFLNK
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
        guard let directoryURL, let fileURL = targetFileURL,
              UninstallerSupport.isSafeDirectoryLocation(directoryURL) else { return false }

        var info = stat()
        if lstat(fileURL.path, &info) != 0 {
            guard errno == ENOENT, pathLookup.isEmpty else { return false }
            loadedVersion = nil
            loaded = true
            return true
        }

        guard Self.isSafeExistingRegularFile(fileURL),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else { return false }
        var sanitized = Set<String>()
        for entry in decoded {
            guard let lexical = Self.canonicalPath(entry) else { return false }
            sanitized.insert(Self.normalizePath(entry) ?? lexical)
        }
        var current = stat()
        guard lstat(fileURL.path, &current) == 0, FileVersion(current) == FileVersion(info) else { return false }
        loadedVersion = FileVersion(info)
        pathLookup = sanitized
        paths = Array(sanitized).sorted()
        loaded = true
        return true
    }

    private func persistLocked() -> Bool {
        guard let directoryURL, let fileURL = targetFileURL else { return false }
        guard UninstallerSupport.isSafeDirectoryLocation(directoryURL) else { return false }
        guard PrivateFileStore.createDirectory(at: directoryURL) else { return false }

        var dirInfo = stat()
        guard lstat(directoryURL.path, &dirInfo) == 0,
              (dirInfo.st_mode & S_IFMT) == S_IFDIR,
              UninstallerSupport.isSafeDirectoryLocation(directoryURL)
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
