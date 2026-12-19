// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import AppKit
import Darwin

/// Small lookups for resolving a bundle identifier to a human name and icon,
/// and for listing apps the user might pick. Shared by the auto-quit exception
/// list and the uninstaller.
enum InstalledApps {
    struct InstalledApp: Identifiable, Equatable {
        let id: String
        let name: String
        let bundleID: String?
        let url: URL
        let isSystem: Bool
        /// The other names macOS knows this app by. Filled in only where a
        /// search wants them; every other picker leaves them empty rather than
        /// paying Spotlight for a list nobody is going to type into.
        var alternateNames: [String] = []
        /// What the running process answers to when the row was built from a
        /// process rather than a bundle on disk, so the picker stores exactly
        /// what the taps will compare against.
        var explicitIdentity: String? = nil

        var identity: String? {
            explicitIdentity ?? bundleID
        }

        var icon: NSImage {
            NSWorkspace.shared.icon(forFile: url.path)
        }
    }

    static func url(for bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    private static func fileURL(forIdentity identity: String) -> URL? {
        url(for: identity)
    }

    static func name(for bundleID: String) -> String {
        guard let url = fileURL(forIdentity: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path)
    }

    static func icon(for bundleID: String) -> NSImage {
        if let url = fileURL(forIdentity: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }

    /// Apps that belong to the system wherever their bundle really sits. An
    /// app inside these is never offered for uninstalling, and only shows up
    /// in the pickers that ask for system apps too.
    private static let systemPathPrefixes = ["/System/", "/Library/Apple/"]

    /// Apps the user knows well but that no application folder holds. The file
    /// manager cannot reach them by walking, so they are resolved by identity
    /// instead of by a hardcoded path.
    private static let systemBundleIDsOutsideFolders = ["com.apple.finder"]

    static func isSystemApplication(at url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return systemPathPrefixes.contains { path.hasPrefix($0) }
    }

    /// Whether `url` sits somewhere under one of the folders installed apps
    /// live in - /Applications or ~/Applications - at any depth, not just
    /// directly inside them. Matches `installedApplications`'s own walk of
    /// these same two roots, which recurses into subfolders (an installer
    /// that drops its app inside a vendor subfolder, such as
    /// /Applications/Vendor/App.app, is exactly what that walk already
    /// treats as installed) - this used to require the app sit directly in
    /// one of the roots, which meant a bundle `installedApplications` would
    /// list could still be refused here.
    static func isInApplicationsFolder(_ url: URL) -> Bool {
        let containingDirectory = url.deletingLastPathComponent()
            .resolvingSymlinksInPath().standardizedFileURL.path
        let roots = [
            URL(fileURLWithPath: "/Applications").standardizedFileURL.path,
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications")
                .standardizedFileURL.path,
        ]
        return roots.contains { containingDirectory == $0 || containingDirectory.hasPrefix($0 + "/") }
    }

    static func installedApplications(includeSystemApplications: Bool = false,
                                      spotlightPaths: [String] = [],
                                      onEnumerationError: (() -> Void)? = nil) -> [InstalledApp] {
        let fm = FileManager.default
        let userApplications = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Applications", isDirectory: true)
        var roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            userApplications,
        ]
        if includeSystemApplications {
            roots.append(URL(fileURLWithPath: "/System/Applications", isDirectory: true))
        }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        let errorHandler: ((URL, Error) -> Bool)? = onEnumerationError.map { report in
            { _, _ in
                report()
                return true
            }
        }
        var seen = Set<String>()
        var apps: [InstalledApp] = []

        for root in roots {
            guard fm.fileExists(atPath: root.path) else {
                if let onEnumerationError {
                    // The home folder is optional, but a dangling link or an access failure is not an empty folder.
                    var info = stat()
                    if root != userApplications || lstat(root.path, &info) == 0 || errno != ENOENT {
                        onEnumerationError()
                    }
                }
                continue
            }
            // Hidden entries are deliberately NOT skipped: the browser that
            // ships with macOS lives on the system volume and is exposed in
            // /Applications as a hidden symlink, so skipping them left it out
            // of every picker. Only bundles ending in .app are taken anyway.
            guard let enumerator = fm.enumerator(at: root,
                                                includingPropertiesForKeys: keys,
                                                options: [.skipsPackageDescendants],
                                                errorHandler: errorHandler) else {
                onEnumerationError?()
                continue
            }
            for case let url as URL in enumerator {
                guard url.pathExtension == "app" else { continue }
                // A link's target decides whether the app is the system's:
                // the path inside the application folder says nothing.
                let resolved = url.resolvingSymlinksInPath()
                let isSystemApp = isSystemApplication(at: url)
                guard includeSystemApplications || !isSystemApp else { continue }
                guard seen.insert(resolved.standardizedFileURL.path).inserted else { continue }
                let application = app(at: url, fileManager: fm)
                if let onEnumerationError, application.bundleID == nil,
                   access(url.appendingPathComponent("Contents/Info.plist").path, R_OK) != 0,
                   errno != ENOENT {
                    onEnumerationError()
                }
                apps.append(application)
            }
        }

        if includeSystemApplications {
            for bundleID in systemBundleIDsOutsideFolders {
                guard let url = url(for: bundleID),
                      seen.insert(url.resolvingSymlinksInPath().standardizedFileURL.path).inserted else {
                    continue
                }
                apps.append(app(at: url, fileManager: fm))
            }
        }

        for path in applicationScanPaths(folderPaths: [],
                                         spotlightPaths: spotlightPaths,
                                         homeDirectory: NSHomeDirectory()) {
            let url = URL(fileURLWithPath: path)
            guard fm.fileExists(atPath: path),
                  seen.insert(url.standardizedFileURL.path).inserted else { continue }
            apps.append(app(at: url, fileManager: fm))
        }

        return apps.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// Merges the normal Applications folders with shallow Spotlight results
    /// from the user's home. Deep build products, hidden folders, nested apps
    /// and system-owned bundles are not installed apps a person should see.
    static func applicationScanPaths(folderPaths: [String],
                                     spotlightPaths: [String],
                                     homeDirectory: String) -> [String] {
        let home = URL(fileURLWithPath: homeDirectory)
            .resolvingSymlinksInPath()
            .standardizedFileURL.path
        let homePrefix = home.hasSuffix("/") ? home : home + "/"
        var seen = Set<String>()
        var result: [String] = []

        func append(_ path: String, fromSpotlight: Bool) {
            let url = URL(fileURLWithPath: path)
                .resolvingSymlinksInPath()
                .standardizedFileURL
            let normalized = url.path
            guard url.pathExtension.lowercased() == "app",
                  !isSystemApplication(at: url),
                  !normalized.split(separator: "/").dropLast().contains(where: {
                      $0.lowercased().hasSuffix(".app")
                  }) else { return }

            if fromSpotlight {
                guard normalized.hasPrefix(homePrefix) else { return }
                let components = normalized.dropFirst(homePrefix.count).split(separator: "/")
                let folders = components.dropLast()
                guard (1...3).contains(components.count),
                      components.first?.lowercased() != "library",
                      !folders.contains(where: { $0.hasPrefix(".") }) else { return }
            }

            guard seen.insert(normalized).inserted else { return }
            result.append(normalized)
        }

        folderPaths.forEach { append($0, fromSpotlight: false) }
        spotlightPaths.forEach { append($0, fromSpotlight: true) }
        return result
    }

    private static func app(at url: URL, fileManager fm: FileManager) -> InstalledApp {
        var name = fm.displayName(atPath: url.path)
        if name.hasSuffix(".app") { name.removeLast(4) }
        return InstalledApp(id: url.standardizedFileURL.path,
                            name: name,
                            bundleID: Bundle(url: url)?.bundleIdentifier,
                            url: url,
                            isSystem: isSystemApplication(at: url))
    }

    static func runningApplication(activationPolicy: NSApplication.ActivationPolicy,
                                   bundleID: String?,
                                   bundleURL: URL?,
                                   localizedName: String?) -> InstalledApp? {
        guard activationPolicy == .regular else { return nil }

        if let bundleID, bundleID.isEmpty { return nil }
        let isAppBundle = bundleURL?.pathExtension.caseInsensitiveCompare("app") == .orderedSame

        if let bundleID, let bundleURL, isAppBundle {
            let name = localizedName ?? FileManager.default.displayName(atPath: bundleURL.path)
            return InstalledApp(id: bundleURL.standardizedFileURL.path,
                                name: name,
                                bundleID: bundleID,
                                url: bundleURL,
                                isSystem: isSystemApplication(at: bundleURL),
                                explicitIdentity: nil)
        }

        return nil
    }

    static func runningApplication(_ app: NSRunningApplication) -> InstalledApp? {
        runningApplication(activationPolicy: app.activationPolicy,
                           bundleID: app.bundleIdentifier,
                           bundleURL: app.bundleURL,
                           localizedName: app.localizedName)
    }

    static func deduplicatedAndFiltered(_ apps: [InstalledApp],
                                        excluding excludedIdentities: Set<String>) -> [InstalledApp] {
        var seen = Set<String>()
        return apps.filter { app in
            guard let identity = app.identity,
                  !excludedIdentities.contains(identity),
                  seen.insert(identity).inserted else { return false }
            return true
        }.sorted {
            let byName = $0.name.localizedCaseInsensitiveCompare($1.name)
            // Equal display names — three runtimes all named "java" — fall
            // back to the identity so the rows hold one order between renders.
            return byName == .orderedSame
                ? ($0.identity ?? "") < ($1.identity ?? "")
                : byName == .orderedAscending
        }
    }

    static func installedBundleApplications(excluding excludedBundleIDs: Set<String>,
                                            includeRunningApplications: Bool = false) -> [InstalledApp] {
        var apps = installedApplications(includeSystemApplications: true)
        if includeRunningApplications {
            apps += NSWorkspace.shared.runningApplications.compactMap { runningApp in
                runningApplication(runningApp)
            }
        }

        return deduplicatedAndFiltered(apps, excluding: excludedBundleIDs)
    }
}
