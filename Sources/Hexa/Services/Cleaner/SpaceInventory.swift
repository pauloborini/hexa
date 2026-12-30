// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Darwin
import Foundation

/// One informational line of "Onde está o espaço": a known large folder, its
/// allocated size and its path. It is not an `Item` and has no selection flag
/// and no removal path, so `cleanSelected` and `mayRemove` cannot reach it.
struct SpaceInventoryRow: Identifiable, Equatable {
    let location: SpaceInventory.Location
    let url: URL
    let size: Int64
    var partial = false

    var id: String { url.path }
}

/// One measured folder of the space map: the folder, the bytes it holds and
/// whether part of it could not be read. It is not an `Item`: it has no
/// selection flag and no removal path, so the map can never clean anything.
struct SpaceMapEntry: Identifiable, Equatable {
    let url: URL
    let size: Int64
    /// A denied descendant cut the walk short: the size is a floor, never a
    /// complete total.
    let partial: Bool

    var id: String { url.path }
}

/// A path the walk could not read, kept with the reason it failed.
struct SpaceMapDenial: Identifiable, Equatable {
    /// Why the read failed. It is the app's own word, never the system's
    /// localized message, so the section can say it in the user's language.
    enum Reason: Equatable {
        case accessDenied
        case unavailable
    }

    let url: URL
    let reason: Reason

    var id: String { url.path }
}

/// The figures of one volume. A read that failed stays unavailable (`nil`) and
/// is never reported as zero.
struct SpaceVolume: Equatable {
    let total: Int64?
    let free: Int64?

    var isAvailable: Bool { total != nil && free != nil }

    /// Used is the difference of the two figures read from the same volume.
    var used: Int64? {
        guard let total, let free else { return nil }
        return max(0, total - free)
    }

    /// Strictly below 10 percent free.
    var lowSpace: Bool {
        guard let total, let free, total > 0 else { return false }
        return Double(free) / Double(total) < 0.1
    }

    /// Reads the volume that holds `url`. A refused read leaves both figures out.
    static func read(for url: URL) -> SpaceVolume {
        let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        return SpaceVolume(total: values?.volumeTotalCapacity.map(Int64.init),
                           free: values?.volumeAvailableCapacity.map(Int64.init))
    }
}

/// The estimated system data: the measured first-level children of `~/Library`.
/// The estimate is partial by construction and is never derived from what is
/// left on the volume.
struct SpaceSystemData: Equatable {
    let size: Int64
    let partial: Bool
}

/// The measured space map: the largest folders, the refusals met, the volume
/// figures and the estimated system data. Read-only: it carries no selection,
/// no `Item` and no removal path, so nothing here can be cleaned.
struct SpaceMap: Equatable {
    /// How many folders the ranking shows.
    static let rankingLimit = 10

    /// Every measured folder, largest first.
    let entries: [SpaceMapEntry]
    let denials: [SpaceMapDenial]
    let volume: SpaceVolume
    let systemData: SpaceSystemData?
    /// A cancel ended the walk: the figures are what was measured so far.
    let cancelled: Bool

    /// The ten largest measured folders.
    var ranking: [SpaceMapEntry] { Array(entries.prefix(Self.rankingLimit)) }

    /// The sum of every measured folder. It counts each byte once by
    /// construction: `~/Library` is measured through its children and is never
    /// an entry itself. `systemData` is the sum of those same children, so it
    /// is not added here again.
    var measuredTotal: Int64 { entries.reduce(0) { $0 + $1.size } }

    /// Nothing was measured and nothing was refused.
    var isEmpty: Bool { entries.isEmpty && denials.isEmpty }

    /// The same map, marked as the result of a cancelled walk.
    func markedCancelled() -> SpaceMap {
        SpaceMap(entries: entries, denials: denials, volume: volume,
                 systemData: systemData, cancelled: true)
    }
}

/// Read-only bridge hint telling which workflow owns a measured path in the
/// directory drilldown. Never encodes a removal flag or destructive target.
enum SpaceMapActionHint: Equatable {
    case cleaner
    case largeFiles(topFolder: String)
    case localModels

    /// Pure read-only classifier for a path under `home`.
    /// Returns `nil` for symbolic links, informational/protected locations,
    /// Hexa's own data, hidden paths outside known buckets, and paths outside `home`.
    static func classify(_ url: URL, home: String = NSHomeDirectory(),
                         isDirectory: Bool? = nil) -> SpaceMapActionHint? {
        guard !UninstallerSupport.isSymbolicLink(url) else { return nil }

        let homePath = canonicalPath(home)
        let path = canonicalPath(url.path)
        let homePrefix = homePath == "/" ? "/" : homePath + "/"
        guard path.hasPrefix(homePrefix) else { return nil }

        let relative = String(path.dropFirst(homePrefix.count))
        guard !relative.isEmpty else { return nil }

        if isReadOnlyExcluded(relative: relative) {
            return nil
        }
        if isLocalModelLocation(relative: relative) {
            return .localModels
        }
        if isCleanerLocation(relative: relative) {
            return .cleaner
        }
        guard LargeFiles.exclusion(for: URL(fileURLWithPath: path),
                                   home: URL(fileURLWithPath: homePath), values: nil) == nil,
              let topFolder = LargeFiles.topFolder(
                for: url, home: home,
                includesTopLevelDirectory: isDirectory ?? ((try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true)
              ) else { return nil }
        return .largeFiles(topFolder: topFolder)
    }

    private static let readOnlyRelativeRoots: [String] = [
        ".codex",
        ".gemini",
        "Library/Application Support/Cursor",
        ".zcode/cli",
        "Library/Application Support/Claude/vm_bundles",
        "Library/Application Support/Claude/claude-code-sessions",
        "Library/Developer/CoreSimulator/Devices",
        // Own app data stays informational and is never surfaced as cleanable.
        "Library/Application Support/hexa",
        "Library/Application Support/Hexa",
        "Library/Application Support/io.github.pauloborini.hexa",
        "Library/Application Support/io.github.pauloborini.hexa.dev",
        "Library/Caches/io.github.pauloborini.hexa",
        "Library/Caches/io.github.pauloborini.hexa.dev",
        "Library/Logs/io.github.pauloborini.hexa",
        "Library/Logs/io.github.pauloborini.hexa.dev",
        "Library/Containers/io.github.pauloborini.hexa",
        "Library/Containers/io.github.pauloborini.hexa.dev",
        "Library/Group Containers/io.github.pauloborini.hexa",
        "Library/Group Containers/io.github.pauloborini.hexa.dev",
        "Library/HTTPStorages/io.github.pauloborini.hexa",
        "Library/HTTPStorages/io.github.pauloborini.hexa.dev",
        "Library/Preferences/io.github.pauloborini.hexa.plist",
        "Library/Preferences/io.github.pauloborini.hexa.dev.plist",
        ".hexa",
    ]

    private static let localModelRelativeRoots: [String] = [
        ".lmstudio",
        ".ollama",
        ".cache/huggingface",
    ]

    private static var cleanerRelativeRoots: [String] {
        [
            "Library/Caches",
            "Library/Logs",
            "Library/Application Support/MobileSync/Backup",
            ".claude/projects",
            ".Trash",
        ]
        + CleanerPolicy.developerJunkPaths.map { String($0.drop(while: { $0 == "/" })) }
        + CleanerPolicy.packageCacheSubpaths
    }

    private static func isReadOnlyExcluded(relative: String) -> Bool {
        readOnlyRelativeRoots.contains { isInside(relative, $0) }
    }

    private static func isLocalModelLocation(relative: String) -> Bool {
        localModelRelativeRoots.contains { isInside(relative, $0) }
    }

    private static func isCleanerLocation(relative: String) -> Bool {
        cleanerRelativeRoots.contains { isInside(relative, $0) }
    }

    private static func isInside(_ path: String, _ root: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }

    /// Normalizes root aliases (`/var`, `/tmp`, `/etc`) so paths yielded by
    /// `FileManager` match unexpanded callers without resolving leaf symlinks.
    private static func canonicalPath(_ path: String) -> String {
        var value = URL(fileURLWithPath: path).standardizedFileURL.path
        for alias in ["/var", "/tmp", "/etc"] {
            if value == alias || value.hasPrefix(alias + "/") {
                value = "/private" + value
                break
            }
        }
        while value.count > 1, value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }
}

/// One direct child (folder or regular file) measured during a directory
/// drilldown. Strictly read-only: no selection flag and no removal path.
struct SpaceDirectoryEntry: Identifiable, Equatable {
    let url: URL
    let size: Int64
    /// True when a descendant refusal cut the child folder walk short.
    let partial: Bool
    let isDirectory: Bool
    let actionHint: SpaceMapActionHint?

    var id: String { url.path }
}

/// Snapshot of one on-demand directory drilldown: direct children sorted largest
/// first, listing or descendant refusals, and cooperative cancellation state.
struct SpaceDirectorySnapshot: Equatable {
    let directory: URL
    let entries: [SpaceDirectoryEntry]
    let denials: [SpaceMapDenial]
    let cancelled: Bool

    var measuredTotal: Int64 { entries.reduce(0) { $0 + $1.size } }
    var isEmpty: Bool { entries.isEmpty && denials.isEmpty }

    /// The same directory snapshot marked as the result of a cancelled walk.
    func markedCancelled() -> SpaceDirectorySnapshot {
        SpaceDirectorySnapshot(directory: directory, entries: entries, denials: denials, cancelled: true)
    }
}

/// The fixed locations the attended scan measures. Read-only: only metadata is
/// read (allocated sizes and existence). Nothing inside a folder is opened, and
/// no process runs to compute a row.
enum SpaceInventory {
    enum Group: CaseIterable {
        case models, tools, vms, simulators
    }

    /// Declaration order is display order.
    enum Location: CaseIterable {
        case lmStudio, ollama, huggingFace
        case cursor, codex, zcode, gemini
        case claudeVMs
        case simulators

        var group: Group {
            switch self {
            case .lmStudio, .ollama, .huggingFace: return .models
            case .cursor, .codex, .zcode, .gemini: return .tools
            case .claudeVMs: return .vms
            case .simulators: return .simulators
            }
        }

        /// Relative to the home folder.
        var relativePath: String {
            switch self {
            case .lmStudio: return ".lmstudio/models"
            case .ollama: return ".ollama/models"
            case .huggingFace: return ".cache/huggingface/hub"
            case .cursor: return "Library/Application Support/Cursor/User/globalStorage"
            case .codex: return ".codex"
            case .zcode: return ".zcode/cli"
            case .gemini: return ".gemini"
            case .claudeVMs: return "Library/Application Support/Claude/vm_bundles"
            case .simulators: return "Library/Developer/CoreSimulator/Devices"
            }
        }
    }

    /// The standardized path of a location under `home`. It reads nothing from
    /// the disk, so the section can name every location before any measurement.
    static func url(for location: Location, home: String) -> URL {
        URL(fileURLWithPath: home + "/" + location.relativePath, isDirectory: true).standardizedFileURL
    }

    /// The inventory rows for `home`, measured on demand by `JunkCleaner`. A
    /// location is skipped when it is absent, is a symbolic link, or overlaps a
    /// cleanable item of the same scan (the same path, or one inside the
    /// other). When the map is available its walk already measured these roots.
    static func rows(home: String, excluding items: [JunkCleaner.Item],
                     cancellation: CleanerSupport.ScanCancellation? = nil,
                     measured: [String: SpaceMapEntry]? = nil) -> [SpaceInventoryRow] {
        let claimed = items.map { $0.url.standardizedFileURL.path }
        return Location.allCases.compactMap { location -> SpaceInventoryRow? in
            guard cancellation?.isCancelled != true else { return nil }
            let folder = url(for: location, home: home)
            guard let physical = UninstallerSupport.physicalRemovalURL(folder),
                  UninstallerSupport.resolvedExistingPath(physical.path) == physical.path else {
                return nil
            }
            guard !claimed.contains(where: { overlaps($0, folder.path) }) else { return nil }
            if let measured {
                guard let entry = measured[physical.path] else { return nil }
                return SpaceInventoryRow(location: location, url: folder, size: entry.size, partial: entry.partial)
            }
            let result = measuredSize(of: folder, cancellation: cancellation)
            // A size cut short by a cancel is not a measurement, so the row is dropped.
            guard cancellation?.isCancelled != true else { return nil }
            return SpaceInventoryRow(location: location, url: folder, size: result.size, partial: !result.denials.isEmpty)
        }
    }

    /// Whether two standardized paths are the same, or one is inside the other.
    static func overlaps(_ a: String, _ b: String) -> Bool {
        a == b || a.hasPrefix(b + "/") || b.hasPrefix(a + "/")
    }

    // MARK: - Space map

    /// Measures the space map of `home` and `applications`: the first-level
    /// children of the home folder, of `~/Library` and of the applications
    /// folder, largest first, the refusals met, the volume figures and the
    /// estimated system data. `~/Library` itself is never summed together with
    /// its children: the children replace it, so no byte is counted twice.
    /// Only an explicit request calls this: one run, no timer, no polling.
    /// Every finished folder goes to `onProgress`, so the map fills in while it
    /// measures; a cancellation stops the walk and keeps what was measured.
    static func map(home: String = NSHomeDirectory(),
                    applications: String = "/Applications",
                    cancellation: CleanerSupport.ScanCancellation? = nil,
                    onLocations: (([String: SpaceMapEntry]) -> Void)? = nil,
                    onProgress: ((SpaceMap) -> Void)? = nil) -> SpaceMap {
        let fm = FileManager.default
        let homeURL = URL(fileURLWithPath: home, isDirectory: true)
        let libraryURL = homeURL.appendingPathComponent("Library", isDirectory: true)
        let applicationsURL = URL(fileURLWithPath: applications, isDirectory: true)
        let homeDevice = device(of: homeURL)
        let libraryDevice = device(of: libraryURL)
        let applicationsDevice = device(of: applicationsURL)
        let volume = SpaceVolume.read(for: homeURL)
        let walk = Walk()
        walk.locations = Set(Location.allCases.compactMap {
            UninstallerSupport.physicalRemovalURL(url(for: $0, home: home))?.path
        })

        var entries: [SpaceMapEntry] = []
        var denials: [SpaceMapDenial] = []
        var systemDataSize: Int64 = 0
        var systemDataMeasured = false

        func isCancelled() -> Bool { cancellation?.isCancelled == true }

        func snapshot() -> SpaceMap {
            SpaceMap(entries: entries.sorted { $0.size > $1.size },
                     denials: denials,
                     volume: volume,
                     systemData: systemDataMeasured
                        ? SpaceSystemData(size: systemDataSize, partial: true)
                        : nil,
                     cancelled: isCancelled())
        }

        func measure(_ folder: URL, on containerDevice: dev_t?, isSystemData: Bool) {
            guard !isCancelled() else { return }
            // A symbolic link is never followed: it can leave the root or point
            // back inside it, and either way it is not this folder's own bytes.
            guard !UninstallerSupport.isSymbolicLink(folder) else { return }
            // A folder whose device cannot be read is a refusal, as in the walk: it is not measured.
            guard let folderDevice = device(of: folder) else {
                denials.append(SpaceMapDenial(url: folder, reason: .unavailable))
                return
            }
            // A mount point is another volume, never part of this root's bytes.
            guard let containerDevice, folderDevice == containerDevice else { return }
            let measured = measuredSize(of: folder, fm: fm, cancellation: cancellation, walk: walk)
            // A size cut by a cancel is not a measurement, so nothing is published.
            guard !isCancelled() else { return }
            let entry = SpaceMapEntry(url: folder, size: measured.size, partial: !measured.denials.isEmpty)
            entries.append(entry)
            if walk.locations.contains(folder.path) { walk.results[folder.path] = entry }
            denials.append(contentsOf: measured.denials)
            if isSystemData {
                systemDataMeasured = true
                systemDataSize += measured.size
            }
            onProgress?(snapshot())
        }

        // `~/Library` is left out of the home children on purpose: its children
        // are measured right below, so the folder and its contents never add up
        // twice.
        let homeChildren = folders(in: homeURL, cancellation: cancellation, denials: &denials)
        for folder in homeChildren where folder.lastPathComponent != "Library" {
            measure(folder, on: homeDevice, isSystemData: false)
        }
        for folder in folders(in: libraryURL, cancellation: cancellation, denials: &denials) {
            measure(folder, on: libraryDevice, isSystemData: true)
        }
        for folder in folders(in: applicationsURL, cancellation: cancellation, denials: &denials) {
            measure(folder, on: applicationsDevice, isSystemData: false)
        }
        if !isCancelled() { onLocations?(walk.results) }
        return snapshot()
    }

    /// The first-level folders of `container`, without following a link and
    /// without reading anything inside them. A container that is absent has no
    /// children and is not a refusal; a container that refuses to be listed
    /// leaves a denial with its reason.
    private static func folders(in container: URL, fm: FileManager = .default,
                                cancellation: CleanerSupport.ScanCancellation? = nil,
                                denials: inout [SpaceMapDenial]) -> [URL] {
        guard cancellation?.isCancelled != true,
              let physical = UninstallerSupport.physicalRemovalURL(container),
              UninstallerSupport.resolvedExistingPath(physical.path) == physical.path,
              fm.fileExists(atPath: container.path) else { return [] }
        var failures: [SpaceMapDenial] = []
        guard let enumerator = fm.enumerator(
            at: physical,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsSubdirectoryDescendants],
            errorHandler: { failed, error in
                failures.append(SpaceMapDenial(url: failed, reason: reason(for: error)))
                return true
            }) else {
            denials.append(SpaceMapDenial(url: container, reason: .unavailable))
            return []
        }
        var found: [URL] = []
        for case let child as URL in enumerator {
            if cancellation?.isCancelled == true { break }
            if UninstallerSupport.isSymbolicLink(child) { continue }
            let isDirectory = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard isDirectory else { continue }
            found.append(child)
        }
        denials.append(contentsOf: failures)
        return found
    }

    /// The allocated bytes of `url` and the paths inside it the walk could not
    /// read. Same rule as the cleanable scans: no symbolic link is followed and
    /// a link is not counted. A cancellation stops the walk and returns what it
    /// measured so far.
    static func measuredSize(of url: URL, fm: FileManager = .default,
                             cancellation: CleanerSupport.ScanCancellation? = nil)
        -> (size: Int64, denials: [SpaceMapDenial]) {
        measuredSize(of: url, fm: fm, cancellation: cancellation, walk: Walk())
    }

    private final class Walk {
        var locations: Set<String> = []
        var results: [String: SpaceMapEntry] = [:]
        var links: Set<UninstallerSupport.FileIdentity> = []

        func bytes(_ url: URL, info: stat) -> Int64 {
            if info.st_nlink > 1, (info.st_mode & S_IFMT) == S_IFREG {
                let id = UninstallerSupport.FileIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino))
                guard links.insert(id).inserted else { return 0 }
            }
            return SpaceInventory.allocatedSize(url)
        }
    }

    private static func measuredSize(of url: URL, fm: FileManager,
                                     cancellation: CleanerSupport.ScanCancellation?, walk: Walk)
        -> (size: Int64, denials: [SpaceMapDenial]) {
        if UninstallerSupport.isSymbolicLink(url) { return (0, []) }
        guard cancellation?.isCancelled != true else { return (0, []) }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return (0, [SpaceMapDenial(url: url, reason: .unavailable)])
        }
        if !isDir.boolValue { return (allocatedSize(url), []) }
        var denials: [SpaceMapDenial] = []
        // The root's own device. A directory on another device is a mount point:
        // it is another volume, so it is neither walked nor counted.
        guard let rootDevice = device(of: url) else {
            return (0, [SpaceMapDenial(url: url, reason: .unavailable)])
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey],
            options: [],
            errorHandler: { failed, error in
                denials.append(SpaceMapDenial(url: failed, reason: reason(for: error)))
                return true
            }) else {
            return (0, [SpaceMapDenial(url: url, reason: .unavailable)])
        }
        var total: Int64 = 0
        while cancellation?.isCancelled != true, let item = enumerator.nextObject() as? URL {
            var info = stat()
            guard lstat(item.path, &info) == 0 else {
                denials.append(SpaceMapDenial(url: item, reason: .unavailable))
                continue
            }
            if (info.st_mode & S_IFMT) == S_IFLNK { continue }
            let isDirectory = (info.st_mode & S_IFMT) == S_IFDIR
            if isDirectory {
                // A directory whose device cannot be read is a refusal: its contents are not measured.
                guard let itemDevice = device(of: item) else {
                    denials.append(SpaceMapDenial(url: item, reason: .unavailable))
                    enumerator.skipDescendants()
                    continue
                }
                // Not a refusal: a mount point is skipped silently, with its contents.
                if itemDevice != rootDevice {
                    enumerator.skipDescendants()
                    continue
                }
                if walk.locations.contains(item.path) {
                    enumerator.skipDescendants()
                    let nested = measuredSize(of: item, fm: fm, cancellation: cancellation, walk: walk)
                    walk.results[item.path] = SpaceMapEntry(url: item, size: nested.size,
                                                            partial: !nested.denials.isEmpty)
                    denials += nested.denials
                    total += nested.size
                }
            }
            total += autoreleasepool {
                isDirectory ? allocatedSize(item) : walk.bytes(item, info: info)
            }
        }
        return (total, denials)
    }

    /// Why a read failed, in the app's own terms. macOS delivers the message
    /// already localized in its own language, so it is never shown.
    static func reason(for error: Error) -> SpaceMapDenial.Reason {
        let failure = error as NSError
        if failure.domain == NSCocoaErrorDomain, failure.code == NSFileReadNoPermissionError {
            return .accessDenied
        }
        if failure.domain == NSPOSIXErrorDomain,
           failure.code == Int(EACCES) || failure.code == Int(EPERM) {
            return .accessDenied
        }
        return .unavailable
    }

    /// The device a path lives on. A measured root keeps its own: a mount point
    /// inside it is another volume and is never walked as part of the root.
    static func device(of url: URL) -> dev_t? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return info.st_dev
    }

    private static func allocatedSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
        return Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
    }

    // MARK: - Directory drilldown

    private static let directoryEntryResourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
    ]

    /// Measures only the direct children (folders and regular files) of
    /// `directory` on demand, sorted descending by allocated size. Symbolic
    /// links and mount points on other devices are skipped, listing or
    /// descendant refusals become `SpaceMapDenial`, and cooperative
    /// cancellation stops the walk without publishing a truncated entry.
    static func measureDirectory(_ directory: URL,
                                 home: String = NSHomeDirectory(),
                                 cancellation: CleanerSupport.ScanCancellation? = nil,
                                 onProgress: ((SpaceDirectorySnapshot) -> Void)? = nil) -> SpaceDirectorySnapshot {
        func isCancelled() -> Bool { cancellation?.isCancelled == true }

        var entries: [SpaceDirectoryEntry] = []
        var denials: [SpaceMapDenial] = []
        var listingFailures: [SpaceMapDenial] = []
        let walk = Walk()
        var lastPublication: UInt64?

        func snapshot() -> SpaceDirectorySnapshot {
            SpaceDirectorySnapshot(
                directory: directory,
                entries: entries.sorted { $0.size > $1.size },
                denials: denials + listingFailures,
                cancelled: isCancelled()
            )
        }

        guard !isCancelled() else { return snapshot() }
        guard let physical = UninstallerSupport.physicalRemovalURL(directory),
              UninstallerSupport.resolvedExistingPath(physical.path) == physical.path,
              !UninstallerSupport.isSymbolicLink(directory) else {
            denials.append(SpaceMapDenial(url: directory, reason: .unavailable))
            return snapshot()
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDir),
              isDir.boolValue,
              let rootDevice = device(of: directory) else {
            denials.append(SpaceMapDenial(url: directory, reason: directoryAccessDenialReason(at: directory)))
            return snapshot()
        }

        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: Array(directoryEntryResourceKeys),
            options: [.skipsSubdirectoryDescendants],
            errorHandler: { failed, error in
                if cancellation?.isCancelled == true { return false }
                listingFailures.append(SpaceMapDenial(url: failed, reason: reason(for: error)))
                return true
            }) else {
            denials.append(SpaceMapDenial(url: directory, reason: .unavailable))
            return snapshot()
        }

        for case let child as URL in enumerator {
            autoreleasepool { }
            if isCancelled() { break }
            if UninstallerSupport.isSymbolicLink(child) { continue }

            let values = try? child.resourceValues(forKeys: directoryEntryResourceKeys)
            let childIsDirectory: Bool
            if let flag = values?.isDirectory {
                childIsDirectory = flag
            } else {
                var childIsDirObjC: ObjCBool = false
                guard fm.fileExists(atPath: child.path, isDirectory: &childIsDirObjC) else {
                    denials.append(SpaceMapDenial(url: child, reason: .unavailable))
                    continue
                }
                childIsDirectory = childIsDirObjC.boolValue
            }

            if childIsDirectory {
                guard let childDevice = device(of: child) else {
                    denials.append(SpaceMapDenial(url: child, reason: .unavailable))
                    continue
                }
                guard childDevice == rootDevice else { continue }
                let measured = measuredSize(of: child, fm: fm, cancellation: cancellation, walk: walk)
                // A size cut short by cancellation must never publish a partial entry.
                guard !isCancelled() else { break }
                entries.append(SpaceDirectoryEntry(
                    url: child,
                    size: measured.size,
                    partial: !measured.denials.isEmpty,
                    isDirectory: true,
                    actionHint: SpaceMapActionHint.classify(child, home: home, isDirectory: childIsDirectory)
                ))
                denials.append(contentsOf: measured.denials)
            } else {
                let isRegular: Bool
                if let flag = values?.isRegularFile {
                    isRegular = flag
                } else {
                    var info = stat()
                    isRegular = lstat(child.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
                }
                guard isRegular else { continue }
                var info = stat()
                guard lstat(child.path, &info) == 0 else {
                    denials.append(SpaceMapDenial(url: child, reason: .unavailable))
                    continue
                }
                let size = walk.bytes(child, info: info)
                guard !isCancelled() else { break }
                entries.append(SpaceDirectoryEntry(
                    url: child,
                    size: size,
                    partial: false,
                    isDirectory: false,
                    actionHint: SpaceMapActionHint.classify(child, home: home, isDirectory: childIsDirectory)
                ))
            }
            // Large directories can have thousands of direct children.
            // Keep the first update immediate and bound intermediate sorts and UI work.
            let now = DispatchTime.now().uptimeNanoseconds
            if let onProgress, lastPublication.map({ now - $0 >= 100_000_000 }) != false {
                onProgress(snapshot())
                lastPublication = now
            }
        }

        return snapshot()
    }

    private static func directoryAccessDenialReason(at url: URL) -> SpaceMapDenial.Reason {
        var info = stat()
        if stat(url.path, &info) != 0, errno == EACCES || errno == EPERM {
            return .accessDenied
        }
        return .unavailable
    }
}
