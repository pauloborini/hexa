// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import AppKit
import Darwin
import Foundation

/// Local model providers whose on-disk model artifacts can be isolated and
/// moved to the Trash on user confirmation.
enum LocalModelProvider: String, CaseIterable, Identifiable, Equatable, Codable {
    case lmStudio
    case huggingFace
    case ollama

    var id: String { rawValue }
}

/// One isolatable local model discovered on disk. All discovered items start
/// unchecked (`include == false`) and require explicit user confirmation before
/// any move to the Trash.
struct LocalModelItem: Identifiable, Equatable {
    let id: String
    let provider: LocalModelProvider
    let displayName: String
    let url: URL
    let size: Int64
    let fileIdentity: UninstallerSupport.FileIdentity?
    let exclusiveBlobURLs: [URL]
    let sharedBlobCount: Int
    let ollamaBlobNames: Set<String>
    let blobIdentities: [String: UninstallerSupport.FileIdentity]
    let ollamaBlobSizes: [String: Int64]
    var include: Bool

    init(
        id: String? = nil,
        provider: LocalModelProvider,
        displayName: String,
        url: URL,
        size: Int64,
        fileIdentity: UninstallerSupport.FileIdentity? = nil,
        exclusiveBlobURLs: [URL] = [],
        sharedBlobCount: Int = 0,
        ollamaBlobNames: Set<String> = [],
        blobIdentities: [String: UninstallerSupport.FileIdentity] = [:],
        ollamaBlobSizes: [String: Int64] = [:]
    ) {
        let standardized = url.standardizedFileURL
        self.id = id ?? "\(provider.rawValue):\(standardized.path)"
        self.provider = provider
        self.displayName = displayName
        self.url = standardized
        self.size = max(0, size)
        self.fileIdentity = fileIdentity
        self.exclusiveBlobURLs = exclusiveBlobURLs.map(\.standardizedFileURL)
        self.sharedBlobCount = max(0, sharedBlobCount)
        self.ollamaBlobNames = ollamaBlobNames
        self.blobIdentities = blobIdentities
        self.ollamaBlobSizes = ollamaBlobSizes
        self.include = false
    }
}

/// Result of an on-demand local model discovery scan.
struct LocalModelDiscovery: Equatable {
    let items: [LocalModelItem]
    let activeProviders: Set<LocalModelProvider>
    let failedProviders: [LocalModelProvider]
    let cancelled: Bool

    init(
        items: [LocalModelItem] = [],
        activeProviders: Set<LocalModelProvider> = [],
        failedProviders: [LocalModelProvider] = [],
        cancelled: Bool = false
    ) {
        self.items = items
        self.activeProviders = activeProviders
        self.failedProviders = failedProviders
        self.cancelled = cancelled
    }
}

/// Reason a selected local model item was refused or failed to move to the Trash.
enum LocalModelFailureReason: String, Equatable {
    case activeProvider
    case protectedPath
    case outsideAllowedRoot
    case symbolicLinkDetected
    case identityChanged
    case manifestUnreadableOrCorrupt
    case trashFailed
}

/// One local model item that was not moved during a removal request.
struct LocalModelFailure: Identifiable, Equatable {
    let id: String
    let item: LocalModelItem
    let reason: LocalModelFailureReason

    init(item: LocalModelItem, reason: LocalModelFailureReason) {
        self.id = "\(item.id):\(reason.rawValue)"
        self.item = item
        self.reason = reason
    }
}

/// Outcome of a confirmed move-to-Trash operation for selected local models.
struct LocalModelRemovalResult: Equatable {
    let movedItems: [LocalModelItem]
    let movedBytes: Int64
    let failedItems: [LocalModelFailure]
    let abortedProviders: [LocalModelProvider]
    let partiallyMovedIDs: Set<String>

    var movedCount: Int { movedItems.count }

    init(
        movedItems: [LocalModelItem] = [],
        movedBytes: Int64 = 0,
        failedItems: [LocalModelFailure] = [],
        abortedProviders: [LocalModelProvider] = [],
        partiallyMovedIDs: Set<String> = []
    ) {
        self.movedItems = movedItems
        self.movedBytes = movedBytes
        self.failedItems = failedItems
        self.abortedProviders = abortedProviders
        self.partiallyMovedIDs = partiallyMovedIDs
    }
}

/// Lightweight process metadata used to detect active model runtimes without
/// spawning external shell tools.
struct RunningProcessInfo: Equatable {
    let bundleIdentifier: String?
    let localizedName: String?
    let executablePath: String?
}

/// On-demand discovery and fail-closed Trash removal for isolatable local models
/// in LM Studio, Hugging Face Hub, and Ollama.
enum LocalModelCleaner {
    /// Injectable active-provider detector seam; defaults to in-process inspection.
    static var activeProvidersDetector: () -> Set<LocalModelProvider> = defaultActiveProviders

    /// Injectable Trash runner seam; defaults to `FileManager.default.trashItem`.
    static var trashRunner: (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    // MARK: - Active Process Detection

    /// Inspects running applications and system process paths in-process via
    /// `NSWorkspace` and `libproc` without spawning any child processes.
    static func defaultActiveProviders() -> Set<LocalModelProvider> {
        var processes: [RunningProcessInfo] = NSWorkspace.shared.runningApplications.map { app in
            RunningProcessInfo(
                bundleIdentifier: app.bundleIdentifier,
                localizedName: app.localizedName,
                executablePath: app.executableURL?.path
            )
        }
        processes.append(contentsOf: allProcessInfos())
        return activeProviders(in: processes)
    }

    /// Pure matching rules mapping observed process metadata to active providers.
    static func activeProviders(in processes: [RunningProcessInfo]) -> Set<LocalModelProvider> {
        var active: Set<LocalModelProvider> = []
        for process in processes {
            let bundleID = process.bundleIdentifier?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            let name = process.localizedName?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            let rawPath = process.executablePath?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            let exeName = rawPath.isEmpty
                ? ""
                : URL(fileURLWithPath: rawPath).lastPathComponent

            if matchesOllama(bundleID: bundleID, name: name, path: rawPath, exeName: exeName) {
                active.insert(.ollama)
            }
            if matchesLMStudio(bundleID: bundleID, name: name, path: rawPath, exeName: exeName) {
                active.insert(.lmStudio)
            }
            if matchesHuggingFace(bundleID: bundleID, name: name, exeName: exeName) {
                active.insert(.huggingFace)
            }
        }
        return active
    }

    private static func matchesOllama(
        bundleID: String,
        name: String,
        path: String,
        exeName: String
    ) -> Bool {
        if bundleID == "com.ollama.ollama"
            || bundleID.hasPrefix("com.ollama.")
            || bundleID == "ollama" {
            return true
        }
        if name == "ollama" {
            return true
        }
        if exeName == "ollama"
            || exeName == "ollama-runner"
            || exeName.hasPrefix("ollama ")
            || exeName.hasPrefix("ollama-")
            || path.contains("/ollama.app/") {
            return true
        }
        return false
    }

    private static func matchesLMStudio(
        bundleID: String,
        name: String,
        path: String,
        exeName: String
    ) -> Bool {
        if bundleID == "ai.elementlabs.lmstudio"
            || bundleID == "com.electron.lm-studio"
            || bundleID.contains("lmstudio")
            || bundleID.contains("lm-studio") {
            return true
        }
        if name == "lm studio" || name == "lmstudio" || name == "lm-studio" {
            return true
        }
        if exeName == "lm studio"
            || exeName == "lmstudio"
            || exeName == "lm-studio"
            || exeName.hasPrefix("lm studio ")
            || path.contains("/lm studio.app/")
            || path.contains("/lmstudio.app/")
            || path.contains("/lm-studio.app/")
            || path.hasSuffix("/.lmstudio/bin/lms") {
            return true
        }
        return false
    }

    private static func matchesHuggingFace(
        bundleID: String,
        name: String,
        exeName: String
    ) -> Bool {
        if bundleID.contains("huggingface") {
            return true
        }
        if name == "hugging face" || name == "huggingface" || name == "huggingface-cli" || name == "hf" {
            return true
        }
        if exeName == "huggingface-cli" || exeName == "huggingface" || exeName == "hf" {
            return true
        }
        return false
    }

    private static func allProcessInfos() -> [RunningProcessInfo] {
        let estimatedCount = max(1, Int(proc_listallpids(nil, 0)))
        var pids = [pid_t](repeating: 0, count: estimatedCount + 64)
        let pidCount = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard pidCount > 0 else { return [] }

        var infos: [RunningProcessInfo] = []
        let boundedCount = min(Int(pidCount), pids.count)
        infos.reserveCapacity(boundedCount)

        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        var nameBuffer = [CChar](repeating: 0, count: 256)

        for pid in pids.prefix(boundedCount) where pid > 0 {
            let pathLength = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            let exePath = pathLength > 0 ? String(cString: pathBuffer) : nil

            let nameLength = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            let procName = nameLength > 0 ? String(cString: nameBuffer) : nil

            if exePath != nil || procName != nil {
                let pythonScript = procName?.lowercased().hasPrefix("python") == true
                    ? huggingFaceScript(for: pid) : nil
                infos.append(RunningProcessInfo(
                    bundleIdentifier: nil,
                    localizedName: procName,
                    executablePath: pythonScript ?? exePath
                ))
            }
        }
        return infos
    }

    /// A Python CLI launched through a shebang has the interpreter as its
    /// executable on macOS. Inspect only argv[1] of Python processes.
    private static func huggingFaceScript(for pid: pid_t) -> String? {
        var name = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, UInt32(name.count), nil, &size, nil, 0) == 0,
              size > MemoryLayout<Int32>.size, size <= Int(sysconf(_SC_ARG_MAX)) else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, UInt32(name.count), &bytes, &size, nil, 0) == 0,
              size > MemoryLayout<Int32>.size,
              bytes.withUnsafeBytes({ $0.loadUnaligned(as: Int32.self) }) > 1 else { return nil }
        let args = bytes[MemoryLayout<Int32>.size..<size]
        guard let executableEnd = args.firstIndex(of: 0) else { return nil }
        let argv = args[executableEnd...].drop(while: { $0 == 0 })
        guard let argv0End = argv.firstIndex(of: 0) else { return nil }
        let script = String(decoding: argv.suffix(from: argv0End + 1).prefix(while: { $0 != 0 }), as: UTF8.self)
        let executable = script.split(separator: "/").last
        return executable == "hf" || executable == "huggingface-cli" ? script : nil
    }

    // MARK: - Discovery

    /// Scans LM Studio, Hugging Face Hub, and Ollama model locations once on
    /// demand. Every returned item begins with `include == false`.
    static func discover(
        home: String = NSHomeDirectory(),
        cancellation: CleanerSupport.ScanCancellation? = nil,
        activeProviders: () -> Set<LocalModelProvider> = LocalModelCleaner.activeProvidersDetector
    ) -> LocalModelDiscovery {
        let active = activeProviders()
        guard let homeURL = validatedHomeURL(home) else {
            return LocalModelDiscovery(
                items: [],
                activeProviders: active,
                failedProviders: LocalModelProvider.allCases,
                cancelled: cancellation?.isCancelled == true
            )
        }

        var items: [LocalModelItem] = []
        var failed: [LocalModelProvider] = []

        if cancellation?.isCancelled != true {
            let result = discoverLMStudio(homeURL: homeURL, rawHome: home, cancellation: cancellation)
            items.append(contentsOf: result.items)
            if result.failed {
                failed.append(.lmStudio)
            }
        }

        if cancellation?.isCancelled != true {
            let result = discoverHuggingFace(homeURL: homeURL, rawHome: home, cancellation: cancellation)
            items.append(contentsOf: result.items)
            if result.failed {
                failed.append(.huggingFace)
            }
        }

        if cancellation?.isCancelled != true {
            let result = discoverOllama(homeURL: homeURL, rawHome: home, cancellation: cancellation)
            items.append(contentsOf: result.items)
            if result.failed {
                failed.append(.ollama)
            }
        }

        let sorted = items.sorted { lhs, rhs in
            if lhs.size != rhs.size { return lhs.size > rhs.size }
            return lhs.url.path < rhs.url.path
        }

        return LocalModelDiscovery(
            items: sorted,
            activeProviders: active,
            failedProviders: failed,
            cancelled: cancellation?.isCancelled == true
        )
    }

    // MARK: - Removal

    /// Moves selected (`include == true`) local models to the Trash after
    /// revalidating guards, active-process status, anti-symlink chains,
    /// `FileIdentity`, and Ollama cross-manifest blob references.
    static func remove(
        _ items: [LocalModelItem],
        home: String = NSHomeDirectory(),
        activeProviders: () -> Set<LocalModelProvider> = LocalModelCleaner.activeProvidersDetector,
        trash: (URL) throws -> Void = LocalModelCleaner.trashRunner
    ) -> LocalModelRemovalResult {
        let selected = deduplicatedSelectedItems(from: items)
        guard !selected.isEmpty else {
            return LocalModelRemovalResult()
        }

        var movedItems: [LocalModelItem] = []
        var movedBytes: Int64 = 0
        var failedItems: [LocalModelFailure] = []
        var ollamaAborted = false
        var partiallyMovedIDs: Set<String> = []

        for provider in LocalModelProvider.allCases {
            let providerItems = selected.filter { $0.provider == provider }
            guard !providerItems.isEmpty else { continue }

            if provider == .ollama {
                let outcome = removeOllamaBatch(providerItems, home: home, activeProviders: activeProviders, trash: trash)
                movedItems += outcome.movedItems
                movedBytes += outcome.movedBytes
                failedItems += outcome.failedItems
                partiallyMovedIDs = outcome.partiallyMovedIDs
                ollamaAborted = outcome.aborted
            } else {
                let outcome = removeStandardProviderItems(
                    providerItems, provider: provider, home: home, activeProviders: activeProviders, trash: trash
                )
                movedItems += outcome.movedItems
                movedBytes += outcome.movedBytes
                failedItems += outcome.failedItems
            }
        }
        let blocked = Set(failedItems.filter { $0.reason == .activeProvider }.map(\.item.provider))
        let abortedProviders = LocalModelProvider.allCases.filter { blocked.contains($0) || ($0 == .ollama && ollamaAborted) }

        return LocalModelRemovalResult(
            movedItems: movedItems,
            movedBytes: movedBytes,
            failedItems: failedItems,
            abortedProviders: abortedProviders,
            partiallyMovedIDs: partiallyMovedIDs
        )
    }

    /// Estimates the confirmed batch using the discovery snapshot only.
    static func reviewedSize(of selected: [LocalModelItem], in discovery: [LocalModelItem]) -> Int64 {
        let selectedIDs = Set(selected.map(\.id))
        let retained = discovery.lazy.filter { !selectedIDs.contains($0.id) }
        let retainedBlobs = Set(retained.flatMap(\.ollamaBlobNames))
        var countedBlobs = Set<String>()
        var bytes: Int64 = 0
        for item in selected {
            if item.provider == .ollama {
                for (name, size) in item.ollamaBlobSizes
                    where !retainedBlobs.contains(name) && countedBlobs.insert(name).inserted {
                    bytes += size
                }
            } else {
                bytes += item.size
            }
        }
        return bytes
    }

    // MARK: - Guards

    /// Returns `true` if `url` falls inside any protected location (coding
    /// agents, IDE profiles, Claude VMs, Simulators, Hexa's own data, OS roots,
    /// or provider root folders themselves).
    static func isProtectedPath(_ url: URL, home: String = NSHomeDirectory()) -> Bool {
        let homeURL = URL(fileURLWithPath: home, isDirectory: true).standardizedFileURL
        let physicalHome = physicalURL(homeURL) ?? homeURL
        let targetURL = url.standardizedFileURL
        let physicalTarget = physicalURL(targetURL) ?? targetURL
        let resolvedTarget = targetURL.resolvingSymlinksInPath().standardizedFileURL

        let homeBases = Set([homeURL.path.lowercased(), physicalHome.path.lowercased()])
        let candidatePaths = [
            targetURL.path.lowercased(),
            physicalTarget.path.lowercased(),
            resolvedTarget.path.lowercased(),
        ]

        let protectedRelativePrefixes = [
            ".codex",
            ".gemini",
            ".zcode",
            ".hexa",
            "library/application support/cursor",
            "library/application support/claude/vm_bundles",
            "library/application support/claude",
            "library/developer/coresimulator/devices",
            "library/developer/coresimulator",
            "library/application support/hexa",
            "library/application support/io.github.pauloborini.hexa",
            "library/application support/io.github.pauloborini.hexa.dev",
            "library/caches/io.github.pauloborini.hexa",
            "library/caches/io.github.pauloborini.hexa.dev",
            "library/containers/io.github.pauloborini.hexa",
            "library/containers/io.github.pauloborini.hexa.dev",
            "library/group containers/io.github.pauloborini.hexa",
            "library/group containers/io.github.pauloborini.hexa.dev",
            "library/httpstorages/io.github.pauloborini.hexa",
            "library/httpstorages/io.github.pauloborini.hexa.dev",
            "library/logs/io.github.pauloborini.hexa",
            "library/logs/io.github.pauloborini.hexa.dev",
            "library/preferences/io.github.pauloborini.hexa.plist",
            "library/preferences/io.github.pauloborini.hexa.dev.plist",
        ]

        for candidate in candidatePaths {
            for base in homeBases {
                for relative in protectedRelativePrefixes {
                    if isPathInside(candidate, root: base + "/" + relative) {
                        return true
                    }
                }
            }

            if isProtectedMarkerSubpath(candidate) || isCriticalRoot(candidate, homeBases: homeBases) {
                return true
            }
        }

        let protectedComponents: Set<String> = [
            ".codex", ".gemini", ".zcode", ".hexa",
            "cursor", "vm_bundles", "coresimulator",
            "io.github.pauloborini.hexa", "io.github.pauloborini.hexa.dev",
        ]
        for candidateURL in [targetURL, physicalTarget, resolvedTarget] {
            for component in candidateURL.pathComponents {
                if protectedComponents.contains(component.lowercased()) {
                    return true
                }
            }
        }

        return false
    }

    /// Validates whether a single `LocalModelItem` currently satisfies every
    /// guard required for safe Trash removal.
    static func mayRemove(
        _ item: LocalModelItem,
        home: String = NSHomeDirectory(),
        activeProviders: Set<LocalModelProvider> = []
    ) -> Bool {
        guard !activeProviders.contains(item.provider) else { return false }

        switch item.provider {
        case .lmStudio, .huggingFace:
            return validateStandardItem(item, provider: item.provider, home: home) == nil
        case .ollama:
            guard let homeURL = validatedHomeURL(home) else { return false }
            guard let prep = prepareOllamaRemoval([item], homeURL: homeURL, rawHome: home) else {
                return false
            }
            return prep.readyItems.contains(where: { $0.item.id == item.id })
        }
    }

    // MARK: - LM Studio Discovery

    private struct ProviderDiscoveryOutput {
        let items: [LocalModelItem]
        let failed: Bool
    }

    private static func discoverLMStudio(
        homeURL: URL,
        rawHome: String,
        cancellation: CleanerSupport.ScanCancellation?
    ) -> ProviderDiscoveryOutput {
        let chain = lmStudioRootChain(under: homeURL)
        switch validateDirectoryChain(chain, homeURL: homeURL) {
        case .absent:
            return ProviderDiscoveryOutput(items: [], failed: false)
        case .failed:
            return ProviderDiscoveryOutput(items: [], failed: true)
        case .present(let modelsRoot, let rootDevice):
            guard let levelOneEntries = sortedDirectoryEntries(at: modelsRoot) else {
                return ProviderDiscoveryOutput(items: [], failed: true)
            }

            var items: [LocalModelItem] = []
            for entry in levelOneEntries {
                if cancellation?.isCancelled == true { break }
                let name = entry.lastPathComponent
                guard !name.hasPrefix(".") else { continue }
                guard !isProtectedPath(entry, home: rawHome) else { continue }
                guard let info = lstatInfo(at: entry), !isSymlink(info) else { continue }

                if isRegularFile(info) {
                    if let item = buildStandardItem(
                        provider: .lmStudio,
                        displayName: name,
                        url: entry,
                        cancellation: cancellation
                    ) {
                        items.append(item)
                    }
                } else if isDirectory(info), SpaceInventory.device(of: entry) == rootDevice {
                    items.append(contentsOf: discoverLMStudioPublisherOrModel(
                        entry,
                        rootDevice: rootDevice,
                        rawHome: rawHome,
                        cancellation: cancellation
                    ))
                }
            }
            return ProviderDiscoveryOutput(items: items, failed: false)
        }
    }

    private static func discoverLMStudioPublisherOrModel(
        _ directory: URL,
        rootDevice: dev_t,
        rawHome: String,
        cancellation: CleanerSupport.ScanCancellation?
    ) -> [LocalModelItem] {
        guard let children = sortedDirectoryEntries(at: directory) else { return [] }
        let visibleChildren = children.filter { !$0.lastPathComponent.hasPrefix(".") }
        guard !visibleChildren.isEmpty else { return [] }

        var hasDirectRegularFile = false
        var directSubdirectories: [URL] = []

        for child in visibleChildren {
            guard !isProtectedPath(child, home: rawHome),
                  let info = lstatInfo(at: child),
                  !isSymlink(info) else { continue }
            if isRegularFile(info) {
                hasDirectRegularFile = true
            } else if isDirectory(info), SpaceInventory.device(of: child) == rootDevice {
                directSubdirectories.append(child)
            }
        }

        // A folder holding regular payload files directly is a single-level
        // model directory; a folder holding only subdirectories is a publisher.
        if hasDirectRegularFile {
            guard let item = buildStandardItem(
                provider: .lmStudio,
                displayName: directory.lastPathComponent,
                url: directory,
                cancellation: cancellation
            ) else { return [] }
            return [item]
        }

        var items: [LocalModelItem] = []
        let publisherName = directory.lastPathComponent
        for sub in directSubdirectories {
            if cancellation?.isCancelled == true { break }
            let display = "\(publisherName)/\(sub.lastPathComponent)"
            if let item = buildStandardItem(
                provider: .lmStudio,
                displayName: display,
                url: sub,
                cancellation: cancellation
            ) {
                items.append(item)
            }
        }
        return items
    }

    // MARK: - Hugging Face Discovery

    private static func discoverHuggingFace(
        homeURL: URL,
        rawHome: String,
        cancellation: CleanerSupport.ScanCancellation?
    ) -> ProviderDiscoveryOutput {
        let chain = huggingFaceRootChain(under: homeURL)
        switch validateDirectoryChain(chain, homeURL: homeURL) {
        case .absent:
            return ProviderDiscoveryOutput(items: [], failed: false)
        case .failed:
            return ProviderDiscoveryOutput(items: [], failed: true)
        case .present(let hubRoot, let rootDevice):
            guard let entries = sortedDirectoryEntries(at: hubRoot) else {
                return ProviderDiscoveryOutput(items: [], failed: true)
            }

            var items: [LocalModelItem] = []
            for entry in entries {
                if cancellation?.isCancelled == true { break }
                let name = entry.lastPathComponent
                guard !name.hasPrefix("."), name.hasPrefix("models--") else { continue }
                guard !isProtectedPath(entry, home: rawHome) else { continue }
                guard let info = lstatInfo(at: entry),
                      !isSymlink(info),
                      isDirectory(info),
                      SpaceInventory.device(of: entry) == rootDevice else { continue }

                if let item = buildStandardItem(
                    provider: .huggingFace,
                    displayName: huggingFaceDisplayName(for: name),
                    url: entry,
                    cancellation: cancellation
                ) {
                    items.append(item)
                }
            }
            return ProviderDiscoveryOutput(items: items, failed: false)
        }
    }

    private static func huggingFaceDisplayName(for folderName: String) -> String {
        let stripped = String(folderName.dropFirst("models--".count))
        guard !stripped.isEmpty else { return folderName }
        if let separatorRange = stripped.range(of: "--") {
            let org = stripped[..<separatorRange.lowerBound]
            let model = stripped[separatorRange.upperBound...]
            if !org.isEmpty && !model.isEmpty {
                return "\(org)/\(model)"
            }
        }
        return stripped
    }

    private static func buildStandardItem(
        provider: LocalModelProvider,
        displayName: String,
        url: URL,
        cancellation: CleanerSupport.ScanCancellation?
    ) -> LocalModelItem? {
        guard let identity = UninstallerSupport.fileIdentity(at: url) else { return nil }
        let measurement = SpaceInventory.measuredSize(of: url, cancellation: cancellation)
        guard cancellation?.isCancelled != true, measurement.denials.isEmpty else { return nil }
        return LocalModelItem(
            provider: provider,
            displayName: displayName,
            url: url,
            size: measurement.size,
            fileIdentity: identity
        )
    }

    // MARK: - Ollama Discovery & Manifest Parsing

    private struct ParsedOllamaManifest {
        let url: URL
        let physicalPath: String
        let relativeComponents: [String]
        let blobNames: [String]
        let fileIdentity: UninstallerSupport.FileIdentity
    }

    private struct OllamaManifestPayload: Decodable {
        struct Descriptor: Decodable {
            let digest: String
        }

        let config: Descriptor?
        let layers: [Descriptor]?
    }

    private enum OllamaManifestReadOutcome {
        case absent
        case failed
        case loaded(manifests: [ParsedOllamaManifest], blobsRoot: URL, blobsRootExists: Bool)
    }

    private static func discoverOllama(
        homeURL: URL,
        rawHome: String,
        cancellation: CleanerSupport.ScanCancellation?
    ) -> ProviderDiscoveryOutput {
        switch loadOllamaManifests(homeURL: homeURL, rawHome: rawHome, cancellation: cancellation) {
        case .absent:
            return ProviderDiscoveryOutput(items: [], failed: false)
        case .failed:
            if cancellation?.isCancelled == true {
                return ProviderDiscoveryOutput(items: [], failed: false)
            }
            return ProviderDiscoveryOutput(items: [], failed: true)
        case .loaded(let manifests, let blobsRoot, let blobsRootExists):
            guard !manifests.isEmpty else {
                return ProviderDiscoveryOutput(items: [], failed: false)
            }

            var refCounts: [String: Int] = [:]
            for manifest in manifests {
                for blobName in Set(manifest.blobNames) {
                    refCounts[blobName, default: 0] += 1
                }
            }

            var measuredBlobSizes: [String: Int64] = [:]
            var items: [LocalModelItem] = []
            for manifest in manifests {
                if cancellation?.isCancelled == true { break }
                let distinctBlobs = Set(manifest.blobNames)
                let sharedCount = distinctBlobs.filter { (refCounts[$0] ?? 0) > 1 }.count

                var exclusiveURLs: [URL] = []
                var blobIdentities: [String: UninstallerSupport.FileIdentity] = [:]
                var blobSizes: [String: Int64] = [:]
                var totalExclusiveSize: Int64 = 0

                if blobsRootExists {
                    for blobName in distinctBlobs.sorted() {
                        guard let blobURL = containedBlobURL(named: blobName, in: blobsRoot),
                              !isProtectedPath(blobURL, home: rawHome),
                              let info = lstatInfo(at: blobURL),
                              !isSymlink(info),
                              isRegularFile(info),
                              let blobIdentity = UninstallerSupport.fileIdentity(at: blobURL) else {
                            continue
                        }
                        if measuredBlobSizes[blobName] == nil {
                            let measurement = SpaceInventory.measuredSize(of: blobURL, cancellation: cancellation)
                            guard cancellation?.isCancelled != true, measurement.denials.isEmpty else {
                                return ProviderDiscoveryOutput(items: [], failed: cancellation?.isCancelled != true)
                            }
                            measuredBlobSizes[blobName] = measurement.size
                        }
                        blobIdentities[blobURL.path] = blobIdentity
                        blobSizes[blobName] = measuredBlobSizes[blobName]
                        guard refCounts[blobName] == 1 else { continue }
                        exclusiveURLs.append(blobURL)
                        totalExclusiveSize += measuredBlobSizes[blobName, default: 0]
                    }
                }

                items.append(LocalModelItem(
                    provider: .ollama,
                    displayName: ollamaDisplayName(for: manifest.relativeComponents),
                    url: manifest.url,
                    size: totalExclusiveSize,
                    fileIdentity: manifest.fileIdentity,
                    exclusiveBlobURLs: exclusiveURLs,
                    sharedBlobCount: sharedCount,
                    ollamaBlobNames: distinctBlobs,
                    blobIdentities: blobIdentities,
                    ollamaBlobSizes: blobSizes
                ))
            }

            return ProviderDiscoveryOutput(items: items, failed: false)
        }
    }

    private static func loadOllamaManifests(
        homeURL: URL,
        rawHome: String,
        cancellation: CleanerSupport.ScanCancellation? = nil
    ) -> OllamaManifestReadOutcome {
        let manifestsChain = ollamaManifestsRootChain(under: homeURL)
        let manifestsRoot: URL
        let manifestsDevice: dev_t
        switch validateDirectoryChain(manifestsChain, homeURL: homeURL) {
        case .absent:
            return .absent
        case .failed:
            return .failed
        case .present(let root, let device):
            manifestsRoot = root
            manifestsDevice = device
        }

        let blobsRoot = homeURL.appendingPathComponent(".ollama/models/blobs", isDirectory: true).standardizedFileURL
        var blobsRootExists = false
        if let blobsInfo = lstatInfo(at: blobsRoot) {
            guard !isSymlink(blobsInfo),
                  isDirectory(blobsInfo),
                  let physicalBlobsRoot = physicalURL(blobsRoot),
                  physicalBlobsRoot.resolvingSymlinksInPath().standardizedFileURL.path == physicalBlobsRoot.path,
                  SpaceInventory.device(of: blobsRoot) == SpaceInventory.device(of: homeURL),
                  isDirectoryReadable(at: blobsRoot) else {
                return .failed
            }
            blobsRootExists = true
        } else if errno != ENOENT {
            return .failed
        }

        guard let manifestFiles = collectManifestFiles(
            in: manifestsRoot,
            rootDevice: manifestsDevice,
            rawHome: rawHome,
            cancellation: cancellation
        ) else {
            return .failed
        }

        var parsed: [ParsedOllamaManifest] = []
        let baseComponentCount = manifestsRoot.pathComponents.count

        for fileURL in manifestFiles {
            if cancellation?.isCancelled == true { return .failed }
            guard let identity = UninstallerSupport.fileIdentity(at: fileURL),
                  let blobNames = readOllamaBlobNames(at: fileURL, identity: identity) else {
                return .failed
            }

            let relative = Array(fileURL.standardizedFileURL.pathComponents.dropFirst(baseComponentCount))
            guard !relative.isEmpty else { return .failed }
            parsed.append(ParsedOllamaManifest(
                url: fileURL.standardizedFileURL,
                physicalPath: physicalURL(fileURL)?.path ?? fileURL.standardizedFileURL.path,
                relativeComponents: relative,
                blobNames: blobNames,
                fileIdentity: identity
            ))
        }

        return .loaded(manifests: parsed, blobsRoot: blobsRoot, blobsRootExists: blobsRootExists)
    }

    private static func collectManifestFiles(
        in directory: URL,
        rootDevice: dev_t,
        rawHome: String,
        cancellation: CleanerSupport.ScanCancellation?
    ) -> [URL]? {
        guard let entries = sortedDirectoryEntries(at: directory) else { return nil }
        var files: [URL] = []

        for entry in entries {
            if cancellation?.isCancelled == true { return nil }
            guard let info = lstatInfo(at: entry) else { return nil }

            if entry.lastPathComponent == ".DS_Store" {
                if isSymlink(info) { return nil }
                continue
            }

            guard !isSymlink(info), !isProtectedPath(entry, home: rawHome) else {
                return nil
            }

            if isDirectory(info) {
                guard SpaceInventory.device(of: entry) == rootDevice,
                      let nested = collectManifestFiles(
                          in: entry,
                          rootDevice: rootDevice,
                          rawHome: rawHome,
                          cancellation: cancellation
                      ) else {
                    return nil
                }
                files.append(contentsOf: nested)
            } else if isRegularFile(info) {
                files.append(entry)
            } else {
                return nil
            }
        }
        return files
    }

    private static func validatedBlobNames(from payload: OllamaManifestPayload) -> [String]? {
        var names: [String] = []
        if let config = payload.config {
            guard let blobName = parseDigest(config.digest) else { return nil }
            names.append(blobName)
        }
        if let layers = payload.layers {
            for layer in layers {
                guard let blobName = parseDigest(layer.digest) else { return nil }
                names.append(blobName)
            }
        }
        guard !names.isEmpty else { return nil }
        return names
    }

    private static func readOllamaBlobNames(at url: URL,
                                           identity: UninstallerSupport.FileIdentity) -> [String]? {
        let maxManifestBytes = 8 * 1_024 * 1_024
        guard let fd = UninstallerSupport.openRemovalObject(url, allowUserLock: true) else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, isRegularFile(info),
              UninstallerSupport.FileIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino)) == identity,
              info.st_size <= maxManifestBytes,
              let data = try? file.read(upToCount: maxManifestBytes + 1), data.count <= maxManifestBytes,
              let payload = try? JSONDecoder().decode(OllamaManifestPayload.self, from: data)
        else { return nil }
        return validatedBlobNames(from: payload)
    }

    /// Parses `<algo>:<hex>` into `<algo>-<hex>` and rejects any non-digest
    /// characters, separators, or path-traversal sequences.
    private static func parseDigest(_ raw: String) -> String? {
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let algo = String(parts[0])
        let hex = String(parts[1])
        guard !algo.isEmpty, !hex.isEmpty else { return nil }

        let validAlgo = algo.unicodeScalars.allSatisfy {
            ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9")
        }
        let hasAlgoLetter = algo.unicodeScalars.contains { $0 >= "a" && $0 <= "z" }
        let validHex = hex.unicodeScalars.allSatisfy {
            ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") || ($0 >= "A" && $0 <= "F")
        }
        guard validAlgo, hasAlgoLetter, validHex else { return nil }
        return "\(algo)-\(hex.lowercased())"
    }

    private static func isValidBlobFilename(_ name: String) -> Bool {
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        return parseDigest("\(parts[0]):\(parts[1])") == name
    }

    private static func containedBlobURL(named blobName: String, in blobsRoot: URL) -> URL? {
        guard isValidBlobFilename(blobName) else { return nil }
        let root = blobsRoot.standardizedFileURL
        let candidate = root.appendingPathComponent(blobName, isDirectory: false).standardizedFileURL
        guard candidate.deletingLastPathComponent().path == root.path,
              candidate.lastPathComponent == blobName else {
            return nil
        }
        return candidate
    }

    private static func ollamaDisplayName(for relativeComponents: [String]) -> String {
        if relativeComponents.count == 4,
           relativeComponents[0] == "registry.ollama.ai",
           relativeComponents[1] == "library" {
            return "\(relativeComponents[2]):\(relativeComponents[3])"
        }
        var trimmed = relativeComponents
        if trimmed.first == "registry.ollama.ai" {
            trimmed.removeFirst()
        }
        guard trimmed.count >= 2 else {
            return trimmed.first ?? "ollama-model"
        }
        let tag = trimmed.removeLast()
        return "\(trimmed.joined(separator: "/")):\(tag)"
    }

    // MARK: - Removal Implementation

    private struct StandardRemovalOutcome {
        let movedItems: [LocalModelItem]
        let movedBytes: Int64
        let failedItems: [LocalModelFailure]
    }

    private static func removeStandardProviderItems(
        _ items: [LocalModelItem],
        provider: LocalModelProvider,
        home: String,
        activeProviders: () -> Set<LocalModelProvider>,
        trash: (URL) throws -> Void
    ) -> StandardRemovalOutcome {
        var movedItems: [LocalModelItem] = []
        var movedBytes: Int64 = 0
        var failedItems: [LocalModelFailure] = []

        for (index, item) in items.enumerated() {
            if activeProviders().contains(provider) {
                failedItems += items[index...].map { LocalModelFailure(item: $0, reason: .activeProvider) }
                break
            }
            if let failureReason = validateStandardItem(item, provider: provider, home: home) {
                failedItems.append(LocalModelFailure(item: item, reason: failureReason))
                continue
            }
            if activeProviders().contains(provider) {
                failedItems += items[index...].map { LocalModelFailure(item: $0, reason: .activeProvider) }
                break
            }

            do {
                try trash(item.url)
                movedItems.append(item)
                movedBytes += item.size
            } catch {
                failedItems.append(LocalModelFailure(item: item, reason: .trashFailed))
            }
        }

        return StandardRemovalOutcome(
            movedItems: movedItems,
            movedBytes: movedBytes,
            failedItems: failedItems
        )
    }

    private static func validateStandardItem(
        _ item: LocalModelItem,
        provider: LocalModelProvider,
        home: String
    ) -> LocalModelFailureReason? {
        if isProtectedPath(item.url, home: home) {
            return .protectedPath
        }
        guard let homeURL = validatedHomeURL(home) else {
            return .outsideAllowedRoot
        }

        let chain: [URL]
        switch provider {
        case .lmStudio:
            chain = lmStudioRootChain(under: homeURL)
        case .huggingFace:
            chain = huggingFaceRootChain(under: homeURL)
        case .ollama:
            return .outsideAllowedRoot
        }

        let root: URL
        let rootDevice: dev_t
        switch validateDirectoryChain(chain, homeURL: homeURL) {
        case .present(let dir, let device):
            root = dir
            rootDevice = device
        case .absent:
            return .outsideAllowedRoot
        case .failed:
            return .symbolicLinkDetected
        }

        guard let targetPhysical = physicalURL(item.url.standardizedFileURL) else {
            return .outsideAllowedRoot
        }
        guard isPathInside(targetPhysical.path, root: root.path),
              targetPhysical.path != root.path else {
            return .outsideAllowedRoot
        }

        let relativeDepth = targetPhysical.pathComponents.count - root.pathComponents.count
        switch provider {
        case .lmStudio:
            guard (1...2).contains(relativeDepth) else { return .outsideAllowedRoot }
        case .huggingFace:
            guard relativeDepth == 1,
                  targetPhysical.lastPathComponent.hasPrefix("models--") else {
                return .outsideAllowedRoot
            }
        case .ollama:
            return .outsideAllowedRoot
        }

        guard validateNoSymlinksAlongSubpath(from: root, to: targetPhysical) else {
            return .symbolicLinkDetected
        }
        guard targetPhysical.resolvingSymlinksInPath().standardizedFileURL.path == targetPhysical.path else {
            return .symbolicLinkDetected
        }

        guard let info = lstatInfo(at: targetPhysical), !isSymlink(info) else {
            return .symbolicLinkDetected
        }
        if provider == .huggingFace {
            guard isDirectory(info) else { return .outsideAllowedRoot }
        } else {
            guard isDirectory(info) || isRegularFile(info) else { return .outsideAllowedRoot }
        }
        guard SpaceInventory.device(of: targetPhysical) == rootDevice else {
            return .outsideAllowedRoot
        }
        guard let expectedIdentity = item.fileIdentity,
              UninstallerSupport.fileIdentity(at: targetPhysical) == expectedIdentity else {
            return .identityChanged
        }
        return nil
    }

    private struct ReadyOllamaItem {
        let item: LocalModelItem
        let manifest: ParsedOllamaManifest
    }

    private struct OllamaPreparation {
        let readyItems: [ReadyOllamaItem]
        let failedItems: [LocalModelFailure]
        let protectedBlobNames: Set<String>
        let blobsRoot: URL
        let blobsRootExists: Bool
    }

    private struct OllamaRemovalOutcome {
        let movedItems: [LocalModelItem]
        let movedBytes: Int64
        let failedItems: [LocalModelFailure]
        let aborted: Bool
        var partiallyMovedIDs: Set<String> = []
    }

    private static func prepareOllamaRemoval(
        _ items: [LocalModelItem],
        homeURL: URL,
        rawHome: String
    ) -> OllamaPreparation? {
        guard case .loaded(let allManifests, let blobsRoot, let blobsRootExists) =
            loadOllamaManifests(homeURL: homeURL, rawHome: rawHome) else {
            return nil
        }

        let manifestsRoot = homeURL
            .appendingPathComponent(".ollama/models/manifests", isDirectory: true)
            .standardizedFileURL
        let manifestsByPath = Dictionary(uniqueKeysWithValues: allManifests.map { ($0.physicalPath, $0) })

        var candidates: [ReadyOllamaItem] = []
        var failedItems: [LocalModelFailure] = []

        for item in items {
            if isProtectedPath(item.url, home: rawHome) {
                failedItems.append(LocalModelFailure(item: item, reason: .protectedPath))
                continue
            }
            guard let targetPhysical = physicalURL(item.url.standardizedFileURL),
                  isPathInside(targetPhysical.path, root: manifestsRoot.path),
                  targetPhysical.path != manifestsRoot.path else {
                failedItems.append(LocalModelFailure(item: item, reason: .outsideAllowedRoot))
                continue
            }
            guard validateNoSymlinksAlongSubpath(from: manifestsRoot, to: targetPhysical),
                  targetPhysical.resolvingSymlinksInPath().standardizedFileURL.path == targetPhysical.path,
                  let info = lstatInfo(at: targetPhysical),
                  !isSymlink(info),
                  isRegularFile(info) else {
                failedItems.append(LocalModelFailure(item: item, reason: .symbolicLinkDetected))
                continue
            }
            guard let expectedIdentity = item.fileIdentity,
                  UninstallerSupport.fileIdentity(at: targetPhysical) == expectedIdentity,
                  let diskManifest = manifestsByPath[targetPhysical.path],
                  diskManifest.fileIdentity == expectedIdentity,
                  Set(diskManifest.blobNames) == item.ollamaBlobNames else {
                failedItems.append(LocalModelFailure(item: item, reason: .identityChanged))
                continue
            }
            candidates.append(ReadyOllamaItem(item: item, manifest: diskManifest))
        }

        var selectedPaths = Set(candidates.map { $0.manifest.physicalPath })
        var protectedBlobNames = Set<String>()
        for manifest in allManifests where !selectedPaths.contains(manifest.physicalPath) {
            protectedBlobNames.formUnion(manifest.blobNames)
        }

        // Validate candidate blobs iteratively to a fixpoint: if one item's
        // blobs fail guard checks, keep that manifest and restore its blobs to
        // the protected set before finalizing the remaining items.
        var changed = true
        while changed {
            changed = false
            var surviving: [ReadyOllamaItem] = []
            for entry in candidates {
                let candidateBlobNames = Set(entry.manifest.blobNames).subtracting(protectedBlobNames)
                if let failureReason = validateOllamaBlobsForItem(
                    entry.item,
                    candidateBlobNames: candidateBlobNames,
                    blobsRoot: blobsRoot,
                    blobsRootExists: blobsRootExists,
                    rawHome: rawHome
                ) {
                    failedItems.append(LocalModelFailure(item: entry.item, reason: failureReason))
                    selectedPaths.remove(entry.manifest.physicalPath)
                    protectedBlobNames.formUnion(entry.manifest.blobNames)
                    changed = true
                } else {
                    surviving.append(entry)
                }
            }
            candidates = surviving
        }

        return OllamaPreparation(
            readyItems: candidates,
            failedItems: failedItems,
            protectedBlobNames: protectedBlobNames,
            blobsRoot: blobsRoot,
            blobsRootExists: blobsRootExists
        )
    }

    private static func validateOllamaBlobsForItem(
        _ item: LocalModelItem,
        candidateBlobNames: Set<String>,
        blobsRoot: URL,
        blobsRootExists: Bool,
        rawHome: String
    ) -> LocalModelFailureReason? {
        let canonicalIdentities = canonicalBlobIdentityLookup(
            item.blobIdentities,
            blobsRoot: blobsRoot
        )

        var urlsToCheck: [URL] = []
        for blobName in candidateBlobNames {
            if blobsRootExists {
                guard let url = containedBlobURL(named: blobName, in: blobsRoot) else {
                    return .outsideAllowedRoot
                }
                urlsToCheck.append(url)
            }
        }
        for rawURL in item.exclusiveBlobURLs {
            urlsToCheck.append(rawURL.standardizedFileURL)
        }

        var checkedPaths: Set<String> = []
        for rawURL in urlsToCheck {
            guard let physicalBlob = physicalURL(rawURL) else {
                return .outsideAllowedRoot
            }
            guard checkedPaths.insert(physicalBlob.path).inserted else { continue }
            if isProtectedPath(physicalBlob, home: rawHome) {
                return .protectedPath
            }
            guard physicalBlob.deletingLastPathComponent().path == blobsRoot.path,
                  isValidBlobFilename(physicalBlob.lastPathComponent) else {
                return .outsideAllowedRoot
            }
            guard physicalBlob.resolvingSymlinksInPath().standardizedFileURL.path == physicalBlob.path else {
                return .symbolicLinkDetected
            }
            if let info = lstatInfo(at: physicalBlob) {
                guard !isSymlink(info) else { return .symbolicLinkDetected }
                guard isRegularFile(info) else { return .outsideAllowedRoot }
                let expectedIdentity = canonicalIdentities[physicalBlob.path]
                    ?? canonicalIdentities[rawURL.standardizedFileURL.path]
                    ?? canonicalIdentities[physicalBlob.lastPathComponent]
                if let expectedIdentity,
                   UninstallerSupport.fileIdentity(at: physicalBlob) != expectedIdentity {
                    return .identityChanged
                }
            } else if errno != ENOENT {
                return .outsideAllowedRoot
            }
        }
        return nil
    }

    private static func canonicalBlobIdentityLookup(
        _ rawIdentities: [String: UninstallerSupport.FileIdentity],
        blobsRoot: URL
    ) -> [String: UninstallerSupport.FileIdentity] {
        var lookup: [String: UninstallerSupport.FileIdentity] = [:]
        for (rawKey, identity) in rawIdentities {
            let rawURL = URL(fileURLWithPath: rawKey).standardizedFileURL
            lookup[rawURL.path] = identity
            if let physicalKeyURL = physicalURL(rawURL) {
                lookup[physicalKeyURL.path] = identity
                if physicalKeyURL.deletingLastPathComponent().path == blobsRoot.path {
                    lookup[physicalKeyURL.lastPathComponent] = identity
                }
            }
        }
        return lookup
    }

    private static func removeOllamaBatch(
        _ items: [LocalModelItem],
        home: String,
        activeProviders: () -> Set<LocalModelProvider>,
        trash: (URL) throws -> Void
    ) -> OllamaRemovalOutcome {
        if activeProviders().contains(.ollama) {
            let failures = items.map { LocalModelFailure(item: $0, reason: .activeProvider) }
            return OllamaRemovalOutcome(movedItems: [], movedBytes: 0, failedItems: failures, aborted: true)
        }
        guard let homeURL = validatedHomeURL(home),
              let prep = prepareOllamaRemoval(items, homeURL: homeURL, rawHome: home) else {
            let failures = items.map { LocalModelFailure(item: $0, reason: .manifestUnreadableOrCorrupt) }
            return OllamaRemovalOutcome(movedItems: [], movedBytes: 0, failedItems: failures, aborted: true)
        }

        var failedItems = prep.failedItems
        var protectedBlobNames = prep.protectedBlobNames
        var trashedManifests: [ReadyOllamaItem] = []

        for (index, entry) in prep.readyItems.enumerated() {
            if activeProviders().contains(.ollama) {
                for pending in prep.readyItems[index...] {
                    failedItems.append(LocalModelFailure(item: pending.item, reason: .activeProvider))
                    protectedBlobNames.formUnion(pending.manifest.blobNames)
                }
                break
            }

            let manifestURL = entry.item.url
            guard let physicalManifest = physicalURL(manifestURL),
                  let manifestPath = UninstallerSupport.physicalRemovalURL(physicalManifest)?.path,
                  UninstallerSupport.resolvedExistingPath(manifestPath) == manifestPath,
                  let info = lstatInfo(at: physicalManifest),
                  !isSymlink(info),
                  isRegularFile(info),
                  let identity = entry.item.fileIdentity,
                  let blobNames = readOllamaBlobNames(at: physicalManifest, identity: identity),
                  Set(blobNames) == entry.item.ollamaBlobNames else {
                failedItems.append(LocalModelFailure(item: entry.item, reason: .identityChanged))
                protectedBlobNames.formUnion(entry.manifest.blobNames)
                continue
            }

            do {
                try trash(manifestURL)
                trashedManifests.append(entry)
            } catch {
                failedItems.append(LocalModelFailure(item: entry.item, reason: .trashFailed))
                protectedBlobNames.formUnion(entry.manifest.blobNames)
            }
        }

        var blobFailures: [String: LocalModelFailureReason] = [:]
        var totalMovedBlobBytes: Int64 = 0

        if prep.blobsRootExists {
            var expectedBlobIdentities: [String: UninstallerSupport.FileIdentity] = [:]
            for entry in trashedManifests {
                let lookup = canonicalBlobIdentityLookup(
                    entry.item.blobIdentities,
                    blobsRoot: prep.blobsRoot
                )
                for (key, identity) in lookup {
                    expectedBlobIdentities[key] = identity
                }
            }

            var blobsToTrash: Set<String> = []
            for entry in trashedManifests {
                blobsToTrash.formUnion(Set(entry.manifest.blobNames).subtracting(protectedBlobNames))
            }

            for blobName in blobsToTrash.sorted() {
                guard let blobURL = containedBlobURL(named: blobName, in: prep.blobsRoot),
                      let expectedIdentity = expectedBlobIdentities[blobURL.path] else { continue }
                guard !activeProviders().contains(.ollama) else {
                    blobFailures[blobName] = .activeProvider
                    continue
                }
                guard case .loaded(let currentManifests, _, let blobsExist) =
                    loadOllamaManifests(homeURL: homeURL, rawHome: home) else {
                    blobFailures[blobName] = .manifestUnreadableOrCorrupt
                    continue
                }
                guard blobsExist,
                      !currentManifests.contains(where: { $0.blobNames.contains(blobName) }) else { continue }
                guard let info = lstatInfo(at: blobURL) else {
                    if errno != ENOENT {
                        blobFailures[blobName] = .trashFailed
                    }
                    continue
                }
                guard !isSymlink(info), isRegularFile(info),
                      let blobPath = UninstallerSupport.physicalRemovalURL(blobURL)?.path,
                      UninstallerSupport.resolvedExistingPath(blobPath) == blobPath else {
                    blobFailures[blobName] = .symbolicLinkDetected
                    continue
                }
                let blobSize = SpaceInventory.measuredSize(of: blobURL).size
                guard !activeProviders().contains(.ollama) else {
                    blobFailures[blobName] = .activeProvider
                    continue
                }
                guard UninstallerSupport.resolvedExistingPath(blobPath) == blobPath,
                      UninstallerSupport.fileIdentity(at: blobURL) == expectedIdentity else {
                    blobFailures[blobName] = .identityChanged
                    continue
                }
                do {
                    try trash(blobURL)
                    totalMovedBlobBytes += blobSize
                } catch {
                    blobFailures[blobName] = .trashFailed
                }
            }
        }

        var movedItems: [LocalModelItem] = []
        var partiallyMovedIDs: Set<String> = []
        for entry in trashedManifests {
            let entryReclaimed = Set(entry.manifest.blobNames).subtracting(protectedBlobNames)
            let reasons = entryReclaimed.compactMap { blobFailures[$0] }
            if let reason = reasons.contains(.activeProvider) ? .activeProvider : reasons.sorted(by: { $0.rawValue < $1.rawValue }).first {
                partiallyMovedIDs.insert(entry.item.id)
                failedItems.append(LocalModelFailure(item: entry.item, reason: reason))
            } else {
                movedItems.append(entry.item)
            }
        }

        return OllamaRemovalOutcome(
            movedItems: movedItems,
            movedBytes: totalMovedBlobBytes,
            failedItems: failedItems,
            aborted: false,
            partiallyMovedIDs: partiallyMovedIDs
        )
    }

    // MARK: - Filesystem & Path Helpers

    private enum ChainState {
        case absent
        case failed
        case present(url: URL, device: dev_t)
    }

    private static func lmStudioRootChain(under homeURL: URL) -> [URL] {
        [
            homeURL.appendingPathComponent(".lmstudio", isDirectory: true).standardizedFileURL,
            homeURL.appendingPathComponent(".lmstudio/models", isDirectory: true).standardizedFileURL,
        ]
    }

    private static func huggingFaceRootChain(under homeURL: URL) -> [URL] {
        [
            homeURL.appendingPathComponent(".cache", isDirectory: true).standardizedFileURL,
            homeURL.appendingPathComponent(".cache/huggingface", isDirectory: true).standardizedFileURL,
            homeURL.appendingPathComponent(".cache/huggingface/hub", isDirectory: true).standardizedFileURL,
        ]
    }

    private static func ollamaManifestsRootChain(under homeURL: URL) -> [URL] {
        [
            homeURL.appendingPathComponent(".ollama", isDirectory: true).standardizedFileURL,
            homeURL.appendingPathComponent(".ollama/models", isDirectory: true).standardizedFileURL,
            homeURL.appendingPathComponent(".ollama/models/manifests", isDirectory: true).standardizedFileURL,
        ]
    }

    private static func validatedHomeURL(_ home: String) -> URL? {
        guard !home.isEmpty else { return nil }
        let rawURL = URL(fileURLWithPath: home, isDirectory: true).standardizedFileURL
        guard let physicalHome = physicalURL(rawURL),
              let info = lstatInfo(at: physicalHome),
              !isSymlink(info),
              isDirectory(info),
              physicalHome.resolvingSymlinksInPath().standardizedFileURL.path == physicalHome.path else {
            return nil
        }
        return physicalHome
    }

    private static func validateDirectoryChain(_ chain: [URL], homeURL: URL) -> ChainState {
        guard let homeDevice = SpaceInventory.device(of: homeURL) else { return .failed }
        var lastURL = homeURL
        var lastDevice = homeDevice

        for dirURL in chain {
            guard let info = lstatInfo(at: dirURL) else {
                return errno == ENOENT ? .absent : .failed
            }
            guard !isSymlink(info),
                  isDirectory(info),
                  let physicalDir = physicalURL(dirURL),
                  physicalDir.resolvingSymlinksInPath().standardizedFileURL.path == physicalDir.path,
                  let dirDevice = SpaceInventory.device(of: dirURL),
                  dirDevice == homeDevice else {
                return .failed
            }
            lastURL = dirURL
            lastDevice = dirDevice
        }
        return .present(url: lastURL, device: lastDevice)
    }

    private static func validateNoSymlinksAlongSubpath(from root: URL, to target: URL) -> Bool {
        var current = target.standardizedFileURL
        let standardizedRoot = root.standardizedFileURL
        guard isPathInside(current.path, root: standardizedRoot.path) else { return false }

        while current.path.count >= standardizedRoot.path.count {
            guard let info = lstatInfo(at: current), !isSymlink(info) else {
                return false
            }
            if current.path == standardizedRoot.path {
                return true
            }
            let parent = current.deletingLastPathComponent().standardizedFileURL
            guard parent.path != current.path else { return false }
            current = parent
        }
        return false
    }

    /// Resolves only macOS's fixed `/var` and `/tmp` root aliases into `/private/...`
    /// after verifying their ownership and target; arbitrary symlinks remain rejected.
    private static func physicalURL(_ url: URL) -> URL? {
        let path = url.standardizedFileURL.path
        for name in ["var", "tmp"] where path == "/" + name || path.hasPrefix("/" + name + "/") {
            let alias = "/" + name
            let physical = "/private/" + name
            var link = stat()
            var resolved = stat()
            var destination = stat()
            var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
            let length = readlink(alias, &buffer, buffer.count)
            guard length > 0, length < buffer.count,
                  lstat(alias, &link) == 0, (link.st_mode & S_IFMT) == S_IFLNK,
                  link.st_uid == 0,
                  stat(alias, &resolved) == 0, lstat(physical, &destination) == 0,
                  (destination.st_mode & S_IFMT) == S_IFDIR,
                  resolved.st_dev == destination.st_dev, resolved.st_ino == destination.st_ino else {
                return nil
            }
            let target = String(decoding: buffer.prefix(length).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            guard target == "private/" + name || target == physical else { return nil }
            return URL(fileURLWithPath: physical + path.dropFirst(alias.count)).standardizedFileURL
        }
        return url.standardizedFileURL
    }

    private static func deduplicatedSelectedItems(from items: [LocalModelItem]) -> [LocalModelItem] {
        var seen: Set<String> = []
        var result: [LocalModelItem] = []
        for item in items where item.include {
            let key = "\(item.provider.rawValue):\(physicalURL(item.url)?.path ?? item.url.standardizedFileURL.path)"
            if seen.insert(key).inserted {
                result.append(item)
            }
        }
        return result
    }

    private static func sortedDirectoryEntries(at url: URL) -> [URL]? {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return nil
        }
        return entries.sorted { $0.path < $1.path }
    }

    private static func isDirectoryReadable(at url: URL) -> Bool {
        sortedDirectoryEntries(at: url) != nil
    }

    private static func lstatInfo(at url: URL) -> stat? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return info
    }

    private static func isSymlink(_ info: stat) -> Bool {
        (info.st_mode & S_IFMT) == S_IFLNK
    }

    private static func isDirectory(_ info: stat) -> Bool {
        (info.st_mode & S_IFMT) == S_IFDIR
    }

    private static func isRegularFile(_ info: stat) -> Bool {
        (info.st_mode & S_IFMT) == S_IFREG
    }

    private static func isPathInside(_ path: String, root: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }

    private static func isProtectedMarkerSubpath(_ lowercasedPath: String) -> Bool {
        let protectedSubstrings = [
            "/library/application support/cursor",
            "/library/application support/claude/vm_bundles",
            "/library/application support/claude",
            "/library/developer/coresimulator/devices",
            "/library/developer/coresimulator",
            "/library/application support/hexa",
            "/library/application support/io.github.pauloborini.hexa",
            "/library/application support/io.github.pauloborini.hexa.dev",
            "/library/caches/io.github.pauloborini.hexa",
            "/library/caches/io.github.pauloborini.hexa.dev",
            "/library/containers/io.github.pauloborini.hexa",
            "/library/containers/io.github.pauloborini.hexa.dev",
            "/library/group containers/io.github.pauloborini.hexa",
            "/library/group containers/io.github.pauloborini.hexa.dev",
            "/library/httpstorages/io.github.pauloborini.hexa",
            "/library/httpstorages/io.github.pauloborini.hexa.dev",
            "/library/logs/io.github.pauloborini.hexa",
            "/library/logs/io.github.pauloborini.hexa.dev",
            "/library/preferences/io.github.pauloborini.hexa.plist",
            "/library/preferences/io.github.pauloborini.hexa.dev.plist",
        ]
        for marker in protectedSubstrings {
            if lowercasedPath.hasSuffix(marker) || lowercasedPath.contains(marker + "/") {
                return true
            }
        }
        return false
    }

    private static func isCriticalRoot(_ lowercasedPath: String, homeBases: Set<String>) -> Bool {
        let osRoots: Set<String> = [
            "/", "/applications", "/library", "/system", "/users",
            "/usr", "/bin", "/sbin", "/etc", "/var", "/private", "/opt", "/volumes",
        ]
        if osRoots.contains(lowercasedPath) { return true }

        let userRoots = [
            "", "/library", "/library/application support", "/library/caches",
            "/documents", "/desktop", "/downloads", "/pictures", "/music", "/movies",
            "/.trash", "/.lmstudio", "/.lmstudio/models",
            "/.cache", "/.cache/huggingface", "/.cache/huggingface/hub",
            "/.ollama", "/.ollama/models", "/.ollama/models/manifests", "/.ollama/models/blobs",
        ]
        for base in homeBases {
            for suffix in userRoots where lowercasedPath == base + suffix {
                return true
            }
        }
        return false
    }
}
