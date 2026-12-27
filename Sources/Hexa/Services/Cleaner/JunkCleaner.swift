// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import AppKit
import Combine

/// Finds junk the Mac accumulates — leftovers of uninstalled apps, orphaned
/// startup items, caches, logs, developer build junk, the Trash, forgotten
/// screenshots — lets the user review every single path with its size, and
/// moves what they confirm to the Trash. Nothing is deleted in place,
/// nothing is touched while the scan runs, and nothing runs at all until the
/// user opens the tool.
///
/// The safety model, in order of importance:
/// 1. Review first. Every item shows its full path and size before anything
///    happens, and uncertain finds start unchecked.
/// 2. Trash, not delete. Every removal is a reversible move to the Trash
///    (the Trash category itself is the one explicit exception).
/// 3. Never guess against a living app. A leftover needs a bundle shaped
///    name, or a shared-container wrapper that leaves one, whose owner is
///    not installed, not running, not registered, not Apple, and not in the
///    same vendor namespace as any installed identifier. Container metadata
///    may name that owner. A display name or a vendor folder is never proof.
/// 4. Scoped roots only. Items come from fixed, well known junk locations,
///    plus the top level of the screenshot folders, where only files macOS
///    itself marked as screen captures are ever considered. The general
///    scan never enters another app's support tree; symbolic links are
///    never followed and each item is bound to its observed file identity.
final class JunkCleaner: ObservableObject {
    static let shared = JunkCleaner()

    enum Phase: Equatable {
        case idle
        case scanning
        case results
        case cleaning
        case done(movedToTrash: Int64, freedPermanently: Int64, failed: Int)
    }

    struct Item: Identifiable, Equatable {
        let id: UUID
        let url: URL
        let category: CleanerSupport.Category
        let size: Int64
        /// A short secondary line: the owning bundle identifier or label.
        let detail: String
        let fileIdentity: UninstallerSupport.FileIdentity?
        /// Whether this find is safe enough to clean without a second look.
        /// Recommended items start selected and live in the safe section of
        /// the interface; the rest wait unchecked under optional.
        let recommended: Bool
        var include: Bool
        /// The folder a Claude Code conversation travels with; nil for every
        /// other find. Its identity is fixed at scan time, like the item's own.
        let companion: URL?
        let companionIdentity: UninstallerSupport.FileIdentity?
        /// The Trash entries the scan counted, for the Trash row only; the
        /// removal reaches these and nothing that arrived later.
        let trashEntries: [TrashEntry]
        /// Browser key matching BrowserJunk.definitions
        let browserKey: String?
        /// Display name for browser (e.g. "Google Chrome")
        let browserName: String?
        /// Specific targets to be trashed for browser items
        let browserTargets: [BrowserJunk.Target]

        var name: String { browserName ?? url.lastPathComponent }

        init(url: URL, category: CleanerSupport.Category, size: Int64,
             detail: String, recommended: Bool, companion: URL? = nil,
             trashEntries: [TrashEntry] = [],
             browserKey: String? = nil, browserName: String? = nil,
             browserTargets: [BrowserJunk.Target] = []) {
            self.id = UUID()
            self.url = url
            self.category = category
            self.size = size
            self.detail = detail
            self.fileIdentity = UninstallerSupport.fileIdentity(at: url)
            self.recommended = recommended
            self.include = recommended
            self.companion = companion
            self.companionIdentity = companion.flatMap { UninstallerSupport.fileIdentity(at: $0) }
            self.trashEntries = trashEntries
            self.browserKey = browserKey
            self.browserName = browserName
            self.browserTargets = browserTargets
        }

        private init(
            id: UUID,
            url: URL,
            category: CleanerSupport.Category,
            size: Int64,
            detail: String,
            fileIdentity: UninstallerSupport.FileIdentity?,
            recommended: Bool,
            include: Bool,
            companion: URL?,
            companionIdentity: UninstallerSupport.FileIdentity?,
            trashEntries: [TrashEntry],
            browserKey: String?,
            browserName: String?,
            browserTargets: [BrowserJunk.Target]
        ) {
            self.id = id
            self.url = url
            self.category = category
            self.size = size
            self.detail = detail
            self.fileIdentity = fileIdentity
            self.recommended = recommended
            self.include = include
            self.companion = companion
            self.companionIdentity = companionIdentity
            self.trashEntries = trashEntries
            self.browserKey = browserKey
            self.browserName = browserName
            self.browserTargets = browserTargets
        }

        fileprivate func withTargets(browser: [BrowserJunk.Target] = [], trash: [TrashEntry] = []) -> Item {
            Item(
                id: id,
                url: url,
                category: category,
                size: browser.reduce(0) { $0 + $1.size } + trash.reduce(0) { $0 + $1.size },
                detail: detail,
                fileIdentity: fileIdentity,
                recommended: recommended,
                include: include,
                companion: companion,
                companionIdentity: companionIdentity,
                trashEntries: trash,
                browserKey: browserKey,
                browserName: browserName,
                browserTargets: browser
            )
        }

        static func == (lhs: Item, rhs: Item) -> Bool {
            lhs.id == rhs.id && lhs.include == rhs.include
        }
    }

    /// A visible Trash entry as the scan saw it: its name and file identity.
    struct TrashEntry: Equatable {
        let name: String
        let identity: UninstallerSupport.FileIdentity?
        let size: Int64
    }

    /// Reason an item could not be removed during a clean pass.
    enum FailureReason: String, Equatable, Codable, CaseIterable {
        case safetyGuardRefused
        case trashIncomplete
        case moveToTrashFailed
        case finderNotRemoved
        case trashEntriesFailed
        case ignored
        case unknown
    }

    /// An item a clean could not remove, kept with its reason so the result
    /// can say what stayed behind. Each item appears at most once per clean.
    struct FailedItem: Identifiable, Equatable {
        let id = UUID()
        let url: URL
        let category: CleanerSupport.Category
        /// A fixed English reason for the failure. Internal: no view shows it.
        let reason: String
        let failureReason: FailureReason

        init(url: URL,
             category: CleanerSupport.Category,
             reason: String,
             failureReason: FailureReason = .unknown) {
            self.url = url
            self.category = category
            self.reason = reason
            self.failureReason = failureReason
        }
    }

    @Published private(set) var phase: Phase = .idle
    /// Guards the check-and-start of a clean: the `.results` check, the
    /// selection and the move to `.cleaning` happen under one lock.
    private let phaseLock = NSLock()
    @Published var items: [Item] = []
    /// The items the last clean could not remove. Filled when a clean ends;
    /// cleared by a new scan and by reset.
    @Published private(set) var failedItems: [FailedItem] = []
    /// Browser names that were skipped during the last clean because they were running.
    @Published private(set) var skippedBrowsers: [String] = []
    /// The category currently being scanned, for the progress line.
    @Published private(set) var scanningCategory: CleanerSupport.Category?
    /// Published signal indicating browser access permission is pending.
    @Published private(set) var browserAccessPending: Bool = false
    /// Standardized ignored paths loaded on demand from `ignoreStore`.
    @Published private(set) var ignoredPaths: [String] = []
    /// Recent Cleaner operation history entries loaded on demand from `historyStore`.
    @Published private(set) var recentHistory: [OperationHistoryEntry] = []

    /// Seam for running applications: injectable for testing.
    static var runningBundleIDs: () -> Set<String> = {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    /// Seam for moving to trash: injectable for testing.
    static var trashRunner: (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    /// Test seam: sets skippedBrowsers directly.
    func setSkippedBrowsersForTesting(_ skipped: [String]) {
        self.skippedBrowsers = skipped
    }
    /// Informational rows of "Onde está o espaço", measured only when the user
    /// presses "Calcular". Nil until then. They have no selection and never
    /// enter `items`, so no clean reaches them.
    @Published private(set) var spaceInventory: [SpaceInventoryRow]?
    /// The measured space map of the same surface: the largest folders, the
    /// refusals met, the volume figures and the estimated system data. Filled
    /// folder by folder while the request runs, so the section fills in instead
    /// of waiting for the end. Nil until the first request.
    @Published private(set) var spaceMap: SpaceMap?
    /// True while a requested measurement runs off the main thread.
    @Published private(set) var spaceInventoryIsComputing = false
    /// The pass a measurement belongs to. Every write compares it, so a stale
    /// callback from an older run never lands on a newer one.
    private(set) var spaceInventoryToken = UUID()
    /// The run that last published `spaceMap`. A cancel only marks that map
    /// partial when this equals the run being stopped, so a remesure that has
    /// not published yet cannot relabel a completed ranking.
    private var spaceMapPublishedToken: UUID?
    /// Lets a running measurement see a reset; the token only guards what reaches the main thread.
    private(set) var spaceInventoryCancellation: CleanerSupport.ScanCancellation?

    /// Drilldown navigation stack for "Onde esta o espaco", populated strictly
    /// on demand when the user opens a folder.
    @Published private(set) var spaceMapStack: [SpaceDirectorySnapshot] = []
    /// True while a requested directory drilldown walk runs off the main thread.
    @Published private(set) var spaceDrilldownIsComputing = false
    var currentSpaceDirectory: SpaceDirectorySnapshot? { spaceMapStack.last }
    private var spaceDrilldownToken = UUID()
    private var spaceDrilldownPublishedToken: UUID?
    private var spaceDrilldownCancellation: CleanerSupport.ScanCancellation?

    /// Local AI models discovered on demand; never touched by `scan` or `CleanerScheduler`.
    @Published private(set) var localModels: [LocalModelItem] = []
    @Published private(set) var localModelsActiveProviders: Set<LocalModelProvider> = []
    @Published private(set) var localModelsFailedProviders: [LocalModelProvider] = []
    @Published private(set) var localModelsIsComputing = false
    @Published private(set) var hasLocalModelDiscovery = false
    @Published private(set) var localModelsRemovalInFlight = false
    @Published private(set) var localModelsRemovalResult: LocalModelRemovalResult?
    private var localModelsToken = UUID()
    private var localModelsCancellation: CleanerSupport.ScanCancellation?

    /// Removed outcome count from the latest completed clean pass on this instance.
    private(set) var lastCleanRemovedCount = 0

    /// The pass this instance runs, and the gate that keeps the Cleaner's
    /// passes apart. The app shares one gate; tests pass their own.
    private let passHolder: CleanerPassGate.Holder
    private let gate: CleanerPassGate
    let ignoreStore: CleanerIgnoreStore
    let historyStore: OperationHistoryStore

    init(passHolder: CleanerPassGate.Holder = .manual,
         gate: CleanerPassGate = .shared,
         ignoreStore: CleanerIgnoreStore = .shared,
         historyStore: OperationHistoryStore = .shared) {
        self.passHolder = passHolder
        self.gate = gate
        self.ignoreStore = ignoreStore
        self.historyStore = historyStore
    }

    /// Changes each time a clean starts or is reset, so a clean that finishes
    /// late cannot land on a newer state.
    private(set) var cleanToken = UUID()
    /// Lets a running clean's background loop see an abort.
    private var cleanCancellation: CleanerSupport.ScanCancellation?

    /// Serializes scans so a re-scan started while one runs is ignored.
    private var scanToken = UUID()
    /// Lets the running scan's background loop see a cancel; the token only
    /// guards what reaches the main thread.
    private var scanCancellation: CleanerSupport.ScanCancellation?

    var selectedSize: Int64 { items.filter(\.include).reduce(0) { $0 + $1.size } }
    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
    var selectedCount: Int { items.filter(\.include).count }

    func items(in category: CleanerSupport.Category) -> [Item] {
        items.filter { $0.category == category }
    }

    func setInclude(_ include: Bool, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].include = include
    }

    func setInclude(_ include: Bool, forCategory category: CleanerSupport.Category) {
        for index in items.indices where items[index].category == category {
            items[index].include = include
        }
    }

    /// Ends whatever this instance runs: a scan, a measurement or a clean.
    /// Their results are dropped when they arrive, and the pass gives up the
    /// Cleaner gate. A move already under way finishes on its own.
    func reset() {
        scanToken = UUID()
        scanCancellation?.cancel()
        scanCancellation = nil
        cleanToken = UUID()
        cleanCancellation?.cancel()
        cleanCancellation = nil
        items = []
        failedItems = []
        skippedBrowsers = []
        browserAccessPending = false
        lastCleanRemovedCount = 0
        clearSpaceInventory()
        clearLargeFiles()
        clearLocalModels()
        scanningCategory = nil
        phase = .idle
        gate.release(passHolder)
    }

    /// Test seam: sets the published phase without running a scan.
    func setPhaseForTesting(_ phase: Phase) { self.phase = phase }

    /// Stops a measurement still running and keeps the figures measured so far,
    /// marked as partial. A stale callback of the stopped run is dropped by the
    /// token comparison in `publishSpaceMap`. Nothing is marked when no run is
    /// under way, or when the stopped run has not published yet: a finished map
    /// of a previous run stays the complete result it was.
    func cancelSpaceInventory() {
        let runToken = spaceInventoryToken
        let stoppedARun = spaceInventoryIsComputing
        spaceInventoryToken = UUID()
        spaceInventoryCancellation?.cancel()
        spaceInventoryCancellation = nil
        spaceInventoryIsComputing = false
        if stoppedARun, spaceMapPublishedToken == runToken {
            spaceMap = spaceMap?.markedCancelled()
        }

        let drilldownToken = spaceDrilldownToken
        let stoppedDrilldown = spaceDrilldownIsComputing
        spaceDrilldownToken = UUID()
        spaceDrilldownCancellation?.cancel()
        spaceDrilldownCancellation = nil
        spaceDrilldownIsComputing = false
        if stoppedDrilldown,
           spaceDrilldownPublishedToken == drilldownToken,
           let last = spaceMapStack.last {
            spaceMapStack[spaceMapStack.count - 1] = last.markedCancelled()
        }
    }

    /// Drops the measured inventory and cancels a measurement still running.
    private func clearSpaceInventory() {
        cancelSpaceInventory()
        spaceInventory = nil
        spaceMap = nil
        spaceMapPublishedToken = nil
        spaceMapStack = []
        spaceDrilldownPublishedToken = nil
    }

    /// The only writer of `spaceMap`: a snapshot from a run that is no longer
    /// current never publishes. Internal so the test can hand it a snapshot
    /// built for a run that was already stopped.
    func publishSpaceMap(_ snapshot: SpaceMap, token: UUID) {
        guard spaceInventoryToken == token else { return }
        spaceMap = snapshot
        spaceMapPublishedToken = token
    }

    // MARK: - Ignore list

    /// Loads persisted ignore paths on demand from `ignoreStore`.
    func refreshIgnoredPaths() {
        ignoredPaths = ignoreStore.allPaths()
    }

    /// Adds `url` to the ignore list and removes matching entries immediately
    /// from both `items` and `largeFiles` in memory.
    @discardableResult
    func ignore(url: URL) -> Bool {
        guard ignoreStore.add(url) else { return false }
        ignoredPaths = ignoreStore.allPaths()
        removeIgnoredInMemory(using: ignoreStore.pathSet())
        return true
    }

    /// Restores an ignored path back into future scans on demand.
    @discardableResult
    func unignore(path: String) -> Bool {
        if ignoreStore.restore(path) {
            ignoredPaths = ignoreStore.allPaths()
            return true
        }
        if let alias = Self.systemAliasPath(for: path), ignoreStore.restore(alias) {
            ignoredPaths = ignoreStore.allPaths()
            return true
        }
        return false
    }

    /// Removes all entries from the ignore list on demand.
    func clearIgnoredPaths() {
        ignoreStore.clear()
        ignoredPaths = ignoreStore.allPaths()
    }

    // MARK: - Operation history

    /// Loads persisted Cleaner operation history on demand from `historyStore`.
    func refreshHistory() {
        recentHistory = historyStore.entries(for: .cleaner)
    }

    /// Clears persisted Cleaner history entries on demand.
    func clearHistory() {
        historyStore.clear(module: .cleaner)
        recentHistory = historyStore.entries(for: .cleaner)
    }

    // MARK: - Space map drilldown

    /// Measures direct children of `url` on demand and updates `spaceMapStack`.
    /// Cancels any previous drilldown walk in flight and ignores stale tokens.
    func drillInto(_ url: URL, home: String = NSHomeDirectory()) {
        let token = UUID()
        spaceDrilldownToken = token
        spaceDrilldownCancellation?.cancel()
        let cancellation = CleanerSupport.ScanCancellation()
        spaceDrilldownCancellation = cancellation
        spaceDrilldownIsComputing = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let snapshot = SpaceInventory.measureDirectory(
                url,
                home: home,
                cancellation: cancellation
            ) { partial in
                DispatchQueue.main.async { [weak self] in
                    self?.publishSpaceDrilldownSnapshot(partial, token: token)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.spaceDrilldownToken == token else { return }
                self.publishSpaceDrilldownSnapshot(snapshot, token: token)
                self.spaceDrilldownCancellation = nil
                self.spaceDrilldownIsComputing = false
            }
        }
    }

    /// Pops the drilldown stack one level (when `index == nil`) or truncates
    /// to `0...index`, cancelling any pending drilldown walk first.
    func popSpaceMap(to index: Int? = nil) {
        spaceDrilldownToken = UUID()
        spaceDrilldownCancellation?.cancel()
        spaceDrilldownCancellation = nil
        spaceDrilldownIsComputing = false

        if let index {
            if index < 0 {
                spaceMapStack = []
            } else if index < spaceMapStack.count {
                spaceMapStack = Array(spaceMapStack.prefix(index + 1))
            }
        } else if !spaceMapStack.isEmpty {
            spaceMapStack.removeLast()
        }
    }

    private func publishSpaceDrilldownSnapshot(_ snapshot: SpaceDirectorySnapshot, token: UUID) {
        guard spaceDrilldownToken == token else { return }
        if let existingIndex = spaceMapStack.firstIndex(where: {
            Self.sameDirectory($0.directory, snapshot.directory)
        }) {
            spaceMapStack = Array(spaceMapStack.prefix(existingIndex)) + [snapshot]
        } else {
            spaceMapStack.append(snapshot)
        }
        spaceDrilldownPublishedToken = token
    }

    // MARK: - Large and old files

    /// The user's own list of large and old files. Nil until the user asks for
    /// one: nothing searches in the background. It carries no selection and
    /// never enters `items`, so no clean of the categories can reach it, and
    /// every candidate starts unmarked by construction.
    @Published private(set) var largeFiles: LargeFiles.SearchResult?
    /// True while a requested search runs off the main thread: the surface
    /// shows the search in progress instead of an empty list.
    @Published private(set) var largeFilesIsComputing = false
    /// The result group starts collapsed, and a new search collapses it again.
    /// Nothing is ever marked for the user.
    @Published var largeFilesExpanded = false
    /// What the last confirmed removal did to each item: moved, refused or
    /// failed. Nil until one runs.
    @Published private(set) var largeFilesRemoval: [LargeFiles.RemovalReport]?
    /// The search a publication belongs to. Every write compares it, so a stale
    /// callback of a superseded run never lands on a newer one.
    private(set) var largeFilesToken = UUID()
    /// Lets a running search see a cancel; the token only guards what reaches
    /// the main thread.
    private(set) var largeFilesCancellation: CleanerSupport.ScanCancellation?
    /// The service owns the batch state across both surfaces and route changes.
    @Published private(set) var largeFilesRemovalInFlight = false

    /// Searches the home folder for the large and old files of the user, with
    /// the thresholds they saved. Only an explicit request calls this: one run
    /// per call, off the main thread, with no timer and no polling. It refuses
    /// to start while a confirmed batch is moving items, so no snapshot can list
    /// an item that is about to leave. A new search drops the list it replaces.
    func measureLargeFiles(home: String = NSHomeDirectory(),
                           thresholds: LargeFiles.Thresholds? = nil,
                           defaults: UserDefaults = .standard) {
        guard !largeFilesIsComputing, !largeFilesRemovalInFlight else { return }
        let token = UUID()
        largeFilesToken = token
        largeFilesIsComputing = true
        largeFilesExpanded = false
        largeFilesRemoval = nil
        // The rows of the previous search are dropped here: until this run
        // publishes its own snapshot, the surface shows the loading state only.
        largeFiles = nil
        let cancellation = CleanerSupport.ScanCancellation()
        largeFilesCancellation = cancellation
        let chosen = thresholds ?? LargeFiles.Thresholds.persisted(in: defaults)
        let ignored = ignoreStore.pathSet()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = LargeFiles.search(home: home, thresholds: chosen,
                                           ignoredPaths: ignored,
                                           cancellation: cancellation) { snapshot in
                DispatchQueue.main.async { [weak self] in
                    self?.publishLargeFiles(snapshot, token: token)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.largeFilesToken == token else { return }
                let liveIgnored = self.ignoreStore.pathSet()
                let filteredCandidates = liveIgnored.isEmpty
                    ? result.candidates
                    : result.candidates.filter { !LargeFiles.isIgnored($0.url, ignoredPaths: liveIgnored, includingDescendants: $0.isPackage) }
                self.largeFiles = LargeFiles.SearchResult(
                    candidates: filteredCandidates,
                    denied: result.denied,
                    cancelled: result.cancelled
                )
                self.largeFilesCancellation = nil
                self.largeFilesIsComputing = false
            }
        }
    }

    /// Stops a search still running and keeps what it found so far, marked as
    /// partial. A cancel that found nothing still publishes an empty partial
    /// result, so the surface can say it was cancelled instead of showing
    /// nothing. A stale callback of the stopped run is dropped by the token
    /// comparison in `publishLargeFiles`. Nothing is marked when no run is
    /// under way: a finished list stays the complete result it was.
    func cancelLargeFiles() {
        let stoppedARun = largeFilesIsComputing
        largeFilesToken = UUID()
        largeFilesCancellation?.cancel()
        largeFilesCancellation = nil
        largeFilesIsComputing = false
        if stoppedARun {
            largeFiles = (largeFiles ?? LargeFiles.SearchResult.empty).markedCancelled()
        }
    }

    /// The only writer of `largeFiles`: a snapshot from a run that is no longer
    /// current never publishes. Internal so the test can hand it a snapshot
    /// built for a run that was already stopped.
    func publishLargeFiles(_ snapshot: LargeFiles.SearchResult, token: UUID) {
        guard largeFilesToken == token else { return }
        let liveIgnored = ignoreStore.pathSet()
        if liveIgnored.isEmpty {
            largeFiles = snapshot
        } else {
            largeFiles = LargeFiles.SearchResult(
                candidates: snapshot.candidates.filter {
                    !LargeFiles.isIgnored($0.url, ignoredPaths: liveIgnored, includingDescendants: $0.isPackage)
                },
                denied: snapshot.denied,
                cancelled: snapshot.cancelled
            )
        }
    }

    /// Drops the list and cancels a search still running.
    private func clearLargeFiles() {
        cancelLargeFiles()
        largeFiles = nil
        largeFilesRemoval = nil
        largeFilesExpanded = false
    }

    /// Moves the confirmed selection to the Trash, one item at a time. Only the
    /// ids given here can move, and only a confirmation moves anything: without
    /// it the call does nothing. Each item is revalidated right before its move
    /// by `LargeFiles.trash`, which also refuses a link or a replaced file, and
    /// `trashRunner` is the only way to the Trash. The Cleaner's own selection,
    /// its pass gate and its scheduler are never touched. While a search still
    /// runs nothing moves: its snapshots may still list items already moved, so
    /// the confirmation is dropped and the user confirms again on the finished list.
    /// Only one batch runs at a time: a confirmation while one is in flight is dropped.
    func trashLargeFiles(ids: Set<String>, confirmed: Bool,
                         reviewedCandidates: [LargeFiles.Candidate]? = nil,
                         home: String = NSHomeDirectory(),
                         thresholds: LargeFiles.Thresholds? = nil,
                         defaults: UserDefaults = .standard,
                         trash: @escaping (URL) throws -> Void = JunkCleaner.trashRunner) {
        guard confirmed, !ids.isEmpty, !largeFilesIsComputing, !largeFilesRemovalInFlight,
              let found = largeFiles else { return }
        let reviewed = reviewedCandidates.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0) }) }
        let chosen = found.candidates.filter { candidate in
            ids.contains(candidate.id) && (reviewed == nil || reviewed?[candidate.id] == candidate)
        }
        guard !chosen.isEmpty else { return }
        let plan = thresholds ?? LargeFiles.Thresholds.persisted(in: defaults)
        let ignoreStore = self.ignoreStore
        largeFilesRemovalInFlight = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let reports = LargeFiles.trash(chosen, confirmed: confirmed, home: home,
                                           thresholds: plan, currentIgnoredPaths: { ignoreStore.pathSet() },
                                           trash: trash)
            let movedBytes = reports.reduce(Int64(0)) { sum, report in
                if case let .movedToTrash(size) = report.outcome {
                    return sum + size
                }
                return sum
            }
            let removedCount = reports.filter { !$0.isFailure }.count
            let failedCount = reports.filter(\.isFailure).count
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.largeFilesRemovalInFlight = false
                // What moved is gone from the list; what stayed is still there
                // to be read with its failure.
                let moved = Set(reports.filter { !$0.isFailure }.map(\.id))
                if let current = self.largeFiles {
                    self.largeFiles = LargeFiles.SearchResult(
                        candidates: current.candidates.filter { !moved.contains($0.id) },
                        denied: current.denied, cancelled: current.cancelled)
                }
                let entry = OperationHistoryEntry(
                    module: .cleaner,
                    title: L10n.shared.s.largeFilesTitle,
                    movedBytes: movedBytes,
                    freedBytes: 0,
                    removedCount: removedCount,
                    failedCount: failedCount,
                    source: "largeFiles"
                )
                self.historyStore.record(entry)
                self.recentHistory = self.historyStore.entries(for: .cleaner)
                // The report does not depend on the search token: the move
                // happened on disk, so the user is told even when a scan or a
                // reset cleared the list meanwhile. It never recreates a list.
                self.largeFilesRemoval = reports
            }
        }
    }

    // MARK: - Local models

    /// Discovers local AI models strictly on demand; never triggered by `scan`
    /// or `CleanerScheduler`.
    func discoverLocalModels(
        home: String = NSHomeDirectory(),
        activeProviders: @escaping () -> Set<LocalModelProvider> = LocalModelCleaner.activeProvidersDetector
    ) {
        guard !localModelsIsComputing, !localModelsRemovalInFlight else { return }
        let token = UUID()
        localModelsToken = token
        localModelsCancellation?.cancel()
        let cancellation = CleanerSupport.ScanCancellation()
        localModelsCancellation = cancellation
        localModelsIsComputing = true
        hasLocalModelDiscovery = false
        localModelsRemovalResult = nil
        localModels = []
        localModelsActiveProviders = []
        localModelsFailedProviders = []

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let discovery = LocalModelCleaner.discover(
                home: home,
                cancellation: cancellation,
                activeProviders: activeProviders
            )
            DispatchQueue.main.async { [weak self] in
                guard let self, self.localModelsToken == token else { return }
                self.localModelsCancellation = nil
                defer { self.localModelsIsComputing = false }
                guard !discovery.cancelled else { return }
                self.localModels = discovery.items
                self.localModelsActiveProviders = discovery.activeProviders
                self.localModelsFailedProviders = discovery.failedProviders
                self.hasLocalModelDiscovery = true
            }
        }
    }

    /// Stops any local model discovery currently in flight.
    func cancelLocalModels() {
        localModelsToken = UUID()
        localModelsCancellation?.cancel()
        localModelsCancellation = nil
        localModelsIsComputing = false
    }

    private func clearLocalModels() {
        cancelLocalModels()
        hasLocalModelDiscovery = false
        localModels = []
        localModelsActiveProviders = []
        localModelsFailedProviders = []
        localModelsRemovalResult = nil
    }

    /// Toggles selection state of one discovered local model item.
    func setLocalModelInclude(_ include: Bool, for id: String) {
        guard let index = localModels.firstIndex(where: { $0.id == id }) else { return }
        guard !include || !localModelsActiveProviders.contains(localModels[index].provider) else { return }
        localModels[index].include = include
    }

    /// Moves confirmed selected local models to the Trash after revalidating
    /// active providers, anti-symlink guards, identities, and blob references.
    func removeSelectedLocalModels(
        confirmed: Bool,
        reviewedItems: [LocalModelItem]? = nil,
        home: String = NSHomeDirectory(),
        activeProviders: @escaping () -> Set<LocalModelProvider> = LocalModelCleaner.activeProvidersDetector,
        trash: @escaping (URL) throws -> Void = JunkCleaner.trashRunner
    ) {
        guard confirmed, !localModelsIsComputing, !localModelsRemovalInFlight else { return }
        let reviewed = reviewedItems.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0) }) }
        let selected = localModels.filter { item in
            item.include && (reviewed == nil || reviewed?[item.id] == item)
        }
        guard !selected.isEmpty else { return }

        localModelsRemovalInFlight = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = LocalModelCleaner.remove(
                selected,
                home: home,
                activeProviders: activeProviders,
                trash: trash
            )
            let movedIDs = Set(result.movedItems.map(\.id)).union(result.partiallyMovedIDs)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.localModelsRemovalInFlight = false
                self.localModels.removeAll { movedIDs.contains($0.id) }
                let activeProviders = result.failedItems.filter { $0.reason == .activeProvider }.map(\.item.provider)
                self.localModelsActiveProviders.formUnion(activeProviders)
                for index in self.localModels.indices where self.localModelsActiveProviders.contains(self.localModels[index].provider) {
                    self.localModels[index].include = false
                }
                let entry = OperationHistoryEntry(
                    module: .cleaner,
                    title: FeatureStrings.cleanerSpaceAndModels(L10n.shared.language).localModelsEntryTitle,
                    movedBytes: result.movedBytes,
                    freedBytes: 0,
                    removedCount: result.movedCount,
                    failedCount: result.failedItems.count,
                    source: "localModels"
                )
                self.historyStore.record(entry)
                self.recentHistory = self.historyStore.entries(for: .cleaner)
                self.localModelsRemovalResult = result
            }
        }
    }

    // MARK: - Scan

    /// `attended: false` is a pass nobody watches: it skips the screenshot
    /// search, which reads the user's own folders and can ask for access.
    func scan(attended: Bool, home: String = NSHomeDirectory()) {
        guard phase != .scanning else { return }
        // A scan is a pass: it starts only when the gate is free or already ours.
        guard gate.acquire(passHolder) else { return }
        let token = UUID()
        scanToken = token
        scanCancellation?.cancel()
        let cancellation = CleanerSupport.ScanCancellation()
        scanCancellation = cancellation
        items = []
        failedItems = []
        skippedBrowsers = []
        browserAccessPending = false
        lastCleanRemovedCount = 0
        clearSpaceInventory()
        clearLargeFiles()
        phase = .scanning
        let includeSystem = home == NSHomeDirectory()
        let screenshots = attended ? Self.screenshotSearch(home: home) : nil
        let conversationDays = Self.codingConversationSearchDays(attended: attended)
        let ignoreStore = self.ignoreStore

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard !cancellation.isCancelled else { return }
            let initialMatcher = IgnoredMatcher(paths: ignoreStore.pathSet())
            let installed = Self.installedBundleIDs(cancellation: cancellation, home: home)
            guard !cancellation.isCancelled else { return }
            let pluginIDs = Self.audioPluginBundleIDs(cancellation: cancellation, home: home)
            let ownership = OwnershipDiscovery(installed: installed.union(pluginIDs))
            let xcodeIsRunning = Self.runningBundleIDs().contains(CleanerPolicy.xcodeBundleID)
            // Caches and logs never consulted the installed set: they offered
            // rebuildable caches of installed apps on purpose. Only the
            // plug-in identifiers join those passes, so a Mac without audio
            // plug-ins scans caches and logs exactly as before.
            let cacheOwnership = CleanerSupport.OwnershipIndex(installed: pluginIDs)
            // A path claimed by the leftover scan must not reappear under
            // caches or logs: one path, one row, one decision.
            var claimed = Set<String>()
            // One browser walk per scan: the cache and the site data items
            // are two views of the same measurement.
            var browserResults: [BrowserJunk.BrowserScanResult]?
            func scanBrowsers() -> [BrowserJunk.BrowserScanResult] {
                BrowserJunk.scanItems(home: home, cancellation: cancellation) {
                    initialMatcher.contains($0, includingDescendants: true)
                }
            }
            let categories: [(CleanerSupport.Category, () -> [Item])] = [
                (.leftovers, {
                    let found = Self.scanLeftovers(ownership: ownership, home: home, includeSystemLibrary: includeSystem, cancellation: cancellation)
                    claimed.formUnion(found.map { $0.url.standardizedFileURL.path })
                    return Self.filterIgnoredItems(found, using: initialMatcher)
                }),
                (.loginItems, {
                    Self.filterIgnoredItems(
                        Self.scanOrphanedLaunchPlists(ownership: ownership, home: home, cancellation: cancellation),
                        using: initialMatcher
                    )
                }),
                (.browserCaches, {
                    let results = scanBrowsers()
                    browserResults = results
                    claimed.formUnion(BrowserJunk.claimedCacheRoots(for: results, home: home))
                    if results.contains(where: { $0.accessPending && !initialMatcher.contains($0.rootURL) }) {
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.scanToken == token else { return }
                            self.browserAccessPending = true
                        }
                    }
                    return results.filter { !$0.accessPending }.compactMap { res in
                        Self.makeBrowserItem(from: res, category: .browserCaches, matcher: initialMatcher)
                    }
                }),
                (.browserSiteData, {
                    let results = browserResults ?? scanBrowsers()
                    return results.filter { !$0.accessPending }.compactMap { res in
                        Self.makeBrowserItem(from: res, category: .browserSiteData, matcher: initialMatcher)
                    }
                }),
                (.caches, { Self.filterIgnoredItems(Self.scanCaches(excluding: claimed, home: home, ownership: cacheOwnership), using: initialMatcher) }),
                (.logs, { Self.filterIgnoredItems(Self.scanLogs(excluding: claimed, home: home, ownership: cacheOwnership), using: initialMatcher) }),
                (.developer, { Self.filterIgnoredItems(Self.scanDeveloperJunk(home: home, xcodeIsRunning: xcodeIsRunning), using: initialMatcher) }),
                (.trash, { Self.scanTrash(home: home, matcher: initialMatcher, cancellation: cancellation) }),
                (.deviceBackups, { Self.filterIgnoredItems(Self.scanDeviceBackups(home: home), using: initialMatcher) }),
                (.packageCaches, { Self.filterIgnoredItems(Self.scanPackageCaches(home: home), using: initialMatcher) }),
            ] + (screenshots.map { search in
                [(.screenshots, { Self.filterIgnoredItems(Self.scanScreenshots(in: search.folders, days: search.days), using: initialMatcher) })]
            } ?? []) + (conversationDays > 0 ? [(.codingConversations, { Self.filterIgnoredItems(Self.scanCodingConversations(olderThanDays: conversationDays, home: home), using: initialMatcher) })] : [])
            for (category, run) in categories {
                guard !cancellation.isCancelled else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.scanToken == token else { return }
                    self.scanningCategory = category
                }
                let found = run()
                guard !cancellation.isCancelled else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.scanToken == token, !cancellation.isCancelled else { return }
                    let liveMatcher = IgnoredMatcher(paths: self.ignoreStore.pathSet())
                    let filtered = Self.filterIgnoredItems(found, using: liveMatcher)
                    self.items.append(contentsOf: filtered)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.scanToken == token, !cancellation.isCancelled else { return }
                self.scanCancellation = nil
                self.scanningCategory = nil
                self.phase = .results
            }
        }
    }

    // MARK: - Space inventory

    /// Measures the "Onde está o espaço" surface: the space map, published
    /// folder by folder while it runs, and the fixed block of known locations.
    /// Only an explicit user request calls this: one run per call, off the main
    /// thread, with no timer and no polling. The current cleanable items keep
    /// their overlap rule, so no byte is counted twice.
    func measureSpaceInventory(home: String = NSHomeDirectory(),
                               applications: String = "/Applications") {
        guard !spaceInventoryIsComputing else { return }
        let token = UUID()
        spaceInventoryToken = token
        spaceInventoryIsComputing = true
        let cancellation = CleanerSupport.ScanCancellation()
        spaceInventoryCancellation = cancellation
        let claimedItems = items
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let map = SpaceInventory.map(home: home, applications: applications,
                                         cancellation: cancellation) { snapshot in
                DispatchQueue.main.async { [weak self] in
                    self?.publishSpaceMap(snapshot, token: token)
                }
            }
            DispatchQueue.main.async { [weak self] in
                self?.publishSpaceMap(map, token: token)
            }
            let rows = SpaceInventory.rows(home: home, excluding: claimedItems,
                                           cancellation: cancellation)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.spaceInventoryToken == token else { return }
                self.spaceInventory = rows
                self.spaceInventoryIsComputing = false
            }
        }
    }

    // MARK: - Clean

    /// `escalate: false` leaves whatever the Trash move refused in place
    /// instead of handing it to Finder, which is an administrator password
    /// prompt. No default: each caller says whether someone is there to answer.
    func cleanSelected(escalate: Bool, reviewedIDs: Set<UUID>? = nil) {
        // Only a reviewed result starts a pass. A call while one is in flight
        // (phase .cleaning) or from any other phase changes nothing. The check,
        // the selection and the transition run in one critical section, so
        // overlapping calls cannot both start a pass. The pass itself runs
        // below, after the lock is released.
        let started: (chosen: [Item], token: UUID, cancellation: CleanerSupport.ScanCancellation)? = phaseLock.withLock {
            guard phase == .results else { return nil }
            let selected = items.filter { $0.include && (reviewedIDs?.contains($0.id) ?? true) }
            guard !selected.isEmpty else { return nil }
            // The gate is taken in the same critical section as the move to
            // .cleaning, so a pass the other kind holds does not start.
            guard gate.acquire(passHolder) else { return nil }
            let token = UUID()
            let cancellation = CleanerSupport.ScanCancellation()
            cleanToken = token
            cleanCancellation = cancellation
            phase = .cleaning
            return (selected, token, cancellation)
        }
        guard let started else { return }
        let chosen = started.chosen
        let token = started.token
        let cancellation = started.cancellation
        let ignoreStore = self.ignoreStore

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            let initialMatcher = IgnoredMatcher(paths: ignoreStore.pathSet())
            let unignoredChosen = Self.filterIgnoredItems(chosen, using: initialMatcher)
            // One installed-apps oracle for the whole pass, and only when the
            // selection can ask for it: building it walks the application
            // folders, and `mayRemove` reads it under `.leftovers` alone, so a
            // clean without leftover rows must not pay for the walk. Nothing
            // can install an app mid-clean that this pass would have to
            // respect. `stubborn` is a subset of `unignoredChosen`, so the second
            // and third passes are covered by the same test.
            let hasLeftovers = unignoredChosen.contains { $0.category == .leftovers }
            let installed = hasLeftovers ? Self.installedBundleIDs() : []
            let ownership = hasLeftovers ? CleanerSupport.OwnershipIndex(installed: installed) : nil
            var outcomes: [CleanerSupport.RemovalOutcome] = []
            // Each stubborn item keeps the reason it failed its first move,
            // so the reason survives into `failedItems` if it stays behind.
            var stubborn: [(item: Item, reason: String)] = []
            var failures: [FailedItem] = []

            let running = Self.runningBundleIDs()
            var skippedBrowserNames: [String] = []
            var skippedBrowserKeys: Set<String> = []

            for item in unignoredChosen where item.category == .browserCaches || item.category == .browserSiteData {
                guard let key = item.browserKey, !skippedBrowserKeys.contains(key) else { continue }
                if let def = BrowserJunk.definitions.first(where: { $0.id == key }) {
                    let isRunning = def.bundleIDs.contains { running.contains($0) }
                    if isRunning {
                        skippedBrowserKeys.insert(key)
                        let name = item.browserName ?? def.displayName
                        if !skippedBrowserNames.contains(name) {
                            skippedBrowserNames.append(name)
                        }
                    }
                }
            }

            let activeChosen = unignoredChosen.filter { item in
                if (item.category == .browserCaches || item.category == .browserSiteData),
                   let key = item.browserKey,
                   skippedBrowserKeys.contains(key) {
                    return false
                }
                return true
            }

            // Emptying the Trash MUST come first: the row means the Trash as
            // it was scanned. Running it after the moves would silently wipe
            // the very items this clean just made recoverable, which reads
            // as "nothing ever went to the Trash".
            if let trashRow = activeChosen.first(where: { $0.category == .trash }) {
                let trashMatcher = IgnoredMatcher(paths: ignoreStore.pathSet())
                if !trashMatcher.contains(trashRow.url) {
                    let trashOutcomes = Self.emptyTrash(at: trashRow.url, scanned: trashRow.trashEntries,
                                                        isCancelled: { cancellation.isCancelled },
                                                        shouldKeep: { url in
                        IgnoredMatcher(paths: ignoreStore.pathSet()).contains(url, includingDescendants: true)
                    })
                    outcomes += trashOutcomes
                    // The Trash row has no item of its own, so its failures are
                    // recorded against the row once.
                    if trashOutcomes.contains(.failed) {
                        failures.append(FailedItem(url: trashRow.url, category: .trash,
                                                   reason: "some Trash entries could not be removed",
                                                   failureReason: .trashEntriesFailed))
                    }
                }
            }

            for item in activeChosen where item.category != .trash {
                // An abort stops before the next item.
                guard !cancellation.isCancelled else { return }
                // Second line of defense: skip ignored items without removing.
                let liveMatcher = IgnoredMatcher(paths: ignoreStore.pathSet())
                if liveMatcher.containsItemRoot(item) {
                    continue
                }
                if let companion = item.companion, liveMatcher.contains(companion, includingDescendants: true) {
                    continue
                }
                if item.category == .browserCaches || item.category == .browserSiteData {
                    let filteredItem: Item
                    if !item.browserTargets.isEmpty {
                        let allowedTargets = item.browserTargets.filter { !liveMatcher.contains($0.url, includingDescendants: true) }
                        guard !allowedTargets.isEmpty else { continue }
                        filteredItem = allowedTargets.count == item.browserTargets.count
                            ? item
                            : item.withTargets(browser: allowedTargets)
                    } else {
                        filteredItem = item
                    }
                    guard Self.mayRemove(filteredItem, ownership: ownership) else {
                        outcomes.append(.failed)
                        failures.append(FailedItem(url: filteredItem.url, category: filteredItem.category,
                                                   reason: "refused by the safety guard",
                                                   failureReason: .safetyGuardRefused))
                        continue
                    }
                    let browserOutcomes = Self.trashBrowserTargets(
                        filteredItem,
                        trash: Self.trashRunner,
                        shouldKeep: {
                            cancellation.isCancelled
                                || IgnoredMatcher(paths: ignoreStore.pathSet()).contains($0, includingDescendants: true)
                        }
                    )
                    outcomes += browserOutcomes
                    if browserOutcomes.contains(.failed) {
                        failures.append(FailedItem(url: filteredItem.url, category: filteredItem.category,
                                                   reason: "not fully moved to the Trash",
                                                   failureReason: .trashIncomplete))
                    }
                    continue
                }
                if item.category == .codingConversations {
                    // A refusal by the safety guard is reported as a refusal;
                    // only a move that started and failed is "not fully moved".
                    guard Self.mayRemove(item, ownership: ownership) else {
                        outcomes.append(.failed)
                        failures.append(FailedItem(url: item.url, category: item.category,
                                                   reason: "refused by the safety guard",
                                                   failureReason: .safetyGuardRefused))
                        continue
                    }
                    let conversation = Self.trashConversation(item)
                    outcomes += conversation
                    if conversation.contains(.failed) {
                        failures.append(FailedItem(url: item.url, category: item.category,
                                                   reason: "not fully moved to the Trash",
                                                   failureReason: .trashIncomplete))
                    }
                    continue
                }
                guard Self.mayRemove(item, ownership: ownership) else {
                    outcomes.append(.failed)
                    failures.append(FailedItem(url: item.url, category: item.category,
                                               reason: "refused by the safety guard",
                                               failureReason: .safetyGuardRefused))
                    continue
                }
                if item.category == .loginItems {
                    // Retire the job first so nothing keeps running from a
                    // plist that is about to leave; then the regular move.
                    Self.bootoutUserAgent(item.url)
                    guard Self.mayRemove(item, ownership: ownership) else {
                        outcomes.append(.failed)
                        failures.append(FailedItem(url: item.url, category: item.category,
                                                   reason: "refused by the safety guard",
                                                   failureReason: .safetyGuardRefused))
                        continue
                    }
                }
                do {
                    try fm.trashItem(at: item.url, resultingItemURL: nil)
                    outcomes.append(.movedToTrash(size: item.size))
                } catch {
                    stubborn.append((item, "could not be moved to the Trash: \(error.localizedDescription)"))
                }
            }

            // Root owned files (system LaunchDaemons and friends) go through
            // Finder, which shows the standard administrator prompt and moves
            // them to the Trash exactly like a drag would. One batch, one
            // prompt; a cancel leaves them in place and they count as failed.
            if !escalate {
                // Unattended pass: nobody can answer the prompt, so they
                // stay put and count as failed.
                outcomes += Array(repeating: CleanerSupport.RemovalOutcome.failed, count: stubborn.count)
                failures += stubborn.map {
                    FailedItem(url: $0.item.url, category: $0.item.category,
                               reason: $0.reason, failureReason: .moveToTrashFailed)
                }
            } else if !stubborn.isEmpty {
                // An aborted pass never starts the administrator step.
                guard !cancellation.isCancelled else { return }
                let escalateMatcher = IgnoredMatcher(paths: ignoreStore.pathSet())
                let nonIgnoredStubborn = stubborn.filter { !escalateMatcher.containsItemRoot($0.item) }
                let stillSafe = nonIgnoredStubborn.filter { Self.mayRemove($0.item, ownership: ownership) }
                let refused = nonIgnoredStubborn.filter { entry in
                    !stillSafe.contains(where: { $0.item.id == entry.item.id })
                }
                outcomes += Array(repeating: CleanerSupport.RemovalOutcome.failed, count: refused.count)
                failures += refused.map {
                    FailedItem(url: $0.item.url, category: $0.item.category,
                               reason: "refused by the safety guard",
                               failureReason: .safetyGuardRefused)
                }
                Self.trashViaFinder(stillSafe.map(\.item.url))
                for entry in stillSafe {
                    if UninstallerSupport.isConfirmedAbsent(at: entry.item.url) {
                        outcomes.append(.movedToTrash(size: entry.item.size))
                    } else {
                        outcomes.append(.failed)
                        failures.append(FailedItem(url: entry.item.url, category: entry.item.category,
                                                   reason: "not removed by Finder",
                                                   failureReason: .finderNotRemoved))
                    }
                }
            }

            let totals = CleanerSupport.removalTotals(outcomes)
            let removedCount = outcomes.reduce(0) { count, outcome in
                if case .failed = outcome { return count }
                return count + 1
            }
            let unremoved = failures
            DispatchQueue.main.async { [weak self] in
                // The token decides, not the phase: a clean that an abort ended
                // must not land on a newer clean of this same instance.
                guard let self, self.cleanToken == token, self.phase == .cleaning else { return }
                self.skippedBrowsers = skippedBrowserNames
                self.cleanCancellation = nil
                self.failedItems = unremoved
                self.items = []
                self.lastCleanRemovedCount = removedCount
                self.gate.release(self.passHolder)
                if self.passHolder == .manual {
                    let entry = OperationHistoryEntry(
                        module: .cleaner,
                        title: L10n.shared.s.cleanerName,
                        movedBytes: totals.movedToTrash,
                        freedBytes: totals.freedPermanently,
                        removedCount: removedCount,
                        failedCount: totals.failed,
                        source: "manual"
                    )
                    self.historyStore.record(entry)
                    self.recentHistory = self.historyStore.entries(for: .cleaner)
                }
                self.phase = .done(movedToTrash: totals.movedToTrash,
                                   freedPermanently: totals.freedPermanently,
                                   failed: totals.failed)
            }
        }
    }

    /// Exact match guard against ever removing a critical root, even if a
    /// scanner bug produced one. Items are already scoped by construction;
    /// this is the last line of defense.
    static func mayRemove(_ item: Item, ownership: CleanerSupport.OwnershipIndex? = nil) -> Bool {
        let url = item.url
        let path = url.standardizedFileURL.path
        let home = NSHomeDirectory()
        let critical: Set<String> = [
            "/", "/Applications", "/Library", "/System", "/Users", "/usr",
            "/bin", "/sbin", "/etc", "/var", "/private", "/opt",
            home, home + "/Library", home + "/Documents", home + "/Desktop",
            home + "/Downloads", home + "/Pictures", home + "/Music", home + "/Movies",
        ]
        guard !critical.contains(path),
              !url.lastPathComponent.lowercased().hasSuffix(".localized"),
              let expectedIdentity = item.fileIdentity,
              UninstallerSupport.fileIdentity(at: url) == expectedIdentity,
              !UninstallerSupport.isSymbolicLink(url),
              url.resolvingSymlinksInPath().standardizedFileURL.path == path else { return false }

        switch item.category {
        case .leftovers:
            guard isDirectLeftoverRootChild(url),
                  CleanerSupport.bundleIDCandidate(fromEntryName: item.detail) != nil,
                  !CleanerSupport.isProtectedBundleID(item.detail),
                  !hasLivingOwner(item.detail, ownership: ownership) else { return false }

        case .caches:
            let cachesRoot = URL(fileURLWithPath: home + "/Library/Caches", isDirectory: true)
            let isDirect = CleanerSupport.isDirectChild(url, of: cachesRoot)
            // A vendor folder holding a claimed browser root is offered as its
            // children; only a direct child of a registered vendor is allowed
            // one level below Caches.
            let isVendorChild = BrowserJunk.vendorCacheRoots(home: home).contains { vendorPath in
                CleanerSupport.isDirectChild(url, of: URL(fileURLWithPath: vendorPath, isDirectory: true))
            }
            guard (isDirect || isVendorChild),
                  !CleanerPolicy.isExcludedCacheEntry(url.lastPathComponent) else { return false }

        case .logs:
            let logsRoot = URL(fileURLWithPath: home + "/Library/Logs", isDirectory: true)
            let isDirectLogChild = CleanerSupport.isDirectChild(url, of: logsRoot)
            let isDiagnosticReports = path == (home + "/Library/Logs/DiagnosticReports")
            guard (isDirectLogChild || isDiagnosticReports),
                  !CleanerPolicy.isExcludedCacheEntry(url.lastPathComponent) else { return false }

        case .developer:
            let allowedDevPaths = Set(CleanerPolicy.developerJunkPaths.map { home + $0 })
            guard allowedDevPaths.contains(path) else { return false }

        case .deviceBackups:
            let backupRoot = URL(fileURLWithPath: home + "/Library/Application Support/MobileSync/Backup", isDirectory: true)
            guard CleanerSupport.isDirectChild(url, of: backupRoot) else { return false }

        case .loginItems:
            let allowedRoots = [home + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"]
            let isUnderAllowedRoot = allowedRoots.contains { root in
                CleanerSupport.isDirectChild(url, of: URL(fileURLWithPath: root, isDirectory: true))
            }
            guard isUnderAllowedRoot, url.pathExtension.lowercased() == "plist" else { return false }

        case .packageCaches:
            guard CleanerPolicy.isPackageCacheRemovalAllowed(url, home: home) else { return false }

        case .codingConversations:
            guard CleanerPolicy.isCodingConversationRemovalAllowed(
                url, companion: item.companion, projectsRoot: home + "/.claude/projects",
                transcriptIdentity: item.fileIdentity, companionIdentity: item.companionIdentity)
            else { return false }

        case .screenshots:
            guard isScreenshotFolderChild(url),
                  CleanerSupport.isValidScreenshotExtension(url.pathExtension),
                  isScreenCapture(url) else { return false }

        case .browserCaches, .browserSiteData:
            guard let key = item.browserKey,
                  let def = BrowserJunk.definitions.first(where: { $0.id == key }),
                  !item.browserTargets.isEmpty else { return false }

            var effectiveHome = home
            for subpath in def.profileRootSubpaths {
                if let range = path.range(of: "/" + subpath) {
                    effectiveHome = String(path[..<range.lowerBound])
                    break
                }
            }
            let homeURL = URL(fileURLWithPath: effectiveHome)

            for target in item.browserTargets {
                let targetURL = target.url
                let targetPath = targetURL.standardizedFileURL.path
                guard !critical.contains(targetPath),
                      targetURL != url,
                      !path.hasPrefix(targetPath + "/"),
                      BrowserJunk.isSubpathAllowed(targetURL, for: def, under: homeURL),
                      !UninstallerSupport.isSymbolicLink(targetURL),
                      targetURL.resolvingSymlinksInPath().standardizedFileURL.path == targetPath,
                      let expectedID = target.identity,
                      UninstallerSupport.fileIdentity(at: targetURL) == expectedID else {
                    return false
                }
            }
            return true

        case .trash:
            // Emptying Trash is only executed via emptyTrash(); individual trashing is forbidden.
            return false
        }

        // Depth guard: anything this shallow is a root of some kind, never junk.
        return url.pathComponents.count >= 4
    }

    /// Moves each validated browser target to the Trash using the provided closure.
    static func trashBrowserTargets(_ item: Item,
                                    trash: (URL) throws -> Void = JunkCleaner.trashRunner,
                                    shouldKeep: (URL) -> Bool = { _ in false }) -> [CleanerSupport.RemovalOutcome] {
        guard mayRemove(item) else { return [.failed] }
        let fm = FileManager.default
        var outcomes: [CleanerSupport.RemovalOutcome] = []

        for target in item.browserTargets {
            let targetURL = target.url
            guard !shouldKeep(targetURL), fm.fileExists(atPath: targetURL.path) else {
                continue
            }
            let size = directorySize(of: targetURL, fm: fm)
            guard !shouldKeep(targetURL) else { continue }
            guard let expected = target.identity,
                  let physical = UninstallerSupport.physicalRemovalURL(targetURL),
                  UninstallerSupport.resolvedExistingPath(physical.path) == physical.path,
                  UninstallerSupport.fileIdentity(at: targetURL) == expected else {
                outcomes.append(.failed)
                continue
            }
            do {
                try trash(targetURL)
                outcomes.append(.movedToTrash(size: size))
            } catch {
                outcomes.append(.failed)
            }
        }
        return outcomes
    }

    /// A conversation leaves as a pair: its folder first, then its transcript.
    /// Each part is counted at the size it had when it moved, so a pair that
    /// only half moved reports exactly that half. Nothing is deleted in place.
    private static func trashConversation(_ item: Item) -> [CleanerSupport.RemovalOutcome] {
        guard mayRemove(item) else { return [.failed] }
        let fm = FileManager.default
        var outcomes: [CleanerSupport.RemovalOutcome] = []
        var trashedFolder: (original: URL, inTrash: URL)?
        if let folder = item.companion {
            let folderSize = directorySize(of: folder, fm: fm)
            var resulting: NSURL?
            do {
                try fm.trashItem(at: folder, resultingItemURL: &resulting)
            } catch {
                return [.failed]
            }
            outcomes.append(.movedToTrash(size: folderSize))
            if let inTrash = resulting as URL? {
                trashedFolder = (folder, inTrash)
            }
        }
        let transcriptSize = fileSize(item.url)
        do {
            try fm.trashItem(at: item.url, resultingItemURL: nil)
            outcomes.append(.movedToTrash(size: transcriptSize))
        } catch {
            // The pair moves together (DEC-020): a transcript that stays puts its
            // folder back, so the conversation is whole on disk, not half in the
            // Trash. Only a folder that cannot come back is reported as moved.
            if let trashedFolder,
               (try? fm.moveItem(at: trashedFolder.inTrash, to: trashedFolder.original)) != nil {
                return [.failed]
            }
            outcomes.append(.failed)
        }
        return outcomes
    }

    private static func trashViaFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard AppleScriptRunner.consentToAutomate(bundleID: "com.apple.finder") else { return }
        let targets = urls
            .map { "set end of targets to POSIX file \(AppleScriptRunner.literal($0.path))" }
            .joined(separator: "\n")
        let source = """
        set targets to {}
        \(targets)
        tell application "Finder" to delete targets
        """
        // The administrator prompt can wait for the user, so the limit is 120 seconds.
        // An expired call leaves the result unknown, which is why callers verify with isConfirmedAbsent.
        _ = AppleScriptRunner.run(source, timeout: 120)
    }

    /// Emptying the Trash is the one permanent action here, clearly labeled
    /// in the interface. It removes only the entries of the Trash folder that
    /// the scan counted and that still carry the identity the scan saw,
    /// through FileManager; whatever arrived later stays. The system-wide
    /// command is not used, because it covers the Trash of every mounted
    /// volume, not only this folder. `isCancelled` is read before each entry,
    /// so an abort stops the removal early.
    static func emptyTrash(
        at trash: URL = URL(fileURLWithPath: NSHomeDirectory() + "/.Trash", isDirectory: true),
        scanned: [TrashEntry],
        isCancelled: () -> Bool = { false },
        shouldKeep: (URL) -> Bool = { _ in false }
    ) -> [CleanerSupport.RemovalOutcome] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: trash.path) else { return [] }
        // Neither the Trash nor its ancestors may redirect permanent removal.
        guard let physicalTrash = UninstallerSupport.physicalRemovalURL(trash),
              UninstallerSupport.resolvedExistingPath(physicalTrash.path) == physicalTrash.path else { return [.failed] }
        var outcomes: [CleanerSupport.RemovalOutcome] = []
        for scannedEntry in scanned {
            guard !isCancelled() else { break }
            let entry = trash.appendingPathComponent(scannedEntry.name)
            guard UninstallerSupport.resolvedExistingPath(physicalTrash.path) == physicalTrash.path else {
                outcomes.append(.failed)
                break
            }
            guard !shouldKeep(entry) else { continue }
            // Gone since the scan, or replaced by a newer entry of the same
            // name: not what the user reviewed, so it is left alone.
            guard let identity = scannedEntry.identity,
                  UninstallerSupport.fileIdentity(at: entry) == identity else { continue }
            // Measured before removal, so only bytes that are actually gone count.
            let size = directorySize(of: entry, fm: fm)
            guard !shouldKeep(entry), UninstallerSupport.fileIdentity(at: entry) == identity else { continue }
            do {
                try fm.removeItem(at: entry)
                outcomes.append(.removedPermanently(size: size))
            } catch {
                outcomes.append(.failed)
            }
        }
        return outcomes
    }

    /// Unloads a user launch agent before its plist is trashed, so the job
    /// does not keep running until logout. Best effort: a plist that was
    /// never loaded simply makes launchctl exit nonzero, which is fine.
    /// Only the GUI domain of the current user is addressed, never `system/`.
    /// LaunchDaemons plists need root and never reach launchctl from here.
    static func bootoutUserAgent(
        _ plistURL: URL,
        home: String = NSHomeDirectory(),
        agentRoots: [String]? = nil,
        uid: uid_t = getuid()
    ) {
        let roots = agentRoots ?? launchAgentRoots(home: home)
        guard let plist = NSDictionary(contentsOf: plistURL) as? [String: Any],
              let arguments = bootoutArguments(plistPath: plistURL.path,
                                               label: plist["Label"] as? String,
                                               uid: uid, agentRoots: roots) else { return }
        // A plist that was never loaded makes launchctl complain; that is
        // expected and not worth a line in anyone's console, and the bounded
        // executor keeps a wedged launchctl from holding the thread forever.
        launchctlRunner(arguments)
    }

    /// The folders whose launch agent plists may be retired: the user's own
    /// and the machine-wide one. Both are reached through the GUI domain of
    /// the current user, which needs no root.
    static func launchAgentRoots(home: String = NSHomeDirectory()) -> [String] {
        [home + "/Library/LaunchAgents/", "/Library/LaunchAgents/"]
    }

    /// The launchctl arguments that retire a plist's job, or nil when the
    /// plist is not a direct child of one of `agentRoots` or its label is not
    /// a safe single component. Pure: it reads nothing and runs nothing.
    static func bootoutArguments(
        plistPath: String,
        label: String?,
        uid: uid_t,
        agentRoots: [String]
    ) -> [String]? {
        let isDirectChild = agentRoots.contains { root in
            guard root.hasSuffix("/"), plistPath.hasPrefix(root) else { return false }
            let name = plistPath.dropFirst(root.count)
            return !name.isEmpty && !name.contains("/")
        }
        guard isDirectChild, let label, !label.isEmpty,
              !label.contains("/"), !label.contains("..") else { return nil }
        return ["bootout", "gui/\(uid)/\(label)"]
    }

    /// Runs one launchctl call. Production uses the bounded executor; tests
    /// swap in a recorder so that no real launchctl is ever reached.
    static var launchctlRunner: ([String]) -> Void = { arguments in
        _ = Shell.run("/bin/launchctl", arguments, timeout: 5)
    }

    // MARK: - Installed apps oracle

    /// Every bundle identifier that must be treated as
    /// alive: apps found in the application folders (three levels deep,
    /// covering subfolders and suites), everything currently running, and
    /// login item helpers nested inside those apps.
    private static func installedBundleIDs(cancellation: CleanerSupport.ScanCancellation? = nil,
                                           home: String = NSHomeDirectory()) -> Set<String> {
        var ids = Set<String>()
        let fm = FileManager.default
        var roots = [home + "/Applications"]
        if home == NSHomeDirectory() { roots += ["/Applications", "/System/Applications"] }

        func remember(app url: URL) {
            if let id = Bundle(url: url)?.bundleIdentifier {
                ids.insert(id.lowercased())
            }
        }

        func collect(at url: URL, depth: Int) {
            guard depth > 0, cancellation?.isCancelled != true else { return }
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
            guard let entries = try? fm.contentsOfDirectory(at: url,
                                                            includingPropertiesForKeys: Array(keys),
                                                            options: [.skipsHiddenFiles]) else { return }
            for entry in entries {
                guard cancellation?.isCancelled != true else { return }
                let values = try? entry.resourceValues(forKeys: keys)
                guard values?.isSymbolicLink != true, values?.isDirectory == true else { continue }
                guard cancellation?.isCancelled != true else { return }
                if entry.pathExtension.caseInsensitiveCompare("app") == .orderedSame {
                    remember(app: entry)
                    collect(at: entry.appendingPathComponent("Contents/Library/LoginItems"), depth: 1)
                } else {
                    collect(at: entry, depth: depth - 1)
                }
            }
        }

        for root in roots {
            guard cancellation?.isCancelled != true else { return [] }
            collect(at: URL(fileURLWithPath: root), depth: 3)
        }
        guard cancellation?.isCancelled != true else { return [] }
        for app in NSWorkspace.shared.runningApplications {
            guard cancellation?.isCancelled != true else { return [] }
            if let id = app.bundleIdentifier { ids.insert(id.lowercased()) }
            if let url = app.bundleURL { remember(app: url) }
        }
        return ids
    }

    /// Bundle identifiers of the audio plug-ins installed on this Mac: the
    /// bundles under the Audio Plug-Ins folders, read from their Info.plist.
    /// A plug-in ships with its host, so its identifier is a living owner for
    /// the cache, log, leftover and launch plist passes. A folder that is
    /// missing or cannot be read contributes nothing, never an error.
    private static func audioPluginBundleIDs(cancellation: CleanerSupport.ScanCancellation? = nil,
                                             home: String = NSHomeDirectory()) -> Set<String> {
        var ids = Set<String>()
        let roots = [home + "/Library/Audio/Plug-Ins", "/Library/Audio/Plug-Ins"]
        let fm = FileManager.default
        // HAL drivers (virtual and aggregate devices) live under HAL as
        // .driver bundles beside the instrument and effect formats.
        let bundleExtensions: Set<String> = ["component", "vst", "vst3", "clap", "dpm", "aaxplugin", "driver"]

        func collectBundles(at url: URL, depth: Int) {
            guard depth >= 0, cancellation?.isCancelled != true else { return }
            guard let entries = try? fm.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [],
                options: [.skipsHiddenFiles]) else { return }
            for entry in entries {
                guard cancellation?.isCancelled != true else { return }
                if bundleExtensions.contains(entry.pathExtension.lowercased()) {
                    if let identifier = Bundle(url: entry)?.bundleIdentifier, !identifier.isEmpty {
                        ids.insert(identifier.lowercased())
                    }
                } else {
                    collectBundles(at: entry, depth: depth - 1)
                }
            }
        }

        for root in roots {
            guard cancellation?.isCancelled != true else { return [] }
            collectBundles(at: URL(fileURLWithPath: root, isDirectory: true), depth: 2)
        }
        return ids
    }

    /// The final say on whether a candidate identifier has a living owner:
    /// the collected set (family match), the vendor namespace rule (suites
    /// and updaters share a namespace with sibling identifiers), and Launch
    /// Services, which knows apps registered anywhere on disk.
    final class OwnershipDiscovery {
        let index: CleanerSupport.OwnershipIndex
        private var registrations: [String: Bool] = [:]

        init(installed: Set<String>) {
            index = CleanerSupport.OwnershipIndex(installed: installed)
        }

        func hasLivingOwner(_ candidate: String, isRegistered: (String) -> Bool) -> Bool {
            JunkCleaner.hasLivingOwner(candidate, ownership: index) { candidate in
                if let registered = registrations[candidate] { return registered }
                let registered = isRegistered(candidate)
                registrations[candidate] = registered
                return registered
            }
        }
    }

    private static func hasLivingOwner(
        _ candidate: String,
        ownership: CleanerSupport.OwnershipIndex?,
        isRegistered: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    ) -> Bool {
        ownership?.isOwned(candidate) == true || ownership?.sharesVendorNamespace(candidate) == true || isRegistered(candidate)
    }

    // MARK: - Category scanners

    /// Library locations where uninstalled apps leave data behind. Only direct
    /// children are eligible. Group containers qualify when removing the
    /// wrapper leaves a bundle identifier. Mobile Documents is not in this
    /// list: only the user library is scanned, and only its direct children.
    /// A selected app's Uninstaller can prove deeper ownership; the general
    /// Cleaner cannot safely infer it.
    private static let leftoverRoots: [(path: String, usesContainerMetadata: Bool)] = [
        ("Application Support", false),
        ("Caches", false),
        ("Preferences", false),
        ("Preferences/ByHost", false),
        ("Saved Application State", false),
        ("HTTPStorages", false),
        ("WebKit", false),
        ("Logs", false),
        ("Containers", true),
        ("Group Containers", true),
        ("Cookies", false),
        ("PreferencePanes", false),
        ("Internet Plug-Ins", false),
        ("Services", false),
        ("QuickLook", false),
        ("Spotlight", false),
        ("Input Methods", false),
        ("Screen Savers", false),
        ("ColorPickers", false),
        ("Widgets", false),
        ("Address Book Plug-Ins", false),
        ("Contextual Menu Items", false),
        ("Safari/Extensions", false),
        ("Automator", false),
        ("CoreImage", false),
        ("Dictionaries", false),
        ("Components", false),
        ("Audio/Plug-Ins", false),
    ]

    private static func isDirectLeftoverRootChild(_ url: URL) -> Bool {
        let home = NSHomeDirectory()
        let underKnownRoot = [home + "/Library", "/Library"].contains { library in
            leftoverRoots.contains { root in
                CleanerSupport.isDirectChild(
                    url,
                    of: URL(fileURLWithPath: library + "/" + root.path, isDirectory: true)
                )
            }
        }
        if underKnownRoot { return true }
        return CleanerSupport.isDirectChild(
            url,
            of: URL(fileURLWithPath: home + "/Library/Mobile Documents", isDirectory: true)
        )
    }

    /// Direct children of the known Library roots, plus direct children of
    /// `~/Library/Mobile Documents`. Nothing below a child is a candidate.
    /// `includeSystemLibrary` and `isRegistered` exist so a test can point at
    /// a scratch home without reading this Mac's registrations.
    static func scanLeftovers(
        installed: Set<String>,
        home: String = NSHomeDirectory(),
        includeSystemLibrary: Bool = true,
        cancellation: CleanerSupport.ScanCancellation? = nil,
        isRegistered: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    ) -> [Item] {
        scanLeftovers(ownership: OwnershipDiscovery(
                          installed: installed.union(audioPluginBundleIDs(cancellation: cancellation, home: home))),
                      home: home,
                      includeSystemLibrary: includeSystemLibrary, cancellation: cancellation,
                      isRegistered: isRegistered)
    }

    private static func scanLeftovers(
        ownership: OwnershipDiscovery,
        home: String = NSHomeDirectory(),
        includeSystemLibrary: Bool = true,
        cancellation: CleanerSupport.ScanCancellation? = nil,
        isRegistered: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    ) -> [Item] {
        let fm = FileManager.default
        var libraries = [home + "/Library"]
        if includeSystemLibrary {
            libraries.append("/Library")
        }
        var found: [Item] = []
        for library in libraries {
            for root in leftoverRoots {
                guard cancellation?.isCancelled != true else { return [] }
                let dir = library + "/" + root.path
                appendLeftovers(in: dir,
                                usesContainerMetadata: root.usesContainerMetadata,
                                ownership: ownership,
                                isRegistered: isRegistered,
                                cancellation: cancellation,
                                fm: fm,
                                into: &found)
            }
        }
        guard cancellation?.isCancelled != true else { return [] }
        appendLeftovers(in: home + "/Library/Mobile Documents",
                        usesContainerMetadata: false,
                        ownership: ownership,
                        isRegistered: isRegistered,
                        cancellation: cancellation,
                        fm: fm,
                        into: &found,
                        ownerFrom: { entry, _ in
                            CleanerSupport.iCloudContainerOwner(fromEntryName: entry)
                        })
        guard cancellation?.isCancelled != true else { return [] }
        return sorted(found)
    }

    private static func appendLeftovers(in dir: String,
                                        usesContainerMetadata: Bool,
                                        ownership: OwnershipDiscovery,
                                        isRegistered: (String) -> Bool,
                                        cancellation: CleanerSupport.ScanCancellation?,
                                        fm: FileManager,
                                        into found: inout [Item],
                                        ownerFrom: ((String, URL) -> String?)? = nil) {
        guard cancellation?.isCancelled != true else { return }
        let root = URL(fileURLWithPath: dir, isDirectory: true)
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey]
        guard let entries = try? fm.contentsOfDirectory(at: root,
                                                        includingPropertiesForKeys: Array(keys),
                                                        options: []) else { return }
        for url in entries {
            guard cancellation?.isCancelled != true else { return }
            let entry = url.lastPathComponent
            guard !entry.hasPrefix(".") else { continue }
            let values = try? url.resourceValues(forKeys: keys)
            guard values?.isSymbolicLink != true else { continue }
            guard cancellation?.isCancelled != true else { return }
            // A custom reader that declines a name must not fall through to the
            // Library parser. Mobile Documents only accepts its own name forms.
            let owner: String?
            if let ownerFrom {
                owner = ownerFrom(entry, url)
            } else {
                owner = leftoverOwner(entry: entry, url: url,
                                      usesContainerMetadata: usesContainerMetadata)
            }
            guard cancellation?.isCancelled != true else { return }
            if let owner {
                if CleanerSupport.isProtectedBundleID(owner)
                    || ownership.hasLivingOwner(owner, isRegistered: isRegistered) {
                    continue
                }
                guard cancellation?.isCancelled != true else { return }
                let size = directorySize(of: url, fm: fm, cancellation: cancellation)
                guard cancellation?.isCancelled != true else { return }
                found.append(Item(url: url, category: .leftovers,
                                  size: size,
                                  detail: owner,
                                  recommended: CleanerPolicy.precheckLeftovers))
            }
        }
    }

    private static func leftoverOwner(entry: String,
                                      url: URL,
                                      usesContainerMetadata: Bool) -> String? {
        // Finder uses this suffix for display names, not application ownership.
        guard !entry.lowercased().hasSuffix(".localized") else { return nil }
        if usesContainerMetadata, let owner = containerOwner(at: url) {
            return owner
        }
        return CleanerSupport.leftoverOwnerIdentifier(fromEntryName: entry)
    }

    /// The owning bundle identifier of a container folder, from the metadata
    /// the container manager writes inside it. A shared-container wrapper in
    /// that identifier is removed; what remains still has to be a bundle
    /// identifier.
    private static func containerOwner(at url: URL) -> String? {
        let metadata = url.appendingPathComponent(".com.apple.containermanagerd.metadata.plist")
        guard let dict = NSDictionary(contentsOf: metadata),
              let owner = dict["MCMMetadataIdentifier"] as? String else { return nil }
        return CleanerSupport.leftoverOwnerIdentifier(fromEntryName: owner)
    }

    /// Launch agents and daemons whose every referenced executable is gone
    /// and whose label has no living owner: the classic ghost that keeps a
    /// deleted app listed under Login Items and Extensions.
    private static func scanOrphanedLaunchPlists(ownership: OwnershipDiscovery, home: String,
                                                  cancellation: CleanerSupport.ScanCancellation?) -> [Item] {
        let fm = FileManager.default
        var roots = [home + "/Library/LaunchAgents"]
        if home == NSHomeDirectory() { roots += ["/Library/LaunchAgents", "/Library/LaunchDaemons"] }
        var found: [Item] = []
        for root in roots {
            guard cancellation?.isCancelled != true else { return [] }
            guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for entry in entries where entry.hasSuffix(".plist") {
                guard cancellation?.isCancelled != true else { return [] }
                let url = URL(fileURLWithPath: root).appendingPathComponent(entry)
                guard !UninstallerSupport.isSymbolicLink(url) else { continue }
                guard cancellation?.isCancelled != true else { return [] }
                guard let plist = NSDictionary(contentsOfFile: url.path) as? [String: Any] else { continue }
                guard cancellation?.isCancelled != true else { return [] }
                let label = plist["Label"] as? String
                let executables = CleanerSupport.executablePaths(inLaunchPlist: plist)
                guard CleanerSupport.launchPlistIsRemovableOrphan(
                    label: label,
                    executables: executables,
                    // A missing binary on an external volume is inconclusive
                    // (the volume may just be unmounted), so it counts as
                    // present and the plist is left alone.
                    executableExists: { $0.hasPrefix("/Volumes/") || fm.fileExists(atPath: $0) }) else { continue }
                // Second signal: the label itself must not belong to anything
                // installed either (a moved binary is not an uninstalled app).
                guard cancellation?.isCancelled != true else { return [] }
                if let label, ownership.hasLivingOwner(label, isRegistered: {
                    NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
                }) { continue }
                guard cancellation?.isCancelled != true else { return [] }
                found.append(Item(url: url, category: .loginItems,
                                  size: directorySize(of: url, fm: fm),
                                  detail: label ?? entry,
                                  recommended: CleanerPolicy.precheckLoginItems))
            }
        }
        return sorted(found)
    }

    private static func scanCaches(excluding claimed: Set<String>, home: String = NSHomeDirectory(),
                                    ownership: CleanerSupport.OwnershipIndex? = nil) -> [Item] {
        let fm = FileManager.default
        let dir = home + "/Library/Caches"
        guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
        var found: [Item] = []
        for entry in entries where !entry.hasPrefix(".") {
            guard !CleanerPolicy.isExcludedCacheEntry(entry) else { continue }
            guard !CleanerPolicy.entryBelongsToLivingOwner(entry, ownership: ownership) else { continue }
            let url = URL(fileURLWithPath: dir).appendingPathComponent(entry)
            let path = url.standardizedFileURL.path
            guard !claimed.contains(path) else { continue }
            // A vendor folder that holds a claimed browser root cannot stay as
            // one row: its size would count the browser cache twice and moving
            // it would move that cache again. The unclaimed children keep
            // their own rows, so no other path leaves the list.
            if claimed.contains(where: { $0.hasPrefix(path + "/") }) {
                guard let children = try? fm.contentsOfDirectory(atPath: url.path) else { continue }
                for child in children where !child.hasPrefix(".") {
                    let childURL = url.appendingPathComponent(child)
                    let childPath = childURL.standardizedFileURL.path
                    guard !claimed.contains(childPath),
                          !claimed.contains(where: { $0.hasPrefix(childPath + "/") }),
                          !CleanerPolicy.isExcludedCacheEntry(child),
                          !CleanerPolicy.entryBelongsToLivingOwner(child, ownership: ownership) else { continue }
                    let size = directorySize(of: childURL, fm: fm)
                    guard size > 0 else { continue }
                    found.append(Item(url: childURL, category: .caches, size: size,
                                      detail: child,
                                      recommended: CleanerPolicy.precheckCacheEntry(child)))
                }
                continue
            }
            let size = directorySize(of: url, fm: fm)
            guard size > 0 else { continue }
            found.append(Item(url: url, category: .caches, size: size,
                              detail: entry,
                              recommended: CleanerPolicy.precheckCacheEntry(entry)))
        }
        return sorted(found)
    }

    private static func scanLogs(excluding claimed: Set<String>, home: String,
                                 ownership: CleanerSupport.OwnershipIndex? = nil) -> [Item] {
        let fm = FileManager.default
        var found: [Item] = []
        let logsDir = home + "/Library/Logs"
        if let entries = try? fm.contentsOfDirectory(atPath: logsDir) {
            for entry in entries where entry != "DiagnosticReports"
                && !entry.hasPrefix(".")
                && !CleanerPolicy.isExcludedCacheEntry(entry)
                && !CleanerPolicy.entryBelongsToLivingOwner(entry, ownership: ownership) {
                let url = URL(fileURLWithPath: logsDir).appendingPathComponent(entry)
                guard !claimed.contains(url.standardizedFileURL.path) else { continue }
                let size = directorySize(of: url, fm: fm)
                guard size > 0 else { continue }
                found.append(Item(url: url, category: .logs, size: size,
                                  detail: entry, recommended: CleanerPolicy.precheckLogs))
            }
        }
        let reports = logsDir + "/DiagnosticReports"
        let reportsURL = URL(fileURLWithPath: reports)
        let reportsSize = directorySize(of: reportsURL, fm: fm)
        if reportsSize > 0 {
            found.append(Item(url: reportsURL, category: .logs, size: reportsSize,
                              detail: "DiagnosticReports", recommended: CleanerPolicy.precheckLogs))
        }
        return sorted(found)
    }

    private static func scanDeveloperJunk(home: String, xcodeIsRunning: Bool = false) -> [Item] {
        let fm = FileManager.default
        var found: [Item] = []
        for path in CleanerPolicy.developerJunkPaths {
            let url = URL(fileURLWithPath: home + path)
            guard fm.fileExists(atPath: url.path) else { continue }
            let size = directorySize(of: url, fm: fm)
            guard size > 0 else { continue }
            found.append(Item(url: url, category: .developer, size: size,
                              detail: url.lastPathComponent,
                              recommended: CleanerPolicy.precheckDeveloperEntry(path: path,
                                                                                 xcodeIsRunning: xcodeIsRunning)))
        }
        return sorted(found)
    }

    /// Old iPhone and iPad backups under MobileSync: with caches, the other
    /// classic tenant of the storage macOS files under "Other". They are the
    /// user's safety net, so every find starts unchecked and names the
    /// device and the backup date. Without Full Disk Access the folder is
    /// unreadable and nothing is offered.
    private static func scanDeviceBackups(home: String) -> [Item] {
        let fm = FileManager.default
        let root = home + "/Library/Application Support/MobileSync/Backup"
        guard let entries = try? fm.contentsOfDirectory(atPath: root) else { return [] }
        var found: [Item] = []
        for entry in entries where !entry.hasPrefix(".") {
            let url = URL(fileURLWithPath: root).appendingPathComponent(entry)
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { continue }
            let size = directorySize(of: url, fm: fm)
            guard size > 0 else { continue }
            let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist"))
            let device = info?["Device Name"] as? String
            let date = (info?["Last Backup Date"] as? Date).map {
                DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .none)
            }
            let detail = [device, date].compactMap { $0 }.joined(separator: ", ")
            found.append(Item(url: url, category: .deviceBackups, size: size,
                              detail: detail.isEmpty ? entry : detail,
                              recommended: CleanerPolicy.precheckDeviceBackups))
        }
        return sorted(found)
    }

    /// Package manager download caches at their exact subpaths. Only present,
    /// non-empty folders are offered, and every find starts unchecked. The
    /// home parameter exists so the scan can run against a fixture.
    static func scanPackageCaches(home: String = NSHomeDirectory()) -> [Item] {
        let fm = FileManager.default
        var found: [Item] = []
        for subpath in CleanerPolicy.packageCacheSubpaths {
            let url = URL(fileURLWithPath: home + "/" + subpath, isDirectory: true)
            guard fm.fileExists(atPath: url.path),
                  !UninstallerSupport.isSymbolicLink(url) else { continue }
            let size = directorySize(of: url, fm: fm)
            guard size > 0 else { continue }
            found.append(Item(url: url, category: .packageCaches, size: size,
                              detail: subpath,
                              recommended: CleanerPolicy.precheckPackageCaches))
        }
        return sorted(found)
    }

    /// The age, in days, the conversation search runs with, or 0 when it must
    /// not run. An unattended pass never searches, whatever the preference
    /// says, so the scheduler cannot reach these conversations.
    static func codingConversationSearchDays(attended: Bool,
                                             defaults: UserDefaults = .standard) -> Int {
        guard attended else { return 0 }
        return CleanerPolicy.sanitizedScreenshotAgeDays(
            defaults.integer(forKey: DefaultsKey.cleanerCodingConversationAgeDays))
    }

    /// Old Claude Code conversations under `<home>/.claude/projects/<project>/`.
    /// A conversation is `<uuid>.jsonl` with its `<uuid>/` folder, and its age is
    /// the newest modification anywhere in that pair. Conversations the desktop
    /// app still references are left out. Metadata that cannot be read fails
    /// safe: no conversation is offered at all.
    static func scanCodingConversations(olderThanDays days: Int,
                                        home: String = NSHomeDirectory()) -> [Item] {
        guard days > 0, let referenced = desktopReferencedConversations(home: home) else { return [] }
        let fm = FileManager.default
        let projectsPath = home + "/.claude/projects"
        let root = URL(fileURLWithPath: projectsPath, isDirectory: true)
        guard let projects = try? fm.contentsOfDirectory(atPath: projectsPath) else { return [] }
        let cutoff = Date().addingTimeInterval(-TimeInterval(days) * 86_400)
        var found: [Item] = []
        for project in projects where !project.hasPrefix(".") {
            let projectURL = root.appendingPathComponent(project, isDirectory: true)
            guard !UninstallerSupport.isSymbolicLink(projectURL),
                  let entries = try? fm.contentsOfDirectory(atPath: projectURL.path) else { continue }
            for entry in entries where entry.hasSuffix(".jsonl") {
                let uuid = String(entry.dropLast(".jsonl".count))
                guard CleanerSupport.isUUIDName(uuid), !referenced.contains(uuid.lowercased()) else { continue }
                let transcript = projectURL.appendingPathComponent(entry)
                let folder = projectURL.appendingPathComponent(uuid, isDirectory: true)
                var isDirectory: ObjCBool = false
                let folderExists = fm.fileExists(atPath: folder.path, isDirectory: &isDirectory)
                // Something named like the folder that is not a plain folder is not ours to judge.
                if folderExists, !isDirectory.boolValue || UninstallerSupport.isSymbolicLink(folder) { continue }
                let companion = folderExists ? folder : nil
                guard !UninstallerSupport.isSymbolicLink(transcript),
                      let activity = lastActivity(of: transcript, folder: companion),
                      activity <= cutoff else { continue }
                let size = fileSize(transcript) + (companion.map { Self.directorySize(of: $0, fm: fm) } ?? 0)
                found.append(Item(url: transcript, category: .codingConversations, size: size,
                                  detail: project, recommended: CleanerPolicy.precheckCodingConversations,
                                  companion: companion))
            }
        }
        return sorted(found)
    }

    /// The newest modification time in a conversation: its transcript and
    /// everything under its folder. nil when any part cannot be read, so the
    /// conversation is skipped rather than guessed at.
    private static func lastActivity(of transcript: URL, folder: URL?) -> Date? {
        guard let transcriptDate = modificationDate(of: transcript) else { return nil }
        guard let folder else { return transcriptDate }
        var newest = transcriptDate
        var unreadable = false
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [],
            errorHandler: { _, _ in
                unreadable = true
                return true
            }) else { return nil }
        for case let url as URL in enumerator {
            guard let date = modificationDate(of: url) else { return nil }
            newest = max(newest, date)
        }
        return unreadable ? nil : newest
    }

    private static func modificationDate(of url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// Session ids the Claude desktop app still references, read only for
    /// `cliSessionId` and the names of `deleted_` files. Nothing is printed,
    /// logged or stored. nil means the metadata exists but cannot be read or
    /// parsed, and the caller then offers no conversation at all.
    static func desktopReferencedConversations(home: String) -> Set<String>? {
        let fm = FileManager.default
        let rootPath = home + "/Library/Application Support/Claude/claude-code-sessions"
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: rootPath, isDirectory: &isDirectory) else { return [] }
        guard isDirectory.boolValue else { return nil }
        var unreadable = false
        guard let enumerator = fm.enumerator(
            at: URL(fileURLWithPath: rootPath, isDirectory: true),
            includingPropertiesForKeys: [.isRegularFileKey], options: [],
            errorHandler: { _, _ in
                unreadable = true
                return true
            }) else { return nil }
        var referenced = Set<String>()
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if name.hasPrefix("deleted_") {
                let remainder = String(name.dropFirst("deleted_".count))
                let uuid = URL(fileURLWithPath: remainder).deletingPathExtension().lastPathComponent
                if CleanerSupport.isUUIDName(uuid) { referenced.insert(uuid.lowercased()) }
            } else if name.hasPrefix("local_"), name.hasSuffix(".json"),
                      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                guard let data = try? Data(contentsOf: url),
                      let session = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                else { return nil }
                if let raw = session["cliSessionId"] {
                    guard let id = raw as? String else { return nil }
                    referenced.insert(id.lowercased())
                }
            }
        }
        return unreadable ? nil : referenced
    }

    /// The folders and age of the forgotten screenshot search, or nil when
    /// the user turned it off.
    private static func screenshotSearch(home: String) -> (folders: [URL], days: Int)? {
        let days = CleanerPolicy.sanitizedScreenshotAgeDays(
            UserDefaults.standard.integer(forKey: DefaultsKey.cleanerScreenshotAgeDays))
        guard days > 0 else { return nil }
        return (screenshotFolders(home: home), days)
    }

    /// Where macOS saves screenshots and, when its screenshot tool is
    /// installed, where this app saves its own.
    private static func screenshotFolders(home: String = NSHomeDirectory()) -> [URL] {
        let location = CFPreferencesCopyAppValue("location" as CFString,
                                                 "com.apple.screencapture" as CFString) as? String
        var paths = [CleanerSupport.screenshotFolder(location: location, home: home)]
        if AppFeature.screenshot.isAvailable {
            let stored = UserDefaults.standard.string(forKey: DefaultsKey.screenshotSaveFolder) ?? ""
            let candidate = stored.isEmpty ? home + "/Desktop" : (stored as NSString).expandingTildeInPath
            if CleanerSupport.isSafeScreenshotFolder(candidate, home: home) {
                paths.append(candidate)
            } else {
                paths.append(home + "/Desktop")
            }
        }
        var seen = Set<String>()
        return paths
            // The real path: the removal guard refuses anything reached
            // through a symbolic link.
            .map { URL(fileURLWithPath: $0, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL }
            .filter { CleanerSupport.isSafeScreenshotFolder($0.path, home: home) && seen.insert($0.path).inserted }
    }

    private static func isScreenshotFolderChild(_ url: URL) -> Bool {
        screenshotFolders().contains { CleanerSupport.isDirectChild(url, of: $0) }
    }

    /// Screenshots nobody touched for `days`: only the top level of the
    /// screenshot folders, only files macOS itself marked as captures, and
    /// only under the dated name they were saved with. Moving or renaming
    /// one is a decision about it, so it never shows up again. Without
    /// access to a folder nothing from it is offered.
    private static func scanScreenshots(in folders: [URL], days: Int) -> [Item] {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey,
                                         .creationDateKey, .contentModificationDateKey]
        let now = Date()
        var found: [Item] = []
        for folder in folders {
            guard let entries = try? fm.contentsOfDirectory(at: folder,
                                                            includingPropertiesForKeys: Array(keys),
                                                            options: [.skipsHiddenFiles]) else { continue }
            for url in entries {
                guard let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true, values.isSymbolicLink != true,
                      CleanerSupport.isValidScreenshotExtension(url.pathExtension),
                      let created = values.creationDate,
                      isScreenCapture(url),
                      CleanerSupport.screenshotKeepsDefaultName(url.lastPathComponent,
                                                                created: created) else { continue }
                let lastUsed = extendedAttribute(CleanerSupport.lastUsedDateAttribute, of: url)
                    .flatMap(CleanerSupport.lastUsedDate(fromAttribute:))
                guard CleanerSupport.isForgottenScreenshot(created: created,
                                                           modified: values.contentModificationDate,
                                                           lastUsed: lastUsed,
                                                           now: now, days: days) else { continue }
                let size = fileSize(url)
                guard size > 0 else { continue }
                found.append(Item(url: url, category: .screenshots, size: size,
                                  detail: DateFormatter.localizedString(from: created,
                                                                        dateStyle: .medium,
                                                                        timeStyle: .none),
                                  recommended: CleanerPolicy.precheckScreenshots))
            }
        }
        return sorted(found)
    }

    private static func isScreenCapture(_ url: URL) -> Bool {
        extendedAttribute(CleanerSupport.screenCaptureAttribute, of: url)
            .map(CleanerSupport.isScreenCaptureFlag) ?? false
    }

    private static func extendedAttribute(_ name: String, of url: URL) -> Data? {
        url.withUnsafeFileSystemRepresentation { path -> Data? in
            guard let path else { return nil }
            let length = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
            guard length > 0, length <= 4096 else { return nil }
            var data = Data(count: length)
            let read = data.withUnsafeMutableBytes {
                getxattr(path, name, $0.baseAddress, length, 0, XATTR_NOFOLLOW)
            }
            return read == length ? data : nil
        }
    }

    /// The names the user can see in a Trash folder, or nil when the folder
    /// cannot be listed. Hidden bookkeeping files such as .DS_Store are left out.
    private static func visibleTrashEntries(in trash: URL, fm: FileManager) -> [String]? {
        guard let entries = try? fm.contentsOfDirectory(atPath: trash.path) else { return nil }
        return entries.filter { !$0.hasPrefix(".") }
    }

    /// The visible Trash entries with their identities, as the scan records
    /// them for the removal.
    static func scannedTrashEntries(in trash: URL,
                                    cancellation: CleanerSupport.ScanCancellation? = nil,
                                    shouldSkip: (URL) -> Bool = { _ in false }) -> [TrashEntry] {
        let fm = FileManager.default
        return (visibleTrashEntries(in: trash, fm: fm) ?? []).compactMap { name in
            let url = trash.appendingPathComponent(name)
            guard cancellation?.isCancelled != true, !shouldSkip(url) else { return nil }
            return TrashEntry(name: name, identity: UninstallerSupport.fileIdentity(at: url),
                              size: directorySize(of: url, fm: fm, cancellation: cancellation))
        }
    }

    private static func scanTrash(home: String, matcher: IgnoredMatcher,
                                  cancellation: CleanerSupport.ScanCancellation) -> [Item] {
        let url = URL(fileURLWithPath: home + "/.Trash")
        guard !matcher.contains(url), let physicalTrash = UninstallerSupport.physicalRemovalURL(url),
              UninstallerSupport.resolvedExistingPath(physicalTrash.path) == physicalTrash.path else { return [] }
        // Only what the user can see in the Trash counts: an "empty" Trash
        // still carries hidden bookkeeping files (.DS_Store), and offering
        // to empty those reads as a lie.
        let entries = scannedTrashEntries(in: url, cancellation: cancellation) {
            matcher.contains($0, includingDescendants: true)
        }
        guard !entries.isEmpty else { return [] }
        let size = entries.reduce(Int64(0)) { $0 + $1.size }
        guard size > 0 else { return [] }
        return [Item(url: url, category: .trash, size: size,
                     detail: "", recommended: false, trashEntries: entries)]
    }

    // MARK: - Helpers

    private struct IgnoredMatcher {
        let exact: Set<String>
        let folded: Set<String>

        init(paths: Set<String>) {
            guard !paths.isEmpty else {
                self.exact = []
                self.folded = []
                return
            }
            var exactSet: Set<String> = []
            exactSet.reserveCapacity(paths.count)
            for raw in paths {
                guard let normalized = Self.canonicalPath(raw) else { continue }
                for path in [normalized, CleanerIgnoreStore.resolvedPath(normalized)] {
                    exactSet.insert(path)
                }
            }
            self.exact = exactSet
            self.folded = Set(exactSet.map(CleanerIgnoreStore.foldedPath))
        }

        var isEmpty: Bool { exact.isEmpty }

        func contains(_ url: URL, includingDescendants: Bool = false) -> Bool {
            guard !exact.isEmpty, url.isFileURL,
                  let lexical = Self.canonicalPath(url.path) else { return false }

            func matches(_ path: String, in paths: Set<String>) -> Bool {
                CleanerIgnoreStore.matches(path, in: paths, includingDescendants: includingDescendants)
            }
            let physical = CleanerIgnoreStore.resolvedPath(lexical)
            if matches(lexical, in: exact) || matches(physical, in: exact) { return true }
            return (matches(CleanerIgnoreStore.foldedPath(lexical), in: folded)
                    || matches(CleanerIgnoreStore.foldedPath(physical), in: folded))
                && CleanerIgnoreStore.isCaseInsensitive(at: physical)
        }

        func containsItemRoot(_ item: Item) -> Bool {
            contains(item.url, includingDescendants: item.browserTargets.isEmpty && item.category != .trash)
        }

        static func canonicalPath(_ rawPath: String) -> String? {
            guard !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !rawPath.contains("\0"),
                  rawPath.hasPrefix("/") else { return nil }
            var value = URL(fileURLWithPath: rawPath).standardizedFileURL.path
            for alias in ["/var", "/tmp", "/etc"] {
                if value == alias || value.hasPrefix(alias + "/") {
                    value = "/private" + value
                    break
                }
            }
            while value.count > 1, value.hasSuffix("/") {
                value.removeLast()
            }
            guard !value.isEmpty, value != "/", !value.contains("\0") else { return nil }
            return value
        }
    }

    private func removeIgnoredInMemory(using ignored: Set<String>) {
        let matcher = IgnoredMatcher(paths: ignored)
        guard !matcher.isEmpty else { return }

        items = Self.filterIgnoredItems(items, using: matcher)

        if let current = largeFiles {
            let remainingCandidates = current.candidates.filter {
                !LargeFiles.isIgnored($0.url, ignoredPaths: ignored, includingDescendants: $0.isPackage)
            }
            if remainingCandidates.count != current.candidates.count {
                largeFiles = LargeFiles.SearchResult(
                    candidates: remainingCandidates,
                    denied: current.denied,
                    cancelled: current.cancelled
                )
            }
        }
    }

    private static func filterIgnoredItems(_ items: [Item], using matcher: IgnoredMatcher) -> [Item] {
        guard !matcher.isEmpty else { return items }
        return items.compactMap { item in
            if matcher.containsItemRoot(item) { return nil }
            if let companion = item.companion, matcher.contains(companion, includingDescendants: true) { return nil }
            if item.category == .trash {
                let remaining = item.trashEntries.filter {
                    !matcher.contains(item.url.appendingPathComponent($0.name), includingDescendants: true)
                }
                guard !remaining.isEmpty else { return nil }
                return remaining.count == item.trashEntries.count ? item : item.withTargets(trash: remaining)
            }
            if (item.category == .browserCaches || item.category == .browserSiteData),
               !item.browserTargets.isEmpty {
                let remaining = item.browserTargets.filter { !matcher.contains($0.url, includingDescendants: true) }
                guard !remaining.isEmpty else { return nil }
                return remaining.count == item.browserTargets.count
                    ? item
                    : item.withTargets(browser: remaining)
            }
            return item
        }
    }

    static func makeBrowserItem(
        from result: BrowserJunk.BrowserScanResult,
        category: CleanerSupport.Category,
        ignoredPaths: Set<String> = []
    ) -> Item? {
        makeBrowserItem(from: result, category: category, matcher: IgnoredMatcher(paths: ignoredPaths))
    }

    private static func makeBrowserItem(
        from result: BrowserJunk.BrowserScanResult,
        category: CleanerSupport.Category,
        matcher: IgnoredMatcher
    ) -> Item? {
        guard !matcher.contains(result.rootURL) else { return nil }
        let rawTargets = category == .browserCaches ? result.cacheTargets : result.siteDataTargets
        guard !rawTargets.isEmpty else { return nil }
        let targets = rawTargets.filter { !matcher.contains($0.url, includingDescendants: true) }
        guard !targets.isEmpty else { return nil }
        return Item(
            url: result.rootURL,
            category: category,
            size: targets.reduce(0) { $0 + $1.size },
            detail: result.rootURL.path,
            recommended: category == .browserCaches
                ? CleanerPolicy.precheckBrowserCaches
                : CleanerPolicy.precheckBrowserSiteData,
            browserKey: result.id,
            browserName: result.displayName,
            browserTargets: targets
        )
    }

    private static func systemAliasPath(for rawPath: String) -> String? {
        let standardized = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        for root in ["/var", "/tmp", "/etc"] {
            let privateRoot = "/private" + root
            if standardized == root || standardized.hasPrefix(root + "/") {
                return "/private" + standardized
            }
            if standardized == privateRoot || standardized.hasPrefix(privateRoot + "/") {
                return String(standardized.dropFirst("/private".count))
            }
        }
        return nil
    }

    private static func sameDirectory(_ lhs: URL, _ rhs: URL) -> Bool {
        let left = IgnoredMatcher.canonicalPath(lhs.path) ?? lhs.standardizedFileURL.path
        let right = IgnoredMatcher.canonicalPath(rhs.path) ?? rhs.standardizedFileURL.path
        return left == right
    }

    private static func sorted(_ items: [Item]) -> [Item] {
        items.sorted { $0.size > $1.size }
    }

    static func directorySize(of url: URL, fm: FileManager,
                              cancellation: CleanerSupport.ScanCancellation? = nil) -> Int64 {
        guard cancellation?.isCancelled != true else { return 0 }
        if UninstallerSupport.isSymbolicLink(url) { return 0 }
        guard cancellation?.isCancelled != true else { return 0 }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        guard cancellation?.isCancelled != true else { return 0 }
        if !isDir.boolValue { return fileSize(url) }
        var total: Int64 = 0
        if let enumerator = fm.enumerator(at: url,
                                          includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey],
                                          options: [], errorHandler: nil) {
            while cancellation?.isCancelled != true,
                  let item = enumerator.nextObject() as? URL {
                autoreleasepool { }
                guard cancellation?.isCancelled != true else { break }
                if UninstallerSupport.isSymbolicLink(item) {
                    continue
                }
                guard cancellation?.isCancelled != true else { break }
                total += fileSize(item)
            }
        }
        return total
    }

    private static func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
        return Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
    }
}
