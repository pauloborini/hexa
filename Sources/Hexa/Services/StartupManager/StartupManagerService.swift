// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import AppKit
import Darwin
import Foundation

enum StartupScopeFilter: String, CaseIterable {
    case all, user, system, orphans, disabled
}

enum StartupManagerPhase: Equatable {
    case idle, scanning, loaded, failed
}

enum StartupActionError: Equatable, Error {
    case notPlanned, destinationExists, identityChanged,
         printVerificationFailed, renameFailed, bootstrapFailed, incompleteTransition
}

enum StartupAction {
    case disable, restore
}

struct StartupEntry: Identifiable {
    let item: StartupLaunchItem
    let classification: StartupClassification
    var jobStatus: StartupJobStatus?

    var id: String { item.plistURL.path }
}

/// On-demand startup inventory and reversible disable/restore for the
/// user domain only. Nothing runs at rest: no timer, no polling and no
/// background cache, so `refresh()` and the actions below run strictly
/// when the UI or the operator asks. System items are listed read-only;
/// every write goes through `StartupPlanner` and lands only under
/// `~/Library/LaunchAgents`.
final class StartupManagerService: ObservableObject {
    static let shared = StartupManagerService()

    @Published private(set) var phase: StartupManagerPhase = .idle
    @Published private(set) var entries: [StartupEntry] = []
    @Published private(set) var unavailableRoots: [String] = []
    @Published private(set) var completedScans = 0
    @Published private(set) var actingID: String?
    @Published var query = ""
    @Published var scopeFilter: StartupScopeFilter = .all
    @Published private(set) var lastActionError: StartupActionError?

    /// Injectable runner with a five-second bound in production.
    var launchctlRunner: ([String]) -> (status: Int32, output: String) = { arguments in
        let result = BoundedProcessRunner.run("/bin/launchctl", arguments,
                                              timeout: 5,
                                              maxOutputBytes: 4 * 1024 * 1024)
        return (result.status, String(decoding: result.output, as: UTF8.self))
    }

    private var inventoryRevision = 0

    var filteredEntries: [StartupEntry] {
        let scoped = entries.filter { entry in
            switch scopeFilter {
            case .all:
                return true
            case .user:
                return entry.item.domain == .userAgents
            case .system:
                return entry.item.domain == .systemAgents
                    || entry.item.domain == .systemDaemons
            case .orphans:
                return entry.classification == .orphan
            case .disabled:
                return entry.item.isDisabledByHexa
            }
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return scoped }
        return scoped.filter { entry in
            let haystack = ([entry.item.label ?? "",
                             entry.item.plistURL.lastPathComponent]
                            + entry.item.executables)
                .joined(separator: " ")
                .lowercased()
            return haystack.contains(q)
        }
    }

    var orphanCount: Int {
        entries.count(where: { $0.classification == .orphan })
    }

    var canChangeInventory: Bool {
        phase != .scanning && actingID == nil
    }

    // MARK: - Refresh

    /// Inventory reads and writes are mutually exclusive until publication.
    @MainActor
    func refresh() async {
        guard canChangeInventory else { return }
        inventoryRevision += 1
        phase = .scanning
        let result = await Task.detached(priority: .userInitiated) {
            Self.scanInventory()
        }.value
        unavailableRoots = result.unavailableRoots
        if result.unavailableRoots.isEmpty {
            entries = result.entries
            phase = .loaded
        } else {
            phase = .failed
        }
        completedScans += 1
    }

    private static func scanInventory() -> (entries: [StartupEntry], unavailableRoots: [String]) {
        let fm = FileManager.default
        let roots: [(path: String, domain: StartupItemDomain)] = [
            ("~/Library/LaunchAgents", .userAgents),
            ("/Library/LaunchAgents", .systemAgents),
            ("/Library/LaunchDaemons", .systemDaemons),
        ]
        var items: [StartupLaunchItem] = []
        var unavailable: [String] = []
        for root in roots {
            let url = URL(fileURLWithPath: (root.path as NSString).expandingTildeInPath)
            let children: [URL]
            do {
                children = try fm.contentsOfDirectory(at: url,
                                                       includingPropertiesForKeys: nil)
            } catch let error as NSError
                where error.domain == NSCocoaErrorDomain &&
                    (error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError) {
                continue
            } catch {
                unavailable.append(root.path)
                continue
            }
            for url in children {
                let name = url.lastPathComponent
                guard name.hasSuffix(".plist") || name.hasSuffix(".plist.disabled"),
                      !isDirectory(url) else { continue }
                items.append(StartupInventory.item(plistURL: url, domain: root.domain))
            }
        }
        guard unavailable.isEmpty else { return ([], unavailable) }
        return (sorted(classify(items)), [])
    }

    private static func classify(_ items: [StartupLaunchItem]) -> [StartupEntry] {
        var ownership: CleanerSupport.OwnershipIndex?
        var registrations: [String: Bool] = [:]
        var mountedVolumes: Set<String>?
        return items.map { item in
            let classification = StartupInventory.classification(for: item, executablePresence: { path in
                var info = stat()
                if stat(path, &info) == 0 { return .present }
                guard errno == ENOENT || errno == ENOTDIR else { return .unknown }
                if path.hasPrefix("/Volumes/"),
                   let volume = path.split(separator: "/").dropFirst().first {
                    if mountedVolumes == nil {
                        mountedVolumes = Set((FileManager.default.mountedVolumeURLs(
                            includingResourceValuesForKeys: nil, options: []) ?? []).map(\.path))
                    }
                    guard mountedVolumes?.contains("/Volumes/\(volume)") == true else { return .unknown }
                }
                return .missing
            }, hasLivingOwner: { label in
                if ownership == nil {
                    ownership = CleanerSupport.OwnershipIndex(installed: Set(
                        InstalledApps.installedBundleApplications(excluding: [])
                            .compactMap { $0.bundleID?.lowercased() }))
                }
                if ownership?.isOwned(label) == true || ownership?.sharesVendorNamespace(label) == true {
                    return true
                }
                if let registered = registrations[label] { return registered }
                let registered = NSWorkspace.shared.urlForApplication(withBundleIdentifier: label) != nil
                registrations[label] = registered
                return registered
            })
            return StartupEntry(item: item, classification: classification)
        }
    }

    private static func sorted(_ entries: [StartupEntry]) -> [StartupEntry] {
        func domainRank(_ domain: StartupItemDomain) -> Int {
            switch domain {
            case .userAgents: return 0
            case .systemAgents: return 1
            case .systemDaemons: return 2
            }
        }
        return entries.sorted {
            let rankA = domainRank($0.item.domain)
            let rankB = domainRank($1.item.domain)
            if rankA != rankB { return rankA < rankB }
            let nameA = $0.item.plistURL.lastPathComponent.lowercased()
            let nameB = $1.item.plistURL.lastPathComponent.lowercased()
            if nameA != nameB { return nameA < nameB }
            return $0.item.plistURL.path < $1.item.plistURL.path
        }
    }

    // MARK: - Job status

    @MainActor
    func refreshStatus(for entryID: String) async {
        guard phase != .scanning, actingID != entryID,
              let item = entries.first(where: { $0.id == entryID })?.item,
              item.domain == .userAgents, let label = item.label else { return }
        let runner = launchctlRunner
        let revision = inventoryRevision
        let status = await Task.detached(priority: .userInitiated) {
            Self.inspect(label: label, runner: runner)
        }.value
        guard !Task.isCancelled, revision == inventoryRevision, actingID != entryID,
              let index = entries.firstIndex(where: { $0.item == item }) else { return }
        entries[index].jobStatus = Self.status(status, for: item)
    }

    private typealias LaunchctlRunner = ([String]) -> (status: Int32, output: String)

    private static func inspect(label: String, runner: LaunchctlRunner) -> StartupJobStatus {
        guard let arguments = StartupLaunchctl.printArguments(label: label, uid: getuid()) else {
            return .unknown
        }
        let result = runner(arguments)
        return StartupLaunchctl.printStatus(exitCode: result.status, output: result.output, label: label)
    }

    private static func status(_ observed: StartupJobStatus, for item: StartupLaunchItem) -> StartupJobStatus {
        if case .loaded = observed, !observed.isLoaded(from: item.plistURL) { return .unknown }
        return observed
    }

    // MARK: - Disable / restore

    @MainActor
    func apply(_ action: StartupAction, to confirmed: StartupEntry) async {
        guard canChangeInventory else { return }
        guard entries.contains(where: { $0.item == confirmed.item }),
              let identity = confirmed.item.identity, let label = confirmed.item.label else {
            lastActionError = .identityChanged
            return
        }
        let source = confirmed.item.plistURL
        let destination: URL
        let operation: (() -> StartupJobStatus) -> StartupActionError?
        let runner = launchctlRunner
        switch action {
        case .disable:
            guard let plan = StartupPlanner.disablePlan(for: confirmed.item,
                                                        classification: confirmed.classification,
                                                        uid: getuid()) else {
                lastActionError = .notPlanned
                return
            }
            destination = plan.disabledURL
            operation = { inspect in
                Self.performDisable(plan, identity: identity, inspect: inspect, runner: runner)
            }
        case .restore:
            guard let plan = StartupPlanner.restorePlan(for: confirmed.item) else {
                lastActionError = .notPlanned
                return
            }
            destination = plan.restoredURL
            let plistDefault = confirmed.item.disabledInPlist
            operation = { inspect in
                Self.performRestore(plan, identity: identity, label: label, plistDefault: plistDefault,
                                    inspect: inspect, runner: runner)
            }
        }

        lastActionError = nil
        inventoryRevision += 1
        actingID = confirmed.id
        defer { actingID = nil }
        let result = await Task.detached(priority: .userInitiated) {
            var observed: StartupJobStatus = .unknown
            let error = operation {
                let status = Self.inspect(label: label, runner: runner)
                observed = status
                return status
            }
            var checkedPaths: Set<String> = []
            var items: [StartupLaunchItem] = []
            for url in [source, destination] {
                if let mode = Self.fileMode(at: url) {
                    checkedPaths.insert(url.path)
                    if mode & S_IFMT != S_IFDIR {
                        items.append(StartupInventory.item(plistURL: url, domain: .userAgents))
                    }
                } else if errno == ENOENT || errno == ENOTDIR {
                    checkedPaths.insert(url.path)
                }
            }
            let completedMove = checkedPaths.count == 2 && items.count == 1 &&
                items.first?.plistURL == destination && items.first?.identity == identity
            let current = Self.classify(items).map { entry in
                var entry = entry
                if entry.item.label == label {
                    entry.jobStatus = Self.status(observed, for: entry.item)
                }
                return entry
            }
            return (error: error ?? (completedMove ? nil : .incompleteTransition),
                    checkedPaths: checkedPaths, entries: current)
        }.value
        entries = Self.sorted(entries.filter { !result.checkedPaths.contains($0.id) } + result.entries)
        if result.checkedPaths.count != 2 { phase = .failed }
        lastActionError = result.error
    }

    private static func performDisable(
        _ plan: StartupDisablePlan,
        identity: StartupPlistIdentity,
        inspect: () -> StartupJobStatus,
        runner: LaunchctlRunner
    ) -> StartupActionError? {
        let source = plan.sourceURL
        let destination = plan.disabledURL
        guard fileMode(at: destination) == nil, errno == ENOENT else { return .destinationExists }
        guard matches(identity, at: source) else { return .identityChanged }

        let before = inspect()
        let wasLoaded = before.isLoaded(from: source)
        guard wasLoaded || before == .absent else { return .printVerificationFailed }
        guard matches(identity, at: source) else { return .identityChanged }
        if wasLoaded {
            _ = runner(plan.bootoutArguments)
            let after = inspect()
            guard after == .absent else {
                return recoverRegistration(
                    at: source, identity: identity, status: after == .unknown ? inspect() : after,
                    after: .printVerificationFailed, inspect: inspect, runner: runner)
            }
        }

        let failure: StartupActionError
        if !matches(identity, at: source) {
            failure = .identityChanged
        } else if !move(from: source, to: destination) {
            failure = .renameFailed
        } else {
            guard matches(identity, at: destination) else { return .incompleteTransition }
            if inspect() == .absent {
                return verifiedMove(from: source, to: destination, identity: identity)
                    ? nil : .incompleteTransition
            }
            guard moveBack(from: destination, to: source, identity: identity) else {
                return .incompleteTransition
            }
            failure = .printVerificationFailed
        }

        guard wasLoaded else { return failure }
        return recoverRegistration(at: source, identity: identity, status: inspect(),
                                   after: failure, inspect: inspect, runner: runner)
    }

    private static func recoverRegistration(
        at source: URL,
        identity: StartupPlistIdentity,
        status: StartupJobStatus,
        after failure: StartupActionError,
        inspect: () -> StartupJobStatus,
        runner: LaunchctlRunner
    ) -> StartupActionError {
        if status.isLoaded(from: source), matches(identity, at: source) { return failure }
        guard status == .absent, matches(identity, at: source),
              let arguments = StartupLaunchctl.bootstrapArguments(plistPath: source.path, uid: getuid()) else {
            return .incompleteTransition
        }
        _ = runner(arguments)
        return inspect().isLoaded(from: source) ? failure : .incompleteTransition
    }

    private static func performRestore(
        _ plan: StartupRestorePlan,
        identity: StartupPlistIdentity,
        label: String,
        plistDefault: Bool,
        inspect: () -> StartupJobStatus,
        runner: LaunchctlRunner
    ) -> StartupActionError? {
        let source = plan.sourceURL
        let destination = plan.restoredURL
        guard fileMode(at: destination) == nil, errno == ENOENT else { return .destinationExists }
        guard matches(identity, at: source) else { return .identityChanged }
        guard inspect() == .absent else { return .printVerificationFailed }
        guard matches(identity, at: source) else { return .identityChanged }
        guard let arguments = StartupLaunchctl.bootstrapArguments(plistPath: destination.path, uid: getuid()),
              move(from: source, to: destination) else { return .renameFailed }
        guard matches(identity, at: destination) else { return .incompleteTransition }

        _ = runner(arguments)
        var status = inspect()
        var blockedByPreferences = false
        if status == .absent {
            let preferences = runner(["print-disabled", "gui/\(getuid())"])
            blockedByPreferences = preferences.status == 0 &&
                StartupLaunchctl.isDisabled(label: label, plistDefault: plistDefault, in: preferences.output) == true
            status = inspect()
        }
        if status.isLoaded(from: destination) || (blockedByPreferences && status == .absent) {
            return verifiedMove(from: source, to: destination, identity: identity)
                ? nil : .incompleteTransition
        }
        let safeToRevert: Bool
        switch status {
        case .absent: safeToRevert = true
        case .loaded(let details):
            safeToRevert = details.plistPath?.hasPrefix("/") == true && !status.isLoaded(from: destination)
        case .unknown: safeToRevert = false
        }
        guard safeToRevert,
              moveBack(from: destination, to: source, identity: identity) else {
            return .incompleteTransition
        }
        return .bootstrapFailed
    }

    private static func matches(_ identity: StartupPlistIdentity, at url: URL) -> Bool {
        // The parent may be a symlinked folder (dotfiles setups): stat
        // follows it, while identity(at:) still lstats the final file.
        var parent = stat()
        guard stat(url.deletingLastPathComponent().path, &parent) == 0,
              parent.st_mode & S_IFMT == S_IFDIR else { return false }
        return StartupInventory.identity(at: url) == identity
    }

    private static func move(from source: URL, to destination: URL) -> Bool {
        renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0
    }

    private static func verifiedMove(from source: URL, to destination: URL, identity: StartupPlistIdentity) -> Bool {
        matches(identity, at: destination) && fileMode(at: source) == nil && errno == ENOENT
    }

    private static func moveBack(from source: URL, to destination: URL, identity: StartupPlistIdentity) -> Bool {
        matches(identity, at: source) && move(from: source, to: destination) && matches(identity, at: destination)
    }

    private static func fileMode(at url: URL) -> mode_t? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return info.st_mode
    }

    private static func isDirectory(_ url: URL) -> Bool {
        guard let mode = fileMode(at: url) else { return false }
        return mode & S_IFMT == S_IFDIR
    }
}
