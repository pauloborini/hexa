// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import Combine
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

enum StartupAction: Hashable {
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
    @Published private(set) var statusRefreshRevision = 0
    @Published private(set) var actingID: String?
    @Published var query = ""
    @Published var scopeFilter: StartupScopeFilter = .all
    @Published private(set) var lastActionError: StartupActionError?
    @Published var revealID: String?
    private var lastActionID: String?
    private var lastActionIdentity: StartupPlistIdentity?
    private var revealAfterAction = false

    /// Revele o item original ou o novo caminho após a mudança, sem repetir o comando.
    func revealLastAction() {
        guard let id = actingID ?? lastActionID, let identity = lastActionIdentity,
              entries.contains(where: { $0.id == id && $0.item.identity == identity }) else { return }
        revealAfterAction = actingID != nil
        if !filteredEntries.contains(where: { $0.id == id }) {
            scopeFilter = .all
            query = ""
        }
        revealID = id
    }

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
    func refresh(userRequested: Bool = true) async {
        guard canChangeInventory else { return }
        inventoryRevision += 1
        if userRequested {
            ActivityCenter.shared.start(.startupScan)
        }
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
        statusRefreshRevision += 1
        if userRequested {
            let detail = String(format: FeatureStrings.startupManager(L10n.shared.language).itemCountFormat,
                                result.entries.count)
            ActivityCenter.shared.update(.startupScan, phase == .loaded ? .completed : .failed,
                                         detail: phase == .loaded ? detail : nil)
        }
    }

    private static let systemRoots: [(path: String, domain: StartupItemDomain)] = [
        ("/Library/LaunchAgents", .systemAgents),
        ("/Library/LaunchDaemons", .systemDaemons),
    ]

    private static func systemRoot(matching directory: stat) -> (path: String, domain: StartupItemDomain)? {
        let protectedRoots = systemRoots + [
            ("/System/Library/LaunchAgents", .systemAgents),
            ("/System/Library/LaunchDaemons", .systemDaemons),
        ]
        return protectedRoots.first { root in
            var info = stat()
            return stat(root.path, &info) == 0 && sameFile(info, directory)
        }
    }

    private static func scanInventory() -> (entries: [StartupEntry], unavailableRoots: [String]) {
        let fm = FileManager.default
        let roots: [(path: String, domain: StartupItemDomain)] = [
            ("~/Library/LaunchAgents", .userAgents)
        ] + systemRoots
        var items: [StartupLaunchItem] = []
        var unavailable: [String] = []
        for root in roots {
            let url = URL(fileURLWithPath: (root.path as NSString).expandingTildeInPath)
            var domain = root.domain
            var directory = stat()
            if domain == .userAgents, stat(url.path, &directory) == 0,
               let systemRoot = systemRoot(matching: directory) {
                if systemRoots.contains(where: { $0.path == systemRoot.path }) { continue }
                domain = systemRoot.domain
            }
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
                items.append(StartupInventory.item(plistURL: url, domain: domain))
            }
        }
        guard unavailable.isEmpty else { return ([], unavailable) }
        return (sorted(classify(items)), [])
    }

    private static func classify(_ items: [StartupLaunchItem]) -> [StartupEntry] {
        var ownership: CleanerSupport.OwnershipIndex?
        var ownershipScanComplete = true
        var registrations: [String: Bool] = [:]
        var mountedVolumes: Set<String>?
        return items.map { item in
            let classification = StartupInventory.classification(for: item, executablePresence: { path in
                StartupInventory.executablePresence(at: path) { volume in
                    if mountedVolumes == nil {
                        mountedVolumes = Set((FileManager.default.mountedVolumeURLs(
                            includingResourceValuesForKeys: nil, options: []) ?? []).map(\.path))
                    }
                    return mountedVolumes?.contains(volume) == true
                }
            }, hasLivingOwner: { label in
                if ownership == nil {
                    let apps = InstalledApps.installedApplications(includeSystemApplications: true) {
                        ownershipScanComplete = false
                    }
                    ownership = CleanerSupport.OwnershipIndex(
                        installed: Set(apps.compactMap { $0.bundleID?.lowercased() }))
                }
                if ownership?.isOwned(label) == true || ownership?.sharesVendorNamespace(label) == true {
                    return true
                }
                let registered = registrations[label] ?? (InstalledApps.url(for: label) != nil)
                registrations[label] = registered
                if registered { return true }
                return ownershipScanComplete ? false : nil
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
        let activity = ActivityCenter.Action.startupChange(action)
        let center = ActivityCenter.shared
        center.dismiss(.startupChange(action == .disable ? .restore : .disable))
        lastActionID = confirmed.id
        lastActionIdentity = confirmed.item.identity
        revealAfterAction = false
        center.start(activity, detail: confirmed.item.label ?? confirmed.item.plistURL.lastPathComponent)
        defer {
            let status: ActivityCenter.Status
            if lastActionError != nil { status = .failed }
            else if phase == .failed { status = .partial }
            else { status = .completed }
            center.update(activity, status)
        }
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
        defer {
            actingID = nil
            statusRefreshRevision += 1
            if revealAfterAction { revealLastAction() }
            revealAfterAction = false
        }
        let result = await Task.detached(priority: .userInitiated) {
            var observed: StartupJobStatus = .unknown
            let error = operation {
                let status = Self.inspect(label: label, runner: runner)
                observed = status
                return status
            }
            // A lookup can find a different spelling on a case-insensitive volume.
            // The inventory uses the directory's actual names in both volume modes.
            let inventory = Self.scanInventory()
            let completedMove = Self.fileMode(at: source) == nil && errno == ENOENT &&
                StartupInventory.identity(at: destination) == identity
            return (error: error ?? (completedMove ? nil : .incompleteTransition),
                    inventory: inventory, observed: observed)
        }.value
        unavailableRoots = result.inventory.unavailableRoots
        if unavailableRoots.isEmpty {
            let previousEntries = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            entries = result.inventory.entries.map { entry in
                var entry = entry
                if entry.item.domain == .userAgents, entry.item.label == label,
                   entry.item.identity == identity,
                   entry.item.plistURL == source || entry.item.plistURL == destination {
                    entry.jobStatus = Self.status(result.observed, for: entry.item)
                } else if let previous = previousEntries[entry.id], previous.item == entry.item {
                    entry.jobStatus = previous.jobStatus
                }
                return entry
            }
            phase = .loaded
        } else {
            phase = .failed
        }
        lastActionError = result.error
        if unavailableRoots.isEmpty, entries.contains(where: {
            $0.id == destination.path && $0.item.identity == identity
        }) {
            lastActionID = destination.path
        }
    }

    private static func performDisable(
        _ plan: StartupDisablePlan,
        identity: StartupPlistIdentity,
        inspect: () -> StartupJobStatus,
        runner: LaunchctlRunner
    ) -> StartupActionError? {
        let source = plan.sourceURL
        let destination = plan.disabledURL
        guard let directory = openUserDirectory(for: source) else { return .identityChanged }
        defer { close(directory) }
        guard isMissing(destination, in: directory) else { return .destinationExists }
        guard matches(identity, at: source, in: directory) else { return .identityChanged }

        let before = inspect()
        let wasLoaded = before.isLoaded(from: source)
        guard wasLoaded || before == .absent else { return .printVerificationFailed }
        if wasLoaded {
            guard inspect().isLoaded(from: source) else { return .printVerificationFailed }
            guard matches(identity, at: source, in: directory) else { return .identityChanged }
            _ = runner(plan.bootoutArguments)
            let after = inspect()
            guard after == .absent else {
                return recoverRegistration(
                    at: source, in: directory, identity: identity, status: after == .unknown ? inspect() : after,
                    after: .printVerificationFailed, inspect: inspect, runner: runner)
            }
        }

        let failure: StartupActionError
        if let error = move(from: source, to: destination, identity: identity, in: directory) {
            guard error != .incompleteTransition else { return error }
            failure = error
        } else {
            if inspect() == .absent {
                return verifiedMove(from: source, to: destination, identity: identity, in: directory)
                    ? nil : .incompleteTransition
            }
            guard move(from: destination, to: source, identity: identity, in: directory) == nil else {
                return .incompleteTransition
            }
            failure = .printVerificationFailed
        }

        guard wasLoaded else { return failure }
        return recoverRegistration(at: source, in: directory, identity: identity, status: inspect(),
                                   after: failure, inspect: inspect, runner: runner)
    }

    private static func recoverRegistration(
        at source: URL,
        in directory: Int32,
        identity: StartupPlistIdentity,
        status: StartupJobStatus,
        after failure: StartupActionError,
        inspect: () -> StartupJobStatus,
        runner: LaunchctlRunner
    ) -> StartupActionError {
        if status.isLoaded(from: source), matches(identity, at: source, in: directory) { return failure }
        guard status == .absent,
              let arguments = StartupLaunchctl.bootstrapArguments(plistPath: source.path, uid: getuid()),
              matches(identity, at: source, in: directory) else {
            return .incompleteTransition
        }
        _ = runner(arguments)
        guard inspect().isLoaded(from: source), matches(identity, at: source, in: directory) else {
            return .incompleteTransition
        }
        return failure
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
        guard let directory = openUserDirectory(for: source) else { return .identityChanged }
        defer { close(directory) }
        guard isMissing(destination, in: directory) else { return .destinationExists }
        guard matches(identity, at: source, in: directory) else { return .identityChanged }
        guard inspect() == .absent else { return .printVerificationFailed }
        guard let arguments = StartupLaunchctl.bootstrapArguments(plistPath: destination.path, uid: getuid()) else {
            return .renameFailed
        }
        if let error = move(from: source, to: destination, identity: identity, in: directory) { return error }

        var status = inspect()
        var blockedByPreferences = false
        if status == .absent {
            guard matches(identity, at: destination, in: directory) else { return .incompleteTransition }
            _ = runner(arguments)
            status = inspect()
            if status == .absent {
                let preferences = runner(["print-disabled", "gui/\(getuid())"])
                blockedByPreferences = preferences.status == 0 &&
                    StartupLaunchctl.isDisabled(label: label, plistDefault: plistDefault, in: preferences.output) == true
                status = inspect()
            }
        }
        if status.isLoaded(from: destination) || (blockedByPreferences && status == .absent) {
            return verifiedMove(from: source, to: destination, identity: identity, in: directory)
                ? nil : .incompleteTransition
        }
        let safeToRevert: Bool
        switch status {
        case .absent: safeToRevert = true
        case .loaded(let details):
            guard let path = details.plistPath, path.hasPrefix("/") else { return .incompleteTransition }
            var registered = stat()
            guard stat(path, &registered) == 0 else { return .incompleteTransition }
            safeToRevert = registered.st_dev != identity.device || registered.st_ino != identity.inode
        case .unknown: safeToRevert = false
        }
        guard safeToRevert,
              move(from: destination, to: source, identity: identity, in: directory) == nil else {
            return .incompleteTransition
        }
        return .bootstrapFailed
    }

    private static func openUserDirectory(for url: URL) -> Int32? {
        let descriptor = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        var directory = stat()
        guard fstat(descriptor, &directory) == 0, systemRoot(matching: directory) == nil else {
            close(descriptor)
            return nil
        }
        return descriptor
    }

    private static func matches(_ identity: StartupPlistIdentity, at url: URL, in directory: Int32) -> Bool {
        var opened = stat()
        var current = stat()
        guard fstat(directory, &opened) == 0,
              stat(url.deletingLastPathComponent().path, &current) == 0, sameFile(opened, current),
              StartupInventory.identity(at: url) == identity,
              let file = fileInfo(at: url, in: directory),
              file.st_dev == identity.device, file.st_ino == identity.inode else { return false }
        return true
    }

    private static func move(
        from source: URL, to destination: URL, identity: StartupPlistIdentity, in directory: Int32
    ) -> StartupActionError? {
        guard matches(identity, at: source, in: directory) else { return .identityChanged }
        let flags = UInt32(RENAME_EXCL)
        guard renameatx_np(directory, source.lastPathComponent, directory, destination.lastPathComponent, flags) == 0
        else { return errno == EEXIST ? .destinationExists : .renameFailed }
        guard let moved = fileInfo(at: destination, in: directory) else { return .incompleteTransition }
        if verifiedMove(from: source, to: destination, identity: identity, in: directory) { return nil }

        // Darwin offers no rename conditional on an inode. Compensate only while
        // the observed entry is still in place and the original name is free.
        guard isMissing(source, in: directory),
              let current = fileInfo(at: destination, in: directory), sameFile(moved, current),
              renameatx_np(directory, destination.lastPathComponent, directory, source.lastPathComponent, flags) == 0,
              let returned = fileInfo(at: source, in: directory), sameFile(moved, returned),
              isMissing(destination, in: directory) else { return .incompleteTransition }
        return .identityChanged
    }

    private static func verifiedMove(
        from source: URL, to destination: URL, identity: StartupPlistIdentity, in directory: Int32
    ) -> Bool {
        matches(identity, at: destination, in: directory) && isMissing(source, in: directory)
    }

    private static func isMissing(_ url: URL, in directory: Int32) -> Bool {
        fileInfo(at: url, in: directory) == nil && errno == ENOENT
    }

    private static func fileInfo(at url: URL, in directory: Int32) -> stat? {
        var info = stat()
        guard fstatat(directory, url.lastPathComponent, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        return info
    }

    private static func sameFile(_ lhs: stat, _ rhs: stat) -> Bool {
        lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino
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
