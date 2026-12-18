// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Darwin
import Foundation

/// Reversible disable plan for one user launch agent: boot the job out of
/// the user domain, then rename the plist to `<name>.plist.disabled` in the
/// same folder. The service executes both steps; this value only decides.
struct StartupDisablePlan {
    let bootoutArguments: [String]
    let sourceURL: URL
    let disabledURL: URL
}

/// Reversible restore plan for one item disabled by the hexa: rename
/// `<name>.plist.disabled` back to `<name>.plist`. The service mounts the
/// `bootstrap` of the restored path (SM-02) after the rename.
struct StartupRestorePlan {
    let sourceURL: URL
    let restoredURL: URL
}

/// Pure disable/restore planner for user launch agents. It never touches
/// the filesystem and never runs a process: it only decides and mounts
/// values. System items, symlinks, parse failures and items already
/// disabled by the hexa never produce a disable plan, and only an exact
/// `<name>.plist.disabled` direct child of the user agents root produces
/// a restore plan. Existence on disk is the service's concern.
enum StartupPlanner {

    /// Plan to disable `item`, or nil when any guard refuses. Eligible
    /// only for a direct `.plist` child of the user agents root that is
    /// not a symlink, parsed cleanly, is not already disabled by the
    /// hexa and is not classified as protected.
    static func disablePlan(
        for item: StartupLaunchItem,
        classification: StartupClassification,
        uid: uid_t,
        userAgentsRoot: String = NSHomeDirectory() + "/Library/LaunchAgents"
    ) -> StartupDisablePlan? {
        guard item.domain == .userAgents,
              !item.isSymlink,
              !item.parseFailed,
              !item.isDisabledByHexa,
              classification != .protected,
              let name = directChildName(
                path: item.plistURL.path, userAgentsRoot: userAgentsRoot),
              name.hasSuffix(".plist"),
              name.count > ".plist".count,
              let label = item.label,
              let bootoutArguments = StartupLaunchctl.bootoutArguments(
                label: label, uid: uid)
        else { return nil }
        let sourceURL = item.plistURL
        let disabledURL = URL(fileURLWithPath: sourceURL.path + ".disabled")
        return StartupDisablePlan(
            bootoutArguments: bootoutArguments,
            sourceURL: sourceURL,
            disabledURL: disabledURL)
    }

    /// Plan to restore `item`, or nil when any guard refuses. Eligible
    /// only for a direct `<name>.plist.disabled` child of the user agents
    /// root that is not a symlink, parsed cleanly, is not protected and
    /// was disabled by the hexa.
    static func restorePlan(
        for item: StartupLaunchItem,
        userAgentsRoot: String = NSHomeDirectory() + "/Library/LaunchAgents"
    ) -> StartupRestorePlan? {
        guard item.domain == .userAgents,
              !item.isSymlink,
              !item.parseFailed,
              item.isDisabledByHexa,
              let label = item.label,
              UninstallerSupport.isSafeLaunchLabel(label),
              !CleanerSupport.isProtectedBundleID(label),
              let name = directChildName(
                path: item.plistURL.path, userAgentsRoot: userAgentsRoot),
              name.hasSuffix(".plist.disabled"),
              name.count > ".plist.disabled".count
        else { return nil }
        let restoredURL = URL(
            fileURLWithPath: String(
                item.plistURL.path.dropLast(".disabled".count)))
        return StartupRestorePlan(
            sourceURL: item.plistURL,
            restoredURL: restoredURL)
    }

    /// The file name when `path` is a direct child of `userAgentsRoot`,
    /// or nil. The root is normalized to a single trailing slash, so a
    /// sibling such as `LaunchAgents2` never matches and a nested path
    /// (a remainder containing `/`) is never a direct child.
    private static func directChildName(
        path: String,
        userAgentsRoot: String
    ) -> String? {
        guard !userAgentsRoot.isEmpty else { return nil }
        var root = userAgentsRoot
        while root.count > 1 && root.hasSuffix("/") {
            root.removeLast()
        }
        if !root.hasSuffix("/") {
            root += "/"
        }
        guard path.hasPrefix(root) else { return nil }
        let name = path.dropFirst(root.count)
        guard !name.isEmpty, !name.contains("/") else { return nil }
        return String(name)
    }
}
