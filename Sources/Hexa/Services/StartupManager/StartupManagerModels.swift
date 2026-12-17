// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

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

/// One launchd plist reduced to what the startup manager shows and
/// decides on: identity, triggers, flags and the executables it points
/// at. `parseFailed` marks a plist that could not be read at all.
struct StartupLaunchItem: Equatable {
    let plistURL: URL
    let domain: StartupItemDomain
    let label: String?
    let executables: [String]
    let runAtLoad: Bool
    let keepAliveSummary: String
    let startInterval: TimeInterval?
    let startCalendarSummary: String?
    let disabledInPlist: Bool
    let isSymlink: Bool
    let isDisabledByHexa: Bool
    let parseFailed: Bool
}

/// Pure inventory logic for launchd plists: dictionary-to-model parsing
/// and the orphan classification. Executable extraction and the
/// protected-label rule are reused from `CleanerSupport` by call, so
/// both features agree on what "gone" and "protected" mean.
enum StartupInventory {
    /// Builds an already-read plist dictionary into an inventory item.
    /// `parseFailed` is always false here: a dictionary exists, so the
    /// file parsed.
    static func model(from plist: [String: Any], plistURL: URL,
                      domain: StartupItemDomain, isSymlink: Bool,
                      isDisabledByHexa: Bool) -> StartupLaunchItem {
        StartupLaunchItem(
            plistURL: plistURL,
            domain: domain,
            label: plist["Label"] as? String,
            executables: CleanerSupport.executablePaths(inLaunchPlist: plist),
            runAtLoad: boolValue(plist["RunAtLoad"]) ?? false,
            keepAliveSummary: keepAliveSummary(plist["KeepAlive"]),
            startInterval: timeIntervalValue(plist["StartInterval"]),
            startCalendarSummary: startCalendarSummary(plist["StartCalendarInterval"]),
            disabledInPlist: boolValue(plist["Disabled"]) ?? false,
            isSymlink: isSymlink,
            isDisabledByHexa: isDisabledByHexa,
            parseFailed: false)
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
        guard let plist = NSDictionary(contentsOf: plistURL) as? [String: Any] else {
            return StartupLaunchItem(
                plistURL: plistURL,
                domain: domain,
                label: nil,
                executables: [],
                runAtLoad: false,
                keepAliveSummary: "never",
                startInterval: nil,
                startCalendarSummary: nil,
                disabledInPlist: false,
                isSymlink: symlink,
                isDisabledByHexa: disabledByHexa,
                parseFailed: true)
        }
        return model(from: plist, plistURL: plistURL, domain: domain,
                     isSymlink: symlink, isDisabledByHexa: disabledByHexa)
    }

    /// Classifies one item. Both closures are injected so the caller
    /// owns the policies: `executableExists` decides what counts as
    /// present (the caller treats a path under an unmounted volume as
    /// inconclusive, mirroring the cleaner), and `hasLivingOwner`
    /// answers whether anything installed still owns the label. The
    /// owner closure is only consulted when every executable is gone.
    static func classification(for item: StartupLaunchItem,
                               executableExists: (String) -> Bool,
                               hasLivingOwner: (String) -> Bool) -> StartupClassification {
        if item.parseFailed { return .undecidable }
        guard let label = item.label,
              !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .undecidable
        }
        if CleanerSupport.isProtectedBundleID(label) { return .protected }
        guard !item.executables.isEmpty else { return .undecidable }
        if item.executables.contains(where: executableExists) { return .normal }
        return hasLivingOwner(label) ? .normal : .orphan
    }

    // MARK: - Plist value summaries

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

    /// `KeepAlive` as launchd accepts it: a boolean, or a dictionary of
    /// conditions. Absent or false means the job does not stay alive.
    private static func keepAliveSummary(_ value: Any?) -> String {
        guard let value else { return "never" }
        if let dict = value as? [String: Any] {
            let keys = dict.keys.sorted()
            return keys.isEmpty ? "conditional" : keys.joined(separator: ",")
        }
        return boolValue(value) == true ? "always" : "never"
    }

    /// `StartCalendarInterval` as a short schedule summary: one
    /// dictionary joins its sorted keys, an array counts its schedules,
    /// and any other present value is simply scheduled.
    private static func startCalendarSummary(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let dict = value as? [String: Any] {
            let keys = dict.keys.sorted()
            return keys.isEmpty ? "scheduled" : keys.joined(separator: ",")
        }
        if let schedules = value as? [Any] {
            return "\(schedules.count) schedules"
        }
        return "scheduled"
    }

    /// Whether the entry itself is a symlink, per lstat: a dangling
    /// link still counts, and its target is never followed.
    private static func isSymbolicLink(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFLNK
    }
}
