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
         printVerificationFailed, renameFailed, bootstrapFailed
}

struct StartupEntry: Identifiable {
    let item: StartupLaunchItem
    let classification: StartupClassification
    var printStatus: StartupPrintStatus?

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
    @Published private(set) var actingIDs: Set<String> = []
    @Published var query = ""
    @Published var scopeFilter: StartupScopeFilter = .all
    @Published private(set) var lastActionError: StartupActionError?

    /// Injectable launchctl runner, so a future test can record the
    /// arguments instead of touching the real domain. The default runs
    /// `/bin/launchctl` through `BoundedProcessRunner` with a 5 second
    /// bound and decodes the output lossily.
    var launchctlRunner: ([String]) -> (status: Int32, output: String) = { arguments in
        let result = BoundedProcessRunner.run("/bin/launchctl", arguments,
                                              timeout: 5,
                                              maxOutputBytes: 4 * 1024 * 1024)
        return (result.status, String(decoding: result.output, as: UTF8.self))
    }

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

    // MARK: - Refresh generation guard

    private let generationLock = NSLock()
    private var refreshGeneration = 0

    private func nextRefreshGeneration() -> Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        refreshGeneration += 1
        return refreshGeneration
    }

    private func isCurrentRefreshGeneration(_ generation: Int) -> Bool {
        generationLock.lock()
        defer { generationLock.unlock() }
        return generation == refreshGeneration
    }

    // MARK: - Refresh

    /// Enumerates the three launchd roots on demand and publishes the
    /// new snapshot on the main thread, unless a newer refresh has
    /// superseded this one. A missing root reads as an empty root; only
    /// a user root that exists but cannot be enumerated fails the load.
    func refresh() async {
        let generation = nextRefreshGeneration()
        await MainActor.run { phase = .scanning }
        let result = await Task.detached(priority: .userInitiated) {
            Self.scanInventory()
        }.value
        await MainActor.run {
            guard isCurrentRefreshGeneration(generation) else { return }
            if result.userRootFailed {
                phase = .failed
            } else {
                entries = result.entries
                phase = .loaded
            }
        }
    }

    private static func scanInventory() -> (entries: [StartupEntry], userRootFailed: Bool) {
        let fm = FileManager.default
        let roots: [(url: URL, domain: StartupItemDomain)] = [
            (URL(fileURLWithPath: NSHomeDirectory() + "/Library/LaunchAgents"), .userAgents),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), .systemAgents),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), .systemDaemons),
        ]
        let installedIDs = Set(InstalledApps.installedBundleApplications(excluding: [])
            .compactMap(\.bundleID)
            .map { $0.lowercased() })
        let ownership = CleanerSupport.OwnershipIndex(installed: installedIDs)
        var registrations: [String: Bool] = [:]
        let executableExists: (String) -> Bool = {
            $0.hasPrefix("/Volumes/") || fm.fileExists(atPath: $0)
        }

        func domainRank(_ domain: StartupItemDomain) -> Int {
            switch domain {
            case .userAgents: return 0
            case .systemAgents: return 1
            case .systemDaemons: return 2
            }
        }

        var collected: [StartupEntry] = []
        var userRootFailed = false
        for root in roots {
            guard fm.fileExists(atPath: root.url.path) else { continue }
            let children: [URL]
            do {
                children = try fm.contentsOfDirectory(at: root.url,
                                                       includingPropertiesForKeys: nil)
            } catch {
                if root.domain == .userAgents { userRootFailed = true }
                continue
            }
            for url in children {
                let name = url.lastPathComponent
                guard name.hasSuffix(".plist") || name.hasSuffix(".plist.disabled"),
                      !isDirectory(url) else { continue }
                let item = StartupInventory.item(plistURL: url, domain: root.domain)
                let classification = StartupInventory.classification(
                    for: item, executableExists: executableExists) { label in
                    if ownership.isOwned(label) || ownership.sharesVendorNamespace(label) {
                        return true
                    }
                    if let registered = registrations[label] { return registered }
                    let registered = NSWorkspace.shared
                        .urlForApplication(withBundleIdentifier: label) != nil
                    registrations[label] = registered
                    return registered
                }
                collected.append(StartupEntry(item: item,
                                              classification: classification,
                                              printStatus: nil))
            }
        }
        collected.sort {
            let rankA = domainRank($0.item.domain)
            let rankB = domainRank($1.item.domain)
            if rankA != rankB { return rankA < rankB }
            let nameA = $0.item.plistURL.lastPathComponent.lowercased()
            let nameB = $1.item.plistURL.lastPathComponent.lowercased()
            if nameA != nameB { return nameA < nameB }
            return $0.item.plistURL.path < $1.item.plistURL.path
        }
        return (collected, userRootFailed)
    }

    // MARK: - Print status

    /// Asks launchd once for the loaded state of one user item. A
    /// non-user item or an unsafe label is a no-op; a failed `print`
    /// leaves an empty (unknown) status instead of a stale answer.
    func refreshStatus(for entryID: String) async {
        let snapshot: StartupEntry? = await MainActor.run {
            entries.first(where: { $0.id == entryID })
        }
        guard let snapshot,
              snapshot.item.domain == .userAgents,
              let label = snapshot.item.label,
              let printArguments = StartupLaunchctl.printArguments(
                label: label, uid: getuid()) else { return }
        let runner = launchctlRunner
        let result = await Task.detached(priority: .userInitiated) {
            runner(printArguments)
        }.value
        let status = result.status == 0
            ? StartupLaunchctl.parsePrintOutput(result.output)
            : StartupPrintStatus()
        await MainActor.run {
            guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
            entries[index].printStatus = status
        }
    }

    // MARK: - Disable / restore

    /// Boots the job out of the user domain, proves with `print` that
    /// launchd no longer reports it, revalidates the plist identity and
    /// only then renames it to `<name>.plist.disabled`. The entry is
    /// replaced by the item re-read from the disabled URL.
    func disable(entryID: String) async {
        await MainActor.run {
            lastActionError = nil
            actingIDs.insert(entryID)
        }
        let snapshot: StartupEntry? = await MainActor.run {
            entries.first(where: { $0.id == entryID })
        }
        guard let snapshot,
              let plan = StartupPlanner.disablePlan(for: snapshot.item,
                                                    classification: snapshot.classification,
                                                    uid: getuid()) else {
            await concludeAction(entryID: entryID, error: .notPlanned)
            return
        }
        let runner = launchctlRunner
        let label = snapshot.item.label
        let outcome = await Task.detached(priority: .userInitiated) {
            Self.performDisable(plan: plan, label: label, runner: runner)
        }.value
        switch outcome {
        case .success(let newItem):
            await MainActor.run {
                if let index = entries.firstIndex(where: { $0.id == entryID }) {
                    entries[index] = StartupEntry(item: newItem,
                                                  classification: snapshot.classification,
                                                  printStatus: nil)
                }
            }
            await concludeAction(entryID: entryID, error: nil)
        case .failure(let error):
            await concludeAction(entryID: entryID, error: error)
        }
    }

    /// Renames `<name>.plist.disabled` back to `<name>.plist` and
    /// bootstraps the restored path. When the bootstrap fails the file
    /// is renamed back to its disabled name before the error is marked.
    func restore(entryID: String) async {
        await MainActor.run {
            lastActionError = nil
            actingIDs.insert(entryID)
        }
        let snapshot: StartupEntry? = await MainActor.run {
            entries.first(where: { $0.id == entryID })
        }
        guard let snapshot,
              let plan = StartupPlanner.restorePlan(for: snapshot.item) else {
            await concludeAction(entryID: entryID, error: .notPlanned)
            return
        }
        let runner = launchctlRunner
        let outcome = await Task.detached(priority: .userInitiated) {
            Self.performRestore(plan: plan, runner: runner)
        }.value
        switch outcome {
        case .success(let newItem):
            await MainActor.run {
                if let index = entries.firstIndex(where: { $0.id == entryID }) {
                    entries[index] = StartupEntry(item: newItem,
                                                  classification: snapshot.classification,
                                                  printStatus: nil)
                }
            }
            await concludeAction(entryID: entryID, error: nil)
            await refreshStatus(for: newItem.plistURL.path)
        case .failure(let error):
            await concludeAction(entryID: entryID, error: error)
        }
    }

    /// Every action exit funnels here on the main thread: the error is
    /// recorded (a nil error keeps the cleared state) and the acting
    /// flag is removed, which is the `defer` removal for an action that
    /// hops between the main thread and a detached worker.
    private func concludeAction(entryID: String, error: StartupActionError?) async {
        await MainActor.run {
            if let error { lastActionError = error }
            actingIDs.remove(entryID)
        }
    }

    private static func performDisable(
        plan: StartupDisablePlan,
        label: String?,
        runner: ([String]) -> (status: Int32, output: String)
    ) -> Result<StartupLaunchItem, StartupActionError> {
        let fm = FileManager.default
        guard !pathExists(plan.disabledURL) else { return .failure(.destinationExists) }
        // The identity is captured before the bootout: after it, the
        // file must still be the very file the plan was made for. A
        // source that vanished reads as a changed identity.
        guard let identity = UninstallerSupport.fileIdentity(at: plan.sourceURL) else {
            return .failure(.identityChanged)
        }
        // The bootout exit status is deliberately not trusted: booting
        // out a job launchd has not loaded yet exits nonzero, which is
        // not a failure. The print check below is the proof.
        _ = runner(plan.bootoutArguments)
        // One `print` after the bootout, no polling: a nonzero status
        // proves launchd no longer reports the job, as in the
        // uninstaller's unload check. Only then may the rename happen.
        guard let label,
              let printArguments = StartupLaunchctl.printArguments(
                label: label, uid: getuid()),
              runner(printArguments).status != 0 else {
            return .failure(.printVerificationFailed)
        }
        guard UninstallerSupport.fileIdentity(at: plan.sourceURL) == identity,
              !isSymbolicLink(plan.sourceURL) else {
            return .failure(.identityChanged)
        }
        do {
            try fm.moveItem(at: plan.sourceURL, to: plan.disabledURL)
        } catch {
            return .failure(.renameFailed)
        }
        return .success(StartupInventory.item(plistURL: plan.disabledURL,
                                              domain: .userAgents))
    }

    private static func performRestore(
        plan: StartupRestorePlan,
        runner: ([String]) -> (status: Int32, output: String)
    ) -> Result<StartupLaunchItem, StartupActionError> {
        let fm = FileManager.default
        guard !pathExists(plan.restoredURL) else { return .failure(.destinationExists) }
        do {
            try fm.moveItem(at: plan.sourceURL, to: plan.restoredURL)
        } catch {
            return .failure(.renameFailed)
        }
        guard let bootstrapArguments = StartupLaunchctl.bootstrapArguments(
                plistPath: plan.restoredURL.path, uid: getuid()),
              runner(bootstrapArguments).status == 0 else {
            try? fm.moveItem(at: plan.restoredURL, to: plan.sourceURL)
            return .failure(.bootstrapFailed)
        }
        return .success(StartupInventory.item(plistURL: plan.restoredURL,
                                              domain: .userAgents))
    }

    // MARK: - lstat helpers

    private static func fileMode(at url: URL) -> mode_t? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return info.st_mode
    }

    private static func pathExists(_ url: URL) -> Bool {
        fileMode(at: url) != nil
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        guard let mode = fileMode(at: url) else { return false }
        return (mode & S_IFMT) == S_IFLNK
    }

    private static func isDirectory(_ url: URL) -> Bool {
        guard let mode = fileMode(at: url) else { return false }
        return (mode & S_IFMT) == S_IFDIR
    }
}
