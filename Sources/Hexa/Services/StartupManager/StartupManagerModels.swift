// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import CoreFoundation
import CryptoKit
import Darwin
import Foundation

/// Which launchd root an item was loaded from: the user's own agents, or
/// the system-wide agents and daemons.
enum StartupItemDomain: String, Equatable {
    case userAgents, systemAgents, systemDaemons
}

/// How sure the inventory is about one launch item. An orphan verdict
/// needs two signals (every referenced executable gone and no living
/// owner); anything the evidence cannot settle is undecidable and is
/// never silently dropped. A protected label is system state and is
/// never treated as junk.
enum StartupClassification: Equatable {
    case normal, orphan, undecidable, protected
}

enum StartupExecutablePresence {
    case present, missing, unknown
}

enum StartupKeepAlive: Equatable {
    case disabled, enabled, conditions([String])
}

enum StartupCalendar: Equatable {
    case fields([String]), scheduleCount(Int), scheduled
}

struct StartupPlistIdentity: Equatable {
    let device: dev_t
    let inode: ino_t
    let digest: SHA256.Digest
}

/// One launchd plist reduced to what the startup manager shows and
/// decides on: identity, triggers, flags and the executables it points
/// at. `parseFailed` marks a plist that could not be read at all.
struct StartupLaunchItem: Equatable {
    let plistURL: URL
    let domain: StartupItemDomain
    let label: String?
    let executables: [String]
    let runAtLoad: Bool
    let keepAlive: StartupKeepAlive
    let startInterval: TimeInterval?
    let calendar: StartupCalendar?
    let disabledInPlist: Bool
    let isSymlink: Bool
    let isDisabledByHexa: Bool
    let parseFailed: Bool
    var identity: StartupPlistIdentity?
    var hasAlternateRoot = false
}

/// Reads launchd plists and classifies the evidence gathered by the inventory.
enum StartupInventory {
    /// Builds an already-read plist dictionary into an inventory item.
    /// `parseFailed` is always false here: a dictionary exists, so the
    /// file parsed.
    static func model(from plist: [String: Any], plistURL: URL,
                      domain: StartupItemDomain, isSymlink: Bool,
                      isDisabledByHexa: Bool) -> StartupLaunchItem {
        let disabled = plist["Disabled"] as? NSNumber
        let alternateRoot = plist["RootDirectory"]
        return StartupLaunchItem(
            plistURL: plistURL,
            domain: domain,
            label: plist["Label"] as? String,
            executables: executablePaths(in: plist),
            runAtLoad: boolValue(plist["RunAtLoad"]) ?? false,
            keepAlive: keepAlive(plist["KeepAlive"]),
            startInterval: timeIntervalValue(plist["StartInterval"]),
            calendar: calendar(plist["StartCalendarInterval"]),
            disabledInPlist: disabled.map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false,
            isSymlink: isSymlink,
            isDisabledByHexa: isDisabledByHexa,
            parseFailed: false,
            hasAlternateRoot: alternateRoot != nil && (alternateRoot as? String) != "/")
    }

    /// Reads one plist file into an inventory item. A file that cannot
    /// be read as a dictionary still yields an item, flagged
    /// `parseFailed` with every other field at its default; symlink and
    /// hexa-disabled state are filesystem facts and survive the failure.
    /// The hexa suffix is `.plist.disabled`, the name the disable
    /// planner renames a user agent to.
    static func item(plistURL: URL, domain: StartupItemDomain) -> StartupLaunchItem {
        let symlink = isSymbolicLink(plistURL)
        let disabledByHexa = plistURL.lastPathComponent.hasSuffix(".plist.disabled")
        guard let read = readPlist(at: plistURL, followingLink: symlink),
              let plist = (try? PropertyListSerialization.propertyList(
                from: read.data, format: nil)) as? [String: Any] else {
            return StartupLaunchItem(
                plistURL: plistURL,
                domain: domain,
                label: nil,
                executables: [],
                runAtLoad: false,
                keepAlive: .disabled,
                startInterval: nil,
                calendar: nil,
                disabledInPlist: false,
                isSymlink: symlink,
                isDisabledByHexa: disabledByHexa,
                parseFailed: true)
        }
        var item = model(from: plist, plistURL: plistURL, domain: domain,
                         isSymlink: symlink, isDisabledByHexa: disabledByHexa)
        if domain == .userAgents && !symlink {
            item.identity = identity(of: read.data, info: read.info)
        }
        return item
    }

    static func identity(at url: URL) -> StartupPlistIdentity? {
        guard let read = readPlist(at: url, followingLink: false) else { return nil }
        var current = stat()
        guard lstat(url.path, &current) == 0, current.st_mode & S_IFMT == S_IFREG,
              current.st_dev == read.info.st_dev, current.st_ino == read.info.st_ino else { return nil }
        return identity(of: read.data, info: read.info)
    }

    private static func identity(of data: Data, info: stat) -> StartupPlistIdentity {
        StartupPlistIdentity(device: info.st_dev, inode: info.st_ino, digest: SHA256.hash(data: data))
    }

    private static func readPlist(at url: URL, followingLink: Bool) -> (data: Data, info: stat)? {
        let maxBytes = 4 * 1024 * 1024
        let flags = O_RDONLY | O_NONBLOCK | O_CLOEXEC
        let descriptor = open(url.path, followingLink ? flags : flags | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var before = stat()
        var after = stat()
        guard fstat(descriptor, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
              before.st_size <= maxBytes,
              let data = try? file.read(upToCount: maxBytes + 1),
              data.count <= maxBytes,
              fstat(descriptor, &after) == 0,
              before.st_size == data.count, before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { return nil }
        return (data, after)
    }

    /// The owner is consulted only once every executable is confirmed missing.
    static func classification(for item: StartupLaunchItem,
                               executablePresence: (String) -> StartupExecutablePresence,
                               hasLivingOwner: (String) -> Bool?) -> StartupClassification {
        if item.parseFailed { return .undecidable }
        guard let label = item.label,
              !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .undecidable
        }
        if CleanerSupport.isProtectedBundleID(label) { return .protected }
        // Paths and symlinks inside a chroot resolve against that root, not the host.
        guard !item.hasAlternateRoot, !item.executables.isEmpty else { return .undecidable }
        let presence = item.executables.map(executablePresence)
        if presence.contains(.unknown) { return .undecidable }
        if presence.contains(.present) { return .normal }
        guard let hasOwner = hasLivingOwner(label) else { return .undecidable }
        return hasOwner ? .normal : .orphan
    }

    static func executablePresence(at path: String,
                                   isVolumeMounted: (String) -> Bool) -> StartupExecutablePresence {
        var info = stat()
        if stat(path, &info) == 0 { return .present }
        guard errno == ENOENT || errno == ENOTDIR else { return .unknown }

        // A failed stat does not say whether an ancestor or the executable itself
        // was a symlink crossing into an unmounted volume.
        var pending = Array(path.split(separator: "/").reversed())
        var resolved: [Substring] = []
        var followedLinks = 0
        while let component = pending.popLast() {
            if component == "." { continue }
            if component == ".." {
                _ = resolved.popLast()
                continue
            }
            let candidate = "/" + (resolved + [component]).joined(separator: "/")
            if resolved.last?.lowercased() == "volumes" {
                var volumes = stat()
                let parent = "/" + resolved.joined(separator: "/")
                guard stat("/Volumes", &volumes) == 0, stat(parent, &info) == 0 else { return .unknown }
                if volumes.st_dev == info.st_dev, volumes.st_ino == info.st_ino,
                   !isVolumeMounted("/Volumes/\(component)") { return .unknown }
            }
            guard lstat(candidate, &info) == 0 else {
                return errno == ENOENT || errno == ENOTDIR ? .missing : .unknown
            }
            if info.st_mode & S_IFMT == S_IFLNK {
                guard followedLinks < 32,
                      let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: candidate) else {
                    return .unknown
                }
                followedLinks += 1
                if destination.hasPrefix("/") { resolved.removeAll() }
                pending.append(contentsOf: destination.split(separator: "/").reversed())
            } else {
                guard pending.isEmpty || info.st_mode & S_IFMT == S_IFDIR else { return .missing }
                resolved.append(component)
            }
        }
        return .unknown
    }

    private static func executablePaths(in plist: [String: Any]) -> [String] {
        if let program = plist["Program"] {
            guard let path = program as? String, path.hasPrefix("/") else { return [] }
            return [path]
        }
        var seen: Set<String> = []
        return CleanerSupport.executablePaths(inLaunchPlist: plist)
            .filter { seen.insert($0).inserted }
    }

    // MARK: - Plist values

    /// launchd booleans reach Swift as `Bool` in literal dictionaries
    /// and as bool NSNumbers in real plists; both spellings count.
    private static func boolValue(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    private static func timeIntervalValue(_ value: Any?) -> TimeInterval? {
        guard let value, let number = value as? NSNumber else { return nil }
        return number.doubleValue
    }

    private static func keepAlive(_ value: Any?) -> StartupKeepAlive {
        if let dict = value as? [String: Any] {
            return .conditions(dict.keys.sorted())
        }
        return boolValue(value) == true ? .enabled : .disabled
    }

    private static func calendar(_ value: Any?) -> StartupCalendar? {
        guard let value else { return nil }
        if let dict = value as? [String: Any] {
            return dict.isEmpty ? .scheduled : .fields(dict.keys.sorted())
        }
        if let schedules = value as? [[String: Any]] {
            return .scheduleCount(schedules.count)
        }
        return .scheduled
    }

    /// Whether the entry itself is a symlink, per lstat: a dangling
    /// link still counts, and its target is never followed.
    private static func isSymbolicLink(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFLNK
    }
}
