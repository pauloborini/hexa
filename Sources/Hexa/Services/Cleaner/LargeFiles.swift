// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import Foundation

/// Finds the large and old files of the user's own home folder and deletes a
/// confirmed selection. Read only until the user confirms: the
/// search lists, it never removes, and nothing here runs on a timer.
///
/// The rules, in order of importance:
/// 1. Home only. The walk starts at the home folder, never follows a symbolic
///    link and never leaves the device it started on, so no other volume and
///    no removable media is traversed.
/// 2. Both thresholds. A file is a candidate only when it is old enough and
///    big enough; the modification date and the allocated size decide.
/// 3. Nothing that cannot be reviewed. Package contents, system folders, the
///    Trash, this app's own data, hidden entries, symbolic links and cloud
///    items that are not downloaded stay out. A package is one item and is
///    never decomposed, so no byte is counted twice.
/// 4. Revalidate at the moment of removal. The identity the scan saw, the
///    scope of the home, the thresholds and the exclusions are checked again
///    for each item right before its move; anything that changed is refused
///    and reported, never moved.
enum LargeFiles {
    /// The two figures that make a file "large and old", both read from the
    /// persisted choices at the start of every search.
    struct Thresholds: Equatable {
        static let megabyte: Int64 = 1024 * 1024

        /// Days since the last modification.
        let ageDays: Int
        /// Allocated bytes the item must reach.
        let minimumBytes: Int64

        /// The defaults D9 settled: 180 days and 500 MB.
        static let standard = Thresholds(
            ageDays: CleanerPolicy.defaultLargeFileAgeDays,
            minimumBytes: Int64(CleanerPolicy.defaultLargeFileSizeMegabytes) * megabyte)

        /// The saved choice. A value that is not one of the fixed choices is
        /// brought to the nearest one, so a restored backup cannot inject an
        /// arbitrary number; a key that was never written falls back to the
        /// defaults of D9.
        static func persisted(in defaults: UserDefaults = .standard) -> Thresholds {
            let savedAge = defaults.object(forKey: DefaultsKey.cleanerLargeFileAgeDays) as? Int
            let savedMegabytes = defaults.object(forKey: DefaultsKey.cleanerLargeFileSizeMegabytes) as? Int
            return Thresholds(
                ageDays: CleanerPolicy.sanitizedLargeFileAgeDays(savedAge ?? CleanerPolicy.defaultLargeFileAgeDays),
                minimumBytes: Int64(CleanerPolicy.sanitizedLargeFileSizeMegabytes(
                    savedMegabytes ?? CleanerPolicy.defaultLargeFileSizeMegabytes)) * megabyte)
        }

        /// Both thresholds, never one of them.
        func accepts(size: Int64, modified: Date, now: Date = Date()) -> Bool {
            guard size >= minimumBytes, size > 0 else { return false }
            return modified <= now.addingTimeInterval(-Double(ageDays) * 86_400)
        }
    }

    /// One offered file or package. It carries no selection: the user marks
    /// what they want in the interface, and nothing is marked by the search.
    struct Candidate: Identifiable, Equatable {
        let id: String
        let url: URL
        /// Allocated bytes of the file, or of the whole package as one item.
        let size: Int64
        /// The modification date the age threshold was read against.
        let modified: Date
        /// The identity observed at scan time: the proof re-read before a move.
        let identity: UninstallerSupport.FileIdentity
        /// A package is one item; its contents are never offered.
        let isPackage: Bool

        var name: String { url.lastPathComponent }

        init(url: URL, size: Int64, modified: Date,
             identity: UninstallerSupport.FileIdentity, isPackage: Bool) {
            self.id = url.standardizedFileURL.path
            self.url = url
            self.size = size
            self.modified = modified
            self.identity = identity
            self.isPackage = isPackage
        }
    }

    /// Why a path is never offered. The first match wins, so a path can report
    /// the reason the user is most likely to recognize.
    enum Exclusion: Equatable {
        /// Not inside the home folder.
        case outsideHome
        /// The Trash of the home folder.
        case trash
        /// This app's own data.
        case ownData
        /// A folder macOS manages, never a file of the user's own.
        case systemDirectory
        /// A dot file, or an entry macOS flags as hidden.
        case hidden
        /// A symbolic link: never listed, never followed.
        case symbolicLink
        /// A cloud item whose current version is not downloaded: it holds no
        /// local bytes to free, and moving it moves nothing real.
        case cloudNotDownloaded
    }

    /// Broad file kind used for in-memory filtering of search results.
    enum FileTypeCategory: String, CaseIterable, Identifiable, Equatable {
        case video
        case audio
        case image
        case archive
        case document
        case package
        case other

        var id: String { rawValue }

        private static let videoExtensions: Set<String> = [
            "mp4", "mov", "mkv", "avi", "m4v", "webm", "wmv", "flv", "ts", "mts", "m2ts",
        ]
        private static let audioExtensions: Set<String> = [
            "mp3", "wav", "flac", "aac", "m4a", "ogg", "aiff", "alac", "opus", "wma",
        ]
        private static let imageExtensions: Set<String> = [
            "jpg", "jpeg", "png", "heic", "heif", "raw", "cr2", "nef", "arw", "dng",
            "tiff", "tif", "psd", "webp", "gif", "svg", "bmp",
        ]
        private static let archiveExtensions: Set<String> = [
            "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar",
            "dmg", "iso", "pkg", "img", "sparsebundle", "sparseimage",
        ]
        private static let documentExtensions: Set<String> = [
            "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx",
            "pages", "numbers", "key", "txt", "md", "rtf", "csv", "epub",
        ]
        private static let packageExtensions: Set<String> = [
            "app", "photoslibrary", "fcpbundle", "xcodeproj", "xcarchive", "vmwarevm", "utm",
        ]

        /// Classifies `candidate` purely in memory without touching the disk.
        static func category(for candidate: Candidate) -> FileTypeCategory {
            if candidate.isPackage { return .package }
            let ext = candidate.url.pathExtension.lowercased()
            if videoExtensions.contains(ext) { return .video }
            if audioExtensions.contains(ext) { return .audio }
            if imageExtensions.contains(ext) { return .image }
            if archiveExtensions.contains(ext) { return .archive }
            if documentExtensions.contains(ext) { return .document }
            if packageExtensions.contains(ext) { return .package }
            return .other
        }
    }

    /// In-memory sort options for `SearchResult.candidates`.
    enum SortOrder: String, CaseIterable, Identifiable, Equatable {
        case sizeDescending
        case oldestFirst
        case newestFirst

        var id: String { rawValue }

        fileprivate func sortsBefore(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
            switch self {
            case .sizeDescending:
                if lhs.size != rhs.size { return lhs.size > rhs.size }
                return lhs.id < rhs.id
            case .oldestFirst:
                if lhs.modified != rhs.modified { return lhs.modified < rhs.modified }
                if lhs.size != rhs.size { return lhs.size > rhs.size }
                return lhs.id < rhs.id
            case .newestFirst:
                if lhs.modified != rhs.modified { return lhs.modified > rhs.modified }
                if lhs.size != rhs.size { return lhs.size > rhs.size }
                return lhs.id < rhs.id
            }
        }
    }

    /// Pure in-memory filter and sort criteria over a `SearchResult`.
    struct Filter: Equatable {
        var topFolder: String?
        var category: FileTypeCategory?
        var sortOrder: SortOrder

        init(topFolder: String? = nil,
             category: FileTypeCategory? = nil,
             sortOrder: SortOrder = .sizeDescending) {
            self.topFolder = topFolder
            self.category = category
            self.sortOrder = sortOrder
        }
    }

    /// What one search found. It carries no selection and no removal path, so
    /// the list can never clean anything by accident.
    struct SearchResult: Equatable {
        /// Largest first.
        let candidates: [Candidate]
        /// The paths the walk could not read, with the reason.
        let denied: [SpaceMapDenial]
        /// A cancel ended the walk: the list is what was found so far.
        let cancelled: Bool

        static let empty = SearchResult(candidates: [], denied: [], cancelled: false)

        /// A finished search that found nothing: a result, not a search still
        /// running.
        var isEmpty: Bool { candidates.isEmpty }

        var totalSize: Int64 { candidates.reduce(0) { $0 + $1.size } }

        func markedCancelled() -> SearchResult {
            SearchResult(candidates: candidates, denied: denied, cancelled: true)
        }

        /// Returns candidates filtered and sorted in memory with no disk walk.
        func filtered(home: String = NSHomeDirectory(), filter: Filter = Filter()) -> [Candidate] {
            LargeFiles.filteredCandidates(in: self, home: home, filter: filter)
        }
    }

    /// What happened to one item of a confirmed removal.
    enum Outcome: Equatable {
        case deleted(size: Int64)
        /// The item is no longer what the scan saw: left in place.
        case refused
        /// The move itself failed: left in place, reported, never counted as
        /// a success.
        case failed

        var isFailure: Bool {
            if case .deleted = self { return false }
            return true
        }
    }

    /// The result of a removal for one item, in the order the items were given.
    struct RemovalReport: Identifiable, Equatable {
        let id: String
        let url: URL
        let size: Int64
        let outcome: Outcome

        var isFailure: Bool { outcome.isFailure }

        init(candidate: Candidate, outcome: Outcome) {
            id = candidate.id
            url = candidate.url
            if case let .deleted(bytes) = outcome { size = bytes } else { size = candidate.size }
            self.outcome = outcome
        }
    }

    /// Every rule that keeps a path out of the list, in one place. `values` is
    /// read by the caller so the walk reuses the same read; a nil value only
    /// means the resource read failed, and the path is still checked by scope,
    /// name and link.
    static func exclusion(for url: URL, home: URL,
                          values: URLResourceValues?) -> Exclusion? {
        let path = url.standardizedFileURL.path
        let homePath = home.standardizedFileURL.path
        guard path.hasPrefix(homePath + "/") else { return .outsideHome }
        if isInside(path, homePath + "/.Trash") { return .trash }
        if ownDataPaths(home: homePath).contains(where: { isInside(path, $0) }) { return .ownData }
        if systemPaths(home: homePath).contains(where: { isInside(path, $0) }) { return .systemDirectory }
        // A dot name hides everything below it: the entry and its contents.
        if path.dropFirst(homePath.count + 1).split(separator: "/").contains(where: { $0.hasPrefix(".") })
            || values?.isHidden == true {
            return .hidden
        }
        if UninstallerSupport.isSymbolicLink(url) { return .symbolicLink }
        if isCloudPlaceholder(isUbiquitous: values?.isUbiquitousItem == true,
                              status: values?.ubiquitousItemDownloadingStatus) {
            return .cloudNotDownloaded
        }
        return nil
    }

    /// A cloud item is only offered once its current version is on this Mac:
    /// a placeholder has no local bytes, and an outdated copy is not the file
    /// the age threshold would be judged against.
    static func isCloudPlaceholder(isUbiquitous: Bool,
                                   status: URLUbiquitousItemDownloadingStatus?) -> Bool {
        guard isUbiquitous else { return false }
        return status != URLUbiquitousItemDownloadingStatus.current
    }

    /// The folders macOS manages, plus the user's own `Library` and
    /// `Applications`, which are excluded too. The Cleaner already owns the
    /// caches, logs and containers inside `Library`, and installed apps in
    /// `Applications` belong to the app tools, so listing either folder here
    /// would offer bytes another tool already reaches: no byte is counted
    /// twice. A system root that holds the home folder itself is left out of
    /// the list, so a home under `/var` is not excluded by its own ancestor.
    static func systemPaths(home: String) -> [String] {
        let roots = ["/Applications", "/Library", "/System", "/Users", "/Volumes",
                     "/bin", "/cores", "/dev", "/etc", "/opt", "/private", "/sbin", "/usr", "/var"]
        return roots.filter { !isInside(home, $0) } + [home + "/Library", home + "/Applications"]
    }

    /// This app's own data, never offered to the user as a file to remove.
    static func ownDataPaths(home: String) -> [String] {
        ["/Library/Application Support/hexa",
         "/Library/Application Support/io.github.pauloborini.hexa",
         "/Library/Caches/io.github.pauloborini.hexa",
         "/Library/Containers/io.github.pauloborini.hexa",
         "/Library/Group Containers/io.github.pauloborini.hexa",
         "/Library/HTTPStorages/io.github.pauloborini.hexa",
         "/Library/Preferences/io.github.pauloborini.hexa.plist",
         "/.hexa"].map { home + $0 }
    }

    /// Whether `path` is `root` itself or lives inside it.
    static func isInside(_ path: String, _ root: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }

    // MARK: - In-Memory Filtering & Ignored Paths

    /// Standardizes an absolute path and expands macOS system root aliases
    /// (`/var`, `/tmp`, `/etc`) to `/private/...` without resolving leaf symlinks.
    private static func canonicalPath(_ rawPath: String) -> String? {
        guard !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !rawPath.contains("\0"),
              rawPath.hasPrefix("/")
        else { return nil }
        var components: [Substring] = []
        for component in rawPath.split(separator: "/") {
            switch component {
            case ".": continue
            case "..": _ = components.popLast()
            default: components.append(component)
            }
        }
        guard let root = components.first else { return nil }
        if root == "var" || root == "tmp" || root == "etc" {
            components.insert("private", at: 0)
        }
        return "/" + components.joined(separator: "/")
    }

    private struct NormalizedIgnoredPaths {
        let exact: Set<String>
        let folded: Set<String>

        static let empty = NormalizedIgnoredPaths(exact: [], folded: [])
        var isEmpty: Bool { exact.isEmpty }
    }

    private static func normalizedIgnoredPaths(_ rawPaths: Set<String>) -> NormalizedIgnoredPaths {
        guard !rawPaths.isEmpty else { return .empty }
        var exact = Set<String>()
        exact.reserveCapacity(rawPaths.count)
        for raw in rawPaths {
            guard let canonical = canonicalPath(raw) else { continue }
            exact.insert(canonical)
        }
        return NormalizedIgnoredPaths(exact: exact, folded: Set(exact.map(CleanerIgnoreStore.foldedPath)))
    }

    private static func isIgnored(_ url: URL, normalized: NormalizedIgnoredPaths,
                                  includingDescendants: Bool = false) -> Bool {
        guard !normalized.isEmpty, url.isFileURL,
              let path = canonicalPath(url.path)
        else { return false }
        return CleanerIgnoreStore.matches(path, in: normalized.exact, includingDescendants: includingDescendants)
            || (CleanerIgnoreStore.matches(CleanerIgnoreStore.foldedPath(path), in: normalized.folded,
                                           includingDescendants: includingDescendants)
                && CleanerIgnoreStore.isCaseInsensitive(at: path))
    }

    /// Whether `url` itself or an ancestor directory matches `ignoredPaths`.
    /// Compares standardized paths and `/private`-expanded canonical forms for
    /// `/var`, `/tmp`, and `/etc` without resolving leaf symbolic links.
    static func isIgnored(_ url: URL, ignoredPaths: Set<String>,
                          includingDescendants: Bool = false) -> Bool {
        guard !ignoredPaths.isEmpty, url.isFileURL else { return false }
        let normalized = normalizedIgnoredPaths(ignoredPaths)
        guard !normalized.isEmpty else { return false }
        return isIgnored(url, normalized: normalized, includingDescendants: includingDescendants)
    }

    /// Extracts the first directory component relative to `home` when `url` is
    /// located inside `home/<folder>/...`. Directories at the root can be
    /// included for packages and the space map. Direct files remain ungrouped.
    static func topFolder(for url: URL, home: String = NSHomeDirectory(),
                          includesTopLevelDirectory: Bool = false) -> String? {
        guard url.isFileURL,
              let homePath = canonicalPath(home),
              let filePath = canonicalPath(url.path)
        else { return nil }
        let prefix = homePath + "/"
        guard filePath.hasPrefix(prefix) else { return nil }
        let relative = filePath.dropFirst(prefix.count)
        let segments = relative.split(separator: "/", omittingEmptySubsequences: true)
        guard let first = segments.first, segments.count >= 2 || includesTopLevelDirectory else { return nil }
        return String(first)
    }

    /// Returns the unique, sorted list of top-level home folders represented in
    /// `result.candidates`, computed purely in memory.
    static func availableTopFolders(in result: SearchResult,
                                      home: String = NSHomeDirectory()) -> [String] {
        var folders = Set<String>()
        for candidate in result.candidates {
            if let folder = topFolder(for: candidate.url, home: home,
                                      includesTopLevelDirectory: candidate.isPackage) {
                folders.insert(folder)
            }
        }
        return folders.sorted {
            let order = $0.localizedStandardCompare($1)
            if order != .orderedSame { return order == .orderedAscending }
            return $0 < $1
        }
    }

    /// Filters and sorts `result.candidates` purely in memory with no disk walk.
    static func filteredCandidates(in result: SearchResult,
                                   home: String = NSHomeDirectory(),
                                   filter: Filter = Filter()) -> [Candidate] {
        result.candidates
            .filter { candidate in
                if let requiredFolder = filter.topFolder,
                   topFolder(for: candidate.url, home: home,
                             includesTopLevelDirectory: candidate.isPackage) != requiredFolder {
                    return false
                }
                if let requiredCategory = filter.category,
                   FileTypeCategory.category(for: candidate) != requiredCategory {
                    return false
                }
                return true
            }
            .sorted(by: filter.sortOrder.sortsBefore)
    }

    // MARK: - Search

    private static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isRegularFileKey, .isPackageKey, .isHiddenKey, .isSymbolicLinkKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentModificationDateKey,
        .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
    ]

    /// Walks `home` and lists the files and packages that meet both
    /// thresholds while skipping `ignoredPaths`. Only an explicit request calls
    /// this. Intermediate snapshots are throttled so the list fills in before
    /// the end; once `cancellation` is cancelled the walk stops and returns what
    /// it found.
    static func search(home: String = NSHomeDirectory(),
                       thresholds: Thresholds,
                       ignoredPaths: Set<String> = [],
                       cancellation: CleanerSupport.ScanCancellation? = nil,
                       onProgress: ((SearchResult) -> Void)? = nil) -> SearchResult {
        let fm = FileManager.default
        let homeURL = URL(fileURLWithPath: home, isDirectory: true).standardizedFileURL
        let normalizedIgnored = normalizedIgnoredPaths(ignoredPaths)
        var candidates: [Candidate] = []
        var denied: [SpaceMapDenial] = []

        func isCancelled() -> Bool { cancellation?.isCancelled == true }
        func snapshot() -> SearchResult {
            SearchResult(candidates: candidates.sorted(by: SortOrder.sizeDescending.sortsBefore),
                         denied: denied, cancelled: isCancelled())
        }

        // A home that cannot be read is a refusal, never an empty list.
        guard fm.fileExists(atPath: homeURL.path),
              let physicalHome = UninstallerSupport.physicalRemovalURL(homeURL),
              UninstallerSupport.resolvedExistingPath(physicalHome.path) == physicalHome.path,
              let homeDevice = SpaceInventory.device(of: homeURL) else {
            return SearchResult(candidates: [], denied: [SpaceMapDenial(url: homeURL, reason: .unavailable)],
                                cancelled: false)
        }
        if isIgnored(homeURL, normalized: normalizedIgnored) {
            return snapshot()
        }
        guard let enumerator = fm.enumerator(
            at: homeURL,
            includingPropertiesForKeys: resourceKeys,
            options: [],
            errorHandler: { failed, error in
                denied.append(SpaceMapDenial(url: failed, reason: SpaceInventory.reason(for: error)))
                return true
            }) else {
            return SearchResult(candidates: [], denied: [SpaceMapDenial(url: homeURL, reason: .unavailable)],
                                cancelled: false)
        }

        var lastPublication: UInt64?
        for case let url as URL in enumerator {
            autoreleasepool { }
            if isCancelled() { break }
            let values = try? url.resourceValues(forKeys: Set(resourceKeys))
            if values?.isSymbolicLink == true { continue }
            let isDirectory = values?.isDirectory == true
            // An ignored or excluded folder is never entered, so nothing inside it is read.
            if isIgnored(url, normalized: normalizedIgnored)
                || exclusion(for: url, home: homeURL, values: values) != nil {
                if isDirectory { enumerator.skipDescendants() }
                continue
            }
            // A mount point is another volume: never walked and never listed.
            if isDirectory, SpaceInventory.device(of: url) != homeDevice {
                enumerator.skipDescendants()
                continue
            }
            let isPackage = isDirectory && values?.isPackage == true
            // A plain folder is walked, never listed.
            guard isPackage || values?.isRegularFile == true else { continue }
            // A package is one item: its contents are never offered.
            if isPackage {
                enumerator.skipDescendants()
                if isIgnored(url, normalized: normalizedIgnored, includingDescendants: true) { continue }
            }
            guard let identity = UninstallerSupport.fileIdentity(at: url),
                  let modified = values?.contentModificationDate else { continue }
            let size = isPackage
                ? JunkCleaner.directorySize(of: url, fm: fm, cancellation: cancellation)
                : Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
            guard thresholds.accepts(size: size, modified: modified) else { continue }
            candidates.append(Candidate(url: url, size: size, modified: modified,
                                        identity: identity, isPackage: isPackage))
            let now = DispatchTime.now().uptimeNanoseconds
            if let onProgress, lastPublication.map({ now - $0 >= 100_000_000 }) != false {
                onProgress(snapshot())
                lastPublication = now
            }
        }
        return snapshot()
    }

    // MARK: - Removal

    private static func validatedSize(_ candidate: Candidate, home: String,
                                 thresholds: Thresholds,
                                 normalizedIgnored: NormalizedIgnoredPaths) -> Int64? {
        let homeURL = URL(fileURLWithPath: home, isDirectory: true).standardizedFileURL
        let url = candidate.url.standardizedFileURL
        guard url.path.hasPrefix(homeURL.path + "/") else { return nil }
        guard !isIgnored(url, normalized: normalizedIgnored, includingDescendants: candidate.isPackage),
              let physicalURL = UninstallerSupport.physicalRemovalURL(url),
              let physicalHome = UninstallerSupport.physicalRemovalURL(homeURL),
              physicalURL.path.hasPrefix(physicalHome.path + "/"),
              UninstallerSupport.resolvedExistingPath(physicalURL.path) == physicalURL.path,
              SpaceInventory.device(of: physicalURL) == SpaceInventory.device(of: physicalHome)
        else { return nil }
        guard !UninstallerSupport.isSymbolicLink(url),
              UninstallerSupport.fileIdentity(at: url) == candidate.identity else { return nil }
        let values = try? url.resourceValues(forKeys: Set(resourceKeys))
        guard exclusion(for: url, home: homeURL, values: values) == nil else { return nil }
        let isPackage = values?.isPackage == true
        guard isPackage == candidate.isPackage,
              isPackage || values?.isRegularFile == true,
              let modified = values?.contentModificationDate else { return nil }
        let size = isPackage
            ? JunkCleaner.directorySize(of: url, fm: .default)
            : Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        guard thresholds.accepts(size: size, modified: modified),
              UninstallerSupport.fileIdentity(at: url) == candidate.identity else { return nil }
        if !isPackage {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            if info.st_nlink > 1 { return 0 }
        }
        return size
    }

    /// Whether the item is still exactly what the scan offered: inside the
    /// home, not ignored, not a link, still meeting both thresholds, still
    /// outside every exclusion and still carrying the identity the scan
    /// observed. This runs right before each move, so a file replaced in the
    /// meantime is refused instead of deleted.
    static func validate(_ candidate: Candidate, home: String = NSHomeDirectory(),
                         thresholds: Thresholds,
                         ignoredPaths: Set<String> = []) -> Bool {
        validatedSize(candidate, home: home, thresholds: thresholds,
                 normalizedIgnored: normalizedIgnoredPaths(ignoredPaths)) != nil
    }

    /// Revalidate each confirmed candidate immediately before deleting it.
    static func remove(_ candidates: [Candidate],
                      confirmed: Bool,
                      home: String = NSHomeDirectory(),
                      thresholds: Thresholds,
                      ignoredPaths: Set<String> = [],
                      currentIgnoredPaths: (() -> Set<String>?)? = nil,
                      delete: (URL) throws -> Void) -> [RemovalReport] {
        guard confirmed else { return [] }
        let initialIgnored = normalizedIgnoredPaths(ignoredPaths)
        var reports: [RemovalReport] = []
        for candidate in candidates {
            let normalizedIgnored: NormalizedIgnoredPaths
            if let currentIgnoredPaths {
                guard let paths = currentIgnoredPaths() else {
                    reports.append(RemovalReport(candidate: candidate, outcome: .refused))
                    continue
                }
                normalizedIgnored = normalizedIgnoredPaths(paths)
            } else {
                normalizedIgnored = initialIgnored
            }
            guard let size = validatedSize(candidate, home: home, thresholds: thresholds,
                           normalizedIgnored: normalizedIgnored) else {
                reports.append(RemovalReport(candidate: candidate, outcome: .refused))
                continue
            }
            do {
                if let currentIgnoredPaths {
                    guard let paths = currentIgnoredPaths(),
                          !isIgnored(candidate.url, ignoredPaths: paths, includingDescendants: candidate.isPackage) else {
                        reports.append(RemovalReport(candidate: candidate, outcome: .refused))
                        continue
                    }
                }
                try delete(candidate.url)
                reports.append(RemovalReport(candidate: candidate, outcome: .deleted(size: size)))
            } catch {
                reports.append(RemovalReport(candidate: candidate, outcome: .failed))
            }
        }
        return reports
    }
}
