// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import Foundation

/// Everything the app update check decides, with no file system, no network
/// and no processes: version comparison, which findings are real, how the
/// the sources are merged and when the next background check is due. Kept
/// pure so `./build.sh --test` can pin the rules that matter.
enum AppUpdatesSupport {

    // MARK: - Model

    /// Where a pending update comes from, which is also what the app can do
    /// about it: the package manager can install it right here, the store
    /// can only be opened, and an online finding opens the installed app.
    enum Source: String, Hashable {
        case packageManager
        case appStore
        case onlineCatalog

        fileprivate var sortOrder: Int {
            switch self {
            case .packageManager: return 0
            case .appStore: return 1
            case .onlineCatalog: return 2
            }
        }
    }

    struct Item: Identifiable, Hashable {
        let id: String
        let source: Source
        /// Name as the person knows it, from the app bundle when there is one.
        let name: String
        let installedVersion: String
        let latestVersion: String
        /// Package token, present only for package-manager rows.
        let token: String?
        /// Path of the app bundle this row stands for, when one was matched.
        let bundlePath: String?
        /// Store page for this app, present only for store rows.
        let storePage: String?
        /// Stable across sources, app renames and settings restores on another Mac.
        var bundleID: String? = nil
        /// Brew kind of the package row (formula = CLI tool, cask = app),
        /// so a formula never shares an ID or a command with a same-named cask.
        var packageKind: HomebrewPackageKind? = nil
        /// O número de build do feed pode ser diferente da versão exibida.
        var targetBuild: String? = nil

        var canInstallInPlace: Bool { source == .packageManager && token != nil }
        var isSelectable: Bool { source != .onlineCatalog }
        var versionSummary: String { "\(installedVersion) → \(latestVersion)" }
    }

    /// An installed app as the scanner sees it.
    struct InstalledApp: Hashable {
        let name: String
        let bundleID: String
        let path: String
        let version: String
        let isFromAppStore: Bool
        var buildVersion: String = ""
        var storeID: String? = nil
        var updateFeed: AppUpdateFeedSupport.Feed? = nil
    }

    /// One app's current version in the store.
    struct StoreEntry: Hashable {
        let bundleID: String
        let version: String
        let minimumOSVersion: String?
        let page: String?
    }

    /// The small, stable subset of one public catalog entry needed to match
    /// an installed bundle without treating that catalog as installation
    /// ownership.
    struct CatalogEntry: Hashable {
        let token: String
        let version: String
        let appNames: [String]
        let bundleIDs: [String]
        let minimumOSVersions: [String]
        let exactOSVersions: [String]
        let hasUnsupportedOSConstraint: Bool
    }

    // MARK: - Update rules

    /// One choice per app: skip exactly this release, or stop checking until removed.
    /// Names are display metadata; neither a path nor a source-specific row ID is portable.
    struct UpdateRule: Codable, Identifiable, Equatable {
        let bundleID: String
        let name: String
        let version: String?

        var id: String { bundleID }

        func hides(_ item: Item) -> Bool {
            guard item.bundleID == bundleID else { return false }
            guard let version else { return true }
            return versionCore(version) == versionCore(item.latestVersion)
        }
    }

    static func decodedRules(_ raw: String?) -> [UpdateRule] {
        guard let data = raw?.data(using: .utf8),
              let rules = try? JSONDecoder().decode([UpdateRule].self, from: data) else { return [] }
        var seen = Set<String>()
        return rules.filter { rule in
            !rule.bundleID.isEmpty && !rule.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && rule.bundleID.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
                && !rule.bundleID.contains("/")
                && (rule.version.map { !isUncomparable($0) } ?? true)
                && seen.insert(rule.bundleID).inserted
        }
    }

    static func encodedRules(_ rules: [UpdateRule]) -> String? {
        (try? JSONEncoder().encode(rules)).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func checkedApps(_ apps: [InstalledApp], rules: [UpdateRule]) -> [InstalledApp] {
        let excluded = Set(rules.filter { $0.version == nil }.map(\.bundleID))
        return apps.filter { !excluded.contains($0.bundleID) }
    }

    static func visibleItems(_ items: [Item], rules: [UpdateRule]) -> [Item] {
        items.filter { item in !rules.contains { $0.hides(item) } }
    }

    // MARK: - Version comparison

    /// Package versions carry a revision after a comma ("3.5.262,260717d");
    /// only the part in front of it lines up with what an app bundle reports.
    static func versionCore(_ version: String) -> String {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        var comparable = trimmed
        if (comparable.first == "v" || comparable.first == "V"),
           comparable.dropFirst().first?.isNumber == true {
            comparable.removeFirst()
        }
        guard let comma = comparable.firstIndex(of: ",") else { return comparable }
        return String(comparable[comparable.startIndex..<comma])
    }

    /// Versions that carry no version at all. A package pinned to "latest"
    /// has no number to compare, so it can never be reported honestly as an
    /// update and is left out instead of nagging forever. A core without
    /// any digit ("-", "unknown" and other unreported shapes) carries no
    /// orderable version either: comparing it can only follow the text
    /// tie-break, which invents a newer or an older verdict.
    static func isUncomparable(_ version: String) -> Bool {
        let value = versionCore(version).lowercased()
        return value.isEmpty || value == "latest"
            || !value.contains(where: { $0.isASCII && $0.isNumber })
    }

    /// Whether a catalog or installed version can be compared honestly at
    /// all. Beyond carrying no version (see isUncomparable), every
    /// dot-separated component of the core must carry a digit: an empty
    /// or digit-less component ("1..2", "1.-.2", "1.unknown.2") is a
    /// placeholder standing where a number belongs, and ordering by the
    /// parts around it would shift the comparison. Versions whose
    /// components all carry digits ("1.2.3-beta2", "2024-01-15") still
    /// compare by the usual numeric rules.
    static func isComparableCatalogVersion(_ version: String) -> Bool {
        let core = versionCore(version)
        guard !isUncomparable(core) else { return false }
        return core.split(separator: ".", omittingEmptySubsequences: false)
            .allSatisfy { $0.contains(where: { $0.isASCII && $0.isNumber }) }
    }

    /// Numeric-aware comparison: each dot-separated part is compared as a
    /// number when both sides are digits, so 130 beats 129 and leading zeros
    /// do not lie. A shorter version only loses when the extra parts are not
    /// all zero, so "1.2" and "1.2.0" are the same release.
    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = parts(of: lhs)
        let right = parts(of: rhs)
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : ""
            let b = index < right.count ? right[index] : ""
            let result = comparePart(a, b)
            if result != .orderedSame { return result }
        }
        return .orderedSame
    }

    static func isNewer(_ candidate: String, than installed: String) -> Bool {
        compare(versionCore(candidate), versionCore(installed)) == .orderedDescending
    }

    private static func parts(of version: String) -> [String] {
        let isSeparator: (Character) -> Bool = { !$0.isLetter && !$0.isNumber }
        let raw = version.split(whereSeparator: isSeparator)
        // A Go pseudo-version, "<release>-[<tag>.]0.<yyyymmddhhmmss>-<12 hex>",
        // is a snapshot built before <release>: it sorts as a dev stage of
        // that release, ordered by its timestamp.
        if raw.count >= 4, let hyphen = version.firstIndex(of: "-"), hyphen != version.startIndex,
           let hash = raw.last, hash.count == 12, looksLikeCommitHash(hash), version.hasSuffix("-" + hash),
           raw[raw.count - 2].count == 14, raw[raw.count - 2].allSatisfy(\.isASCII), raw[raw.count - 2].allSatisfy(\.isNumber),
           raw[raw.count - 3] == "0" {
            return version[..<hyphen].split(whereSeparator: isSeparator).map(String.init)
                + ["dev", String(raw[raw.count - 2])]
        }
        // Build metadata after "+" that carries a commit hash names a build
        // of the release in front of it: "3.14.31833+next.a165b2eb0a" is
        // 3.14.31833. Without a hash it stays, since "+105" is a build
        // counter some apps and casks bump on every release.
        var precedence = Substring(version)
        if let plus = version.firstIndex(of: "+"), plus != version.startIndex,
           version[version.index(after: plus)...].split(whereSeparator: isSeparator).contains(where: looksLikeCommitHash) {
            precedence = version[..<plus]
        }
        var result: [String] = []
        for (index, part) in precedence.split(whereSeparator: isSeparator).enumerated() {
            // A commit hash names a build of the release in front of it,
            // never a newer release, and whatever follows it identifies that
            // same build: "1.52.3-5a9d8d20" is 1.52.3.
            if index > 0, looksLikeCommitHash(part) { break }
            // "3b2" is the second beta of release 3: its tag becomes a part
            // of its own, so it sorts exactly like "3-b2".
            let number = part.prefix(while: \.isNumber)
            let tag = part.dropFirst(number.count)
            if !number.isEmpty, !tag.isEmpty, preReleaseRank(of: String(tag)) != nil {
                result += [String(number), String(tag)]
            } else {
                result.append(String(part))
            }
        }
        return result
    }

    private static func comparePart(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let leftDigits = lhs.allSatisfy(\.isNumber) && !lhs.isEmpty
        let rightDigits = rhs.allSatisfy(\.isNumber) && !rhs.isEmpty
        if leftDigits && rightDigits {
            return compareDigits(lhs, rhs)
        }
        // A missing part counts as zero, so "1.2" equals "1.2.0" but loses
        // to "1.2.1"; a missing part against a word loses (1.2 < 1.2beta is
        // never claimed, the word side simply wins the tie-break).
        // A pre-release tag in its own part is the exception: it comes
        // before the release it is attached to, so "1.2.3-beta.2" loses to
        // "1.2.3".
        if lhs.isEmpty {
            if preReleaseRank(of: rhs) != nil { return .orderedDescending }
            return rightDigits && stripLeadingZeros(rhs).isEmpty ? .orderedSame : .orderedAscending
        }
        if rhs.isEmpty {
            if preReleaseRank(of: lhs) != nil { return .orderedAscending }
            return leftDigits && stripLeadingZeros(lhs).isEmpty ? .orderedSame : .orderedDescending
        }
        if lhs == rhs { return .orderedSame }
        // "9a" against "10" must never fall to plain text, where "9…" would
        // outrank "10": the number in front decides first. With the numbers
        // tied, the bare part is the release and the suffixed one is what
        // came before it, so "5" beats "5beta".
        let leftNumber = String(lhs.prefix(while: \.isNumber))
        let rightNumber = String(rhs.prefix(while: \.isNumber))
        if leftNumber.isEmpty != rightNumber.isEmpty {
            return leftNumber.isEmpty ? .orderedAscending : .orderedDescending
        }
        if !leftNumber.isEmpty {
            let numbers = compareDigits(leftNumber, rightNumber)
            if numbers != .orderedSame { return numbers }
            let leftBare = leftNumber.count == lhs.count
            let rightBare = rightNumber.count == rhs.count
            if leftBare != rightBare {
                return leftBare ? .orderedDescending : .orderedAscending
            }
        }
        // The text tie-break folds case, so two spellings of one release are
        // equal here. Returning descending for both directions made the
        // result antisymmetric and left isNewer true against itself.
        let left = lhs.lowercased(), right = rhs.lowercased()
        if left == right { return .orderedSame }
        return compareAlphanumericRuns(left, right)
    }

    private static func compareAlphanumericRuns(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let leftRuns = alphanumericRuns(of: lhs)
        let rightRuns = alphanumericRuns(of: rhs)
        for index in 0..<min(leftRuns.count, rightRuns.count) {
            let segL = leftRuns[index]
            let segR = rightRuns[index]
            if segL.first?.isNumber == true, segR.first?.isNumber == true {
                let result = compareDigits(segL, segR)
                if result != .orderedSame { return result }
            } else if segL != segR {
                // Pre-release tags follow the release order, not the
                // alphabet: dev before alpha, alpha before beta, beta before
                // preview, preview before rc. Two spellings of one stage
                // ("a" and "alpha") are the same stage. Every stage comes
                // before any other word, so the order stays transitive
                // ("1.0-alpha" < "1.0-build" < "1.0-dev" would be a cycle).
                switch (preReleaseRanks[segL], preReleaseRanks[segR]) {
                case let (left?, right?):
                    if left == right { continue }
                    return left < right ? .orderedAscending : .orderedDescending
                case (.some, nil):
                    return .orderedAscending
                case (nil, .some):
                    return .orderedDescending
                case (nil, nil):
                    return segL < segR ? .orderedAscending : .orderedDescending
                }
            }
        }
        if leftRuns.count != rightRuns.count {
            return leftRuns.count < rightRuns.count ? .orderedAscending : .orderedDescending
        }
        return .orderedSame
    }

    /// A short or full commit hash: at least seven hexadecimal characters
    /// mixing letters and digits. All-digit parts stay build numbers.
    private static func looksLikeCommitHash(_ part: Substring) -> Bool {
        part.count >= 7
            && part.allSatisfy(\.isHexDigit)
            && part.contains(where: \.isLetter)
            && part.contains(where: \.isNumber)
    }

    /// Pre-release stages, lowercased, in the order a release goes through
    /// them. Stages sharing a rank are spellings of the same stage.
    private static let preReleaseRanks: [String: Int] = [
        "dev": 0, "nightly": 0, "canary": 0, "snapshot": 0,
        "a": 1, "alpha": 1,
        "b": 2, "beta": 2, "ea": 2,
        "pre": 3, "preview": 3,
        "rc": 4,
    ]

    /// The stage of a version part made of a pre-release tag, optionally
    /// followed by its number ("beta", "rc2", "Alpha10"); nil for anything
    /// else. The one-letter spellings count only with a number ("b4"): a
    /// bare letter is a revision ("2026b" before "2026d", "8.30a" before
    /// "8.30c"), not a stage.
    private static func preReleaseRank(of part: String) -> Int? {
        let tag = part.prefix(while: \.isLetter)
        let number = part.dropFirst(tag.count)
        guard !tag.isEmpty, number.allSatisfy(\.isNumber) else { return nil }
        guard tag.count > 1 || !number.isEmpty else { return nil }
        return preReleaseRanks[tag.lowercased()]
    }

    private static func alphanumericRuns(of value: String) -> [String] {
        var runs: [String] = []
        var current = ""
        var currentIsDigit: Bool?
        for char in value {
            let isDigit = char.isNumber
            if let previous = currentIsDigit, previous != isDigit {
                runs.append(current)
                current = String(char)
            } else {
                current.append(char)
            }
            currentIsDigit = isDigit
        }
        if !current.isEmpty {
            runs.append(current)
        }
        return runs
    }

    /// Compared as text after dropping leading zeros, so versions with more
    /// digits than an integer can hold still sort correctly.
    private static func compareDigits(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = stripLeadingZeros(lhs)
        let b = stripLeadingZeros(rhs)
        if a.count != b.count { return a.count < b.count ? .orderedAscending : .orderedDescending }
        if a == b { return .orderedSame }
        return a < b ? .orderedAscending : .orderedDescending
    }

    private static func stripLeadingZeros(_ value: String) -> String {
        let trimmed = value.drop(while: { $0 == "0" })
        return String(trimmed)
    }

    // MARK: - Package manager source

    /// Turns what the package manager reports into rows a person can act on.
    ///
    /// Package receipts can outlive an app that was removed by hand, and
    /// plenty of apps update themselves without refreshing that receipt.
    /// A row therefore only survives when its app bundle is still on disk,
    /// and the version from that bundle is the truth. An outdated package
    /// whose bundle cannot be answered honestly (a disputed owner or a
    /// version without a number) yields no row: its bundle comes back
    /// unchecked, because the package source still covers that path and no
    /// other source will ask about it.
    static func packageUpdates(outdated: [HomebrewPackageUpdate],
                               installed: [HomebrewCaskRecord],
                               ignoredTokens: Set<String> = [],
                               apps: [InstalledApp])
        -> (items: [Item], uncheckedApps: [InstalledApp]) {
        // Receipts are indexed by token, but a token with two receipts is
        // ambiguous: keeping either one would silently pick an owner, so
        // the token is excluded from every update action instead.
        let groupedRecords = Dictionary(grouping: installed) { $0.token }
        let recordsByToken = groupedRecords.compactMapValues { $0.count == 1 ? $0.first : nil }
        let ambiguousTokens = Set(groupedRecords.filter { $0.value.count > 1 }.map(\.key))
        let ambiguousOutdatedNames = Set(
            Dictionary(grouping: outdated.filter { $0.kind == .cask }) { $0.name }
                .filter { $0.value.count > 1 }.map(\.key))
        // Claims are indexed by the exact path or by the bundle name each
        // receipt resolves through, so an identity claimed by two tokens
        // is disputed even when only one of them is outdated.
        var tokensClaimingPath: [String: Set<String>] = [:]
        var tokensClaimingName: [String: Set<String>] = [:]
        for record in installed {
            for name in unqualifiedBundleNames(for: record) {
                tokensClaimingName[name, default: []].insert(record.token)
            }
            for path in record.appPaths {
                let key = URL(fileURLWithPath: path).standardizedFileURL.path
                tokensClaimingPath[key, default: []].insert(record.token)
            }
        }
        var uncheckedApps: [InstalledApp] = []
        let items = outdated.compactMap { update -> Item? in
            guard update.kind == .cask, !update.isPinned else { return nil }
            guard !ignoredTokens.contains(update.name) else { return nil }
            guard !ambiguousTokens.contains(update.name),
                  !ambiguousOutdatedNames.contains(update.name) else {
                uncheckedApps += (groupedRecords[update.name] ?? [])
                    .flatMap { packageBundleCandidates(for: $0, apps: apps) }
                    .filter { !$0.isFromAppStore }
                return nil
            }
            guard let record = recordsByToken[update.name] else { return nil }
            let bundles = packageBundleCandidates(for: record, apps: apps)
            guard !isUncomparable(update.currentVersion),
                  record.appPaths.count <= 1, record.appFileNames.count <= 1,
                  bundles.count == 1, let bundle = bundles.first, !bundle.isFromAppStore else {
                uncheckedApps += bundles.filter { !$0.isFromAppStore }
                return nil
            }
            let claimedPath = URL(fileURLWithPath: bundle.path).standardizedFileURL.path
            let claimedName = URL(fileURLWithPath: bundle.path).lastPathComponent
            let installedVersion = bundle.version
            guard tokensClaimingPath[claimedPath, default: []].subtracting([update.name]).isEmpty,
                  tokensClaimingName[claimedName, default: []].subtracting([update.name]).isEmpty,
                  !isUncomparable(installedVersion) else {
                uncheckedApps.append(bundle)
                return nil
            }
            guard isNewer(update.currentVersion, than: installedVersion) else { return nil }
            return Item(id: "\(Source.packageManager.rawValue):\(update.name)",
                        source: .packageManager,
                        name: bundle.name,
                        installedVersion: installedVersion,
                        latestVersion: versionCore(update.currentVersion),
                        token: update.name,
                        bundlePath: bundle.path,
                        storePage: nil,
                        bundleID: bundle.bundleID,
                        packageKind: .cask)
        }
        return (items, uncheckedApps)
    }

    /// CLI formulae have no app bundle on disk: the brew record is the whole
    /// truth, so the versions come straight from the outdated report and no
    /// bundle lookup is applied.
    static func formulaUpdates(outdated: [HomebrewPackageUpdate],
                               ignoredTokens: Set<String> = [])
        -> [Item] {
        outdated.compactMap { update -> Item? in
            guard update.kind == .formula, !update.isPinned else { return nil }
            guard !ignoredTokens.contains(update.name) else { return nil }
            guard !isUncomparable(update.currentVersion) else { return nil }
            return Item(id: "\(Source.packageManager.rawValue):formula:\(update.name)",
                        source: .packageManager,
                        name: update.name,
                        installedVersion: update.installedText,
                        latestVersion: versionCore(update.currentVersion),
                        token: update.name,
                        bundlePath: nil,
                        storePage: nil,
                        bundleID: nil,
                        packageKind: .formula)
        }
    }

    static func packageBundle(for record: HomebrewCaskRecord,
                              apps: [InstalledApp],
                              homeDirectory: String = NSHomeDirectory()) -> InstalledApp? {
        let candidates = packageBundleCandidates(for: record, apps: apps, homeDirectory: homeDirectory)
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// Every installed bundle a receipt could describe. One is its bundle;
    /// more than one leaves the receipt ambiguous, and none means the app
    /// is gone.
    static func packageBundleCandidates(for record: HomebrewCaskRecord,
                                        apps: [InstalledApp],
                                        homeDirectory: String = NSHomeDirectory()) -> [InstalledApp] {
        let managedPaths = Set(record.appPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        let names = unqualifiedBundleNames(for: record)
        let standardDirectories = Set([
            URL(fileURLWithPath: "/Applications", isDirectory: true).standardizedFileURL.path,
            URL(fileURLWithPath: homeDirectory, isDirectory: true)
                .appendingPathComponent("Applications", isDirectory: true)
                .standardizedFileURL.path,
        ])
        return apps.filter {
            let url = URL(fileURLWithPath: $0.path).standardizedFileURL
            return managedPaths.contains(url.standardizedFileURL.path)
                || (names.contains(url.lastPathComponent)
                    && standardDirectories.contains(url.deletingLastPathComponent().path))
        }
    }

    /// Only names without a known target path can match a standard directory.
    /// A renamed artifact already contributes its target name, never its source.
    private static func unqualifiedBundleNames(for record: HomebrewCaskRecord) -> Set<String> {
        if record.appPaths.isEmpty { return Set(candidateBundleNames(for: record)) }
        return Set(record.appFileNames).subtracting(record.appPaths.map {
            URL(fileURLWithPath: $0).lastPathComponent
        })
    }

    /// App bundles a package might have put in place. Some packages install
    /// through an installer instead of dropping a bundle, so they declare no
    /// app at all; for those the catalog name is tried as a bundle name.
    /// A name that matches nothing is left out because there is no installed
    /// app to update.
    private static func candidateBundleNames(for record: HomebrewCaskRecord) -> [String] {
        guard record.appFileNames.isEmpty else { return record.appFileNames }
        return record.displayName.isEmpty ? [] : ["\(record.displayName).app"]
    }

    // MARK: - App Store source

    /// Bundle identifiers worth asking the store about: store-installed apps
    /// only, minus anything the package manager already answers for, so no
    /// app can show up twice and no identifier leaves the Mac needlessly.
    static func appStoreCandidates(apps: [InstalledApp],
                                   coveredPaths: Set<String>)
        -> (candidates: [InstalledApp], ambiguous: [InstalledApp]) {
        // Only store copies the lookup would really ask about can dispute
        // an identity: a direct download sharing the bundle ID (Xcode-beta
        // next to the store Xcode) is never a store candidate.
        let split = splitAmbiguousCopies(apps.filter {
            $0.isFromAppStore && !coveredPaths.contains($0.path)
        })
        var checked: [InstalledApp] = []
        var unchecked = split.ambiguous
        for app in split.candidates {
            if app.bundleID.isEmpty || isUncomparable(app.version) {
                unchecked.append(app)
            } else {
                checked.append(app)
            }
        }
        return (checked, unchecked)
    }

    /// Copies sharing one bundle ID among the apps a single source would
    /// check: its answer cannot say which copy it describes, so every such
    /// copy leaves the lookup and is reported unchecked, never dropped.
    static func splitAmbiguousCopies(_ apps: [InstalledApp])
        -> (candidates: [InstalledApp], ambiguous: [InstalledApp]) {
        let copies = Dictionary(grouping: apps) { $0.bundleID }.mapValues(\.count)
        var candidates: [InstalledApp] = []
        var ambiguous: [InstalledApp] = []
        for app in apps {
            if copies[app.bundleID, default: 0] > 1 {
                ambiguous.append(app)
            } else {
                candidates.append(app)
            }
        }
        return (candidates, ambiguous)
    }

    /// The public store lookup takes several identifiers at once, so a whole
    /// Mac is a couple of requests instead of one per app.
    static let storeLookupBatchSize = 20

    static func storeLookupURL(bundleIDs: [String], country: String?) -> URL? {
        guard !bundleIDs.isEmpty else { return nil }
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        var query = [URLQueryItem(name: "bundleId", value: bundleIDs.joined(separator: ",")),
                     URLQueryItem(name: "entity", value: "macSoftware")]
        if let country, !country.isEmpty {
            query.append(URLQueryItem(name: "country", value: country))
        }
        components?.queryItems = query
        return components?.url
    }

    static func storeIDLookupURL(ids: [String], country: String?) -> URL? {
        guard !ids.isEmpty, ids.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        var components = URLComponents(string: "https://uclient-api.itunes.apple.com/WebObjects/MZStorePlatform.woa/wa/lookup")
        var query = [URLQueryItem(name: "id", value: ids.joined(separator: ",")),
                     URLQueryItem(name: "version", value: "2"),
                     URLQueryItem(name: "p", value: "mdm-lockup"),
                     URLQueryItem(name: "caller", value: "MDM"),
                     URLQueryItem(name: "platform", value: "macappstore")]
        if let country, !country.isEmpty { query.append(URLQueryItem(name: "cc", value: country)) }
        components?.queryItems = query
        return components?.url
    }

    /// The platform-specific lookup supplies the Mac build and Mac minimum
    /// OS even for a universal listing whose generic result describes mobile.
    static func storeMetadataResponse(_ data: Data?, statusCode: Int?) -> [String: StoreEntry] {
        guard let data, let statusCode, (200..<300).contains(statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [String: [String: Any]] else { return [:] }
        var entries: [String: StoreEntry] = [:]
        for result in results.values {
            guard let families = result["deviceFamilies"] as? [String], families.contains("mac"),
                  let bundleID = result["bundleId"] as? String, !bundleID.isEmpty,
                  let minimum = result["minimumOSVersion"] as? String, !minimum.isEmpty,
                  let offers = result["offers"] as? [[String: Any]] else { continue }
            let versions = offers.compactMap { offer -> String? in
                guard let assets = offer["assets"] as? [[String: Any]],
                      assets.contains(where: { $0["flavor"] as? String == "macSoftware" }),
                      let version = offer["version"] as? [String: Any],
                      let display = version["display"] as? String, !display.isEmpty else { return nil }
                return display
            }
            guard let version = versions.max(by: { compare($0, $1) == .orderedAscending }) else { continue }
            entries[bundleID] = StoreEntry(bundleID: bundleID, version: version,
                                           minimumOSVersion: minimum, page: result["url"] as? String)
        }
        return entries
    }

    static func parseStoreLookup(_ data: Data) -> [String: StoreEntry] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else { return [:] }
        var entries: [String: StoreEntry] = [:]
        for result in results {
            // A bundle-ID lookup can ignore `entity` and return another
            // platform's listing. Its version and minimum OS then describe
            // a different binary, so only accept records identified as Mac.
            guard result["kind"] as? String == "mac-software" else { continue }
            guard let bundleID = result["bundleId"] as? String,
                  let version = result["version"] as? String,
                  !isUncomparable(version) else { continue }
            entries[bundleID] = StoreEntry(bundleID: bundleID,
                                           version: version,
                                           minimumOSVersion: result["minimumOsVersion"] as? String,
                                           page: result["trackViewUrl"] as? String)
        }
        return entries
    }

    static func storeLookupResponse(_ data: Data?, statusCode: Int?) -> [String: StoreEntry] {
        guard let data, let statusCode, (200..<300).contains(statusCode) else {
            return [:]
        }
        return parseStoreLookup(data)
    }

    /// A successful request can still omit apps unavailable in this catalog
    /// or region. Only the combined answer can establish complete coverage.
    static func hasStoreCoverage(bundleIDs: [String], entries: [String: StoreEntry]) -> Bool {
        bundleIDs.allSatisfy { entries[$0] != nil }
    }

    /// Keep partial source failures visible without listing apps whose own
    /// publisher already answered, or repeating one app for several sources.
    static func uncheckedAppNames(_ apps: [InstalledApp], checkedPaths: Set<String>) -> [String] {
        Set(apps.filter { !checkedPaths.contains($0.path) }.map(\.name))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func appStoreUpdates(apps: [InstalledApp],
                                storeVersions: [String: StoreEntry],
                                operatingSystemVersion: String) -> [Item] {
        // A bundle identity with two installed copies is ambiguous: the
        // store entry cannot say which copy it describes, so neither is
        // offered an action.
        let ambiguousBundleIDs = Set(
            Dictionary(grouping: apps) { $0.bundleID }
                .filter { $0.value.count > 1 }
                .map(\.key))
        return apps.compactMap { app in
            guard !ambiguousBundleIDs.contains(app.bundleID),
                  let entry = storeVersions[app.bundleID] else { return nil }
            if let minimum = entry.minimumOSVersion,
               compare(operatingSystemVersion, minimum) == .orderedAscending { return nil }
            guard isNewer(entry.version, than: app.version) else { return nil }
            return Item(id: "\(Source.appStore.rawValue):\(app.bundleID)",
                        source: .appStore,
                        name: app.name,
                        installedVersion: app.version,
                        latestVersion: entry.version,
                        token: nil,
                        bundlePath: app.path,
                        storePage: entry.page,
                        bundleID: app.bundleID)
        }
    }

    // MARK: - Online catalog source

    static let onlineCatalogURL = URL(string: "https://formulae.brew.sh/api/cask.json")!

    /// Decodes only catalog fields that can prove an exact app-bundle match,
    /// a comparable version and macOS compatibility. Unknown fields remain
    /// ignored, while an unknown macOS constraint makes that entry ineligible.
    static func parseOnlineCatalog(_ data: Data) -> [CatalogEntry]? {
        guard let rawEntries = try? JSONDecoder().decode([RawCatalogEntry].self, from: data) else {
            return nil
        }
        return rawEntries.compactMap { raw in
            var appNames: [String] = []
            var bundleIDs: [String] = []
            for artifact in raw.artifacts {
                if let app = artifact.app {
                    let targets = app.compactMap(\.target)
                    let finalNames: [String]
                    if let target = artifact.target, target.hasSuffix(".app") {
                        finalNames = [target]
                    } else {
                        finalNames = targets.isEmpty ? app.compactMap(\.source) : targets
                    }
                    appNames.append(contentsOf: finalNames.map(bundleName))
                }
                bundleIDs.append(contentsOf: artifact.uninstall?.flatMap(\.quit) ?? [])
                appNames.append(contentsOf: artifact.uninstall?.flatMap(\.appNames) ?? [])
            }
            appNames = uniqueNonempty(appNames)
            bundleIDs = uniqueNonempty(bundleIDs)
            guard !appNames.isEmpty || !bundleIDs.isEmpty else { return nil }
            let constraints = raw.dependsOn?.macOS ?? [:]
            return CatalogEntry(
                token: raw.token,
                version: raw.version,
                appNames: appNames,
                bundleIDs: bundleIDs,
                minimumOSVersions: constraints[">="] ?? [],
                exactOSVersions: constraints["=="] ?? [],
                hasUnsupportedOSConstraint: constraints.keys.contains { $0 != ">=" && $0 != "==" })
        }
    }

    /// A missing body, failed HTTP response or malformed document all mean
    /// incomplete coverage, never an empty-but-successful catalog.
    static func parseOnlineCatalogResponse(_ data: Data?, statusCode: Int?) -> [CatalogEntry]? {
        guard let data, let statusCode, (200..<300).contains(statusCode) else { return nil }
        return parseOnlineCatalog(data)
    }

    /// Apps the online catalog may answer for. Store receipts and anything
    /// already owned by the package source never cross into this source.
    static func onlineCatalogCandidates(apps: [InstalledApp],
                                        coveredPaths: Set<String>) -> [InstalledApp] {
        // Installed copies sharing a bundle ID stay here: the publisher
        // feed answers by path, and onlineCatalogFindings reports the
        // catalog's own ambiguity as unchecked.
        apps.filter {
            !$0.isFromAppStore
                && !$0.bundleID.isEmpty
                && !$0.version.isEmpty
                && !coveredPaths.contains($0.path)
        }
    }

    /// Exact names take priority; a single identity also finds renamed apps
    /// and installer packages without confusing companion apps with the owner.
    static func onlineCatalogFindings(apps: [InstalledApp],
                                      catalog: [CatalogEntry],
                                      operatingSystemVersion: String,
                                      ignoredTokens: Set<String> = []) -> (items: [Item], checkedPaths: Set<String>, uncheckedPaths: Set<String>) {
        var entriesByName: [String: [CatalogEntry]] = [:]
        var entriesByID: [String: [CatalogEntry]] = [:]
        // Bundle ID claims across every cask. The ID route keeps only
        // entries declaring a single identity, so one surviving entry can
        // still be one of two claimants there: such an identity is
        // disputed on that route. The name route needs no such set: its
        // filtered single-match rule already refuses two claimants.
        // Like the matches themselves, only casks this macOS can install
        // claim an identity.
        var tokensByBundleID: [String: Set<String>] = [:]
        for entry in catalog where !ignoredTokens.contains(entry.token)
            && isCompatible(entry, operatingSystemVersion: operatingSystemVersion) {
            for bundleID in entry.bundleIDs {
                tokensByBundleID[bundleID, default: []].insert(entry.token)
            }
        }
        let ambiguousBundleIDs = Set(tokensByBundleID.filter { $0.value.count > 1 }.map(\.key))
        for entry in catalog where !ignoredTokens.contains(entry.token) {
            for name in entry.appNames {
                entriesByName[name, default: []].append(entry)
            }
            // An uninstall list can also name companion apps it must quit.
            // Only a single declared identity can stand in for a filename.
            if entry.bundleIDs.count == 1, let id = entry.bundleIDs.first {
                entriesByID[id, default: []].append(entry)
            }
        }

        var checkedPaths = Set<String>()
        // A matched app that cannot be answered honestly (a disputed
        // identity, two installed copies of one bundle ID, or versions that
        // cannot be compared) is not checked and not current: it stays
        // apart so the panel can name it instead of claiming coverage it
        // never had. An app the catalog does not match at all claims
        // nothing, copies included.
        let copyPaths = Set(splitAmbiguousCopies(apps).ambiguous.map(\.path))
        var uncheckedPaths = Set<String>()
        let items: [Item] = apps.compactMap { app -> Item? in
            let installedName = URL(fileURLWithPath: app.path).lastPathComponent
            let named = entriesByName[installedName] ?? []
            let matchedByID = named.isEmpty
            let matches = matchedByID
                ? entriesByID[app.bundleID] ?? []
                : named.filter { $0.bundleIDs.isEmpty || $0.bundleIDs.contains(app.bundleID) }
            // Only claimants this macOS can install compete: a cask limited
            // to other releases never makes the match ambiguous.
            let compatible = matches.filter {
                isCompatible($0, operatingSystemVersion: operatingSystemVersion)
            }
            guard !compatible.isEmpty else { return nil }
            guard compatible.count == 1, let entry = compatible.first,
                  !copyPaths.contains(app.path),
                  !matchedByID || !ambiguousBundleIDs.contains(app.bundleID) else {
                uncheckedPaths.insert(app.path)
                return nil
            }
            guard isComparableCatalogVersion(entry.version),
                  isComparableCatalogVersion(app.version) else {
                uncheckedPaths.insert(app.path)
                return nil
            }
            // Current versions are covered too; absence of a row alone proves nothing.
            checkedPaths.insert(app.path)
            // Builds equal to the catalog build mean this exact release,
            // even when the marketing strings differ in representation
            // ("3.5" against "3.5.262"): the build decides, never the
            // shorter marketing core. A catalog version without a build half
            // that spells the installed build ("3.33.3.141967" for a 3.33.3
            // bundle built 3.33.3.141967) is that same release too. Equal
            // builds count only while the installed marketing version is a
            // leading part of the catalog's, so a small build counter ("4")
            // can never hide a newer release ("4.0" over an installed 3.9).
            if let installedBuild = distinctBuild(of: app),
               let catalogBuild = catalogBuild(of: entry.version)
                ?? (entry.version.contains(",") ? nil : versionCore(entry.version)),
               catalogBuild == installedBuild,
               marketingLeads(app.version, entry.version) {
                return nil
            }
            let latest = versionCore(entry.version)
            guard isNewer(latest, than: app.version) else { return nil }
            return Item(id: "\(Source.onlineCatalog.rawValue):\(app.path)",
                        source: .onlineCatalog,
                        name: app.name,
                        installedVersion: app.version,
                        latestVersion: latest,
                        token: nil,
                        bundlePath: app.path,
                        storePage: nil,
                        bundleID: app.bundleID)
        }
        return (items, checkedPaths, uncheckedPaths)
    }

    /// The build half of a catalog version ("3.5.262,260717d" carries build
    /// "260717d"), present only when the catalog reports one and it carries
    /// a digit. A digit-less tail is an unreported placeholder, not a build.
    private static func catalogBuild(of version: String) -> String? {
        guard let comma = version.firstIndex(of: ",") else { return nil }
        let build = String(version[version.index(after: comma)...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !build.isEmpty,
              build.contains(where: { $0.isASCII && $0.isNumber }) else { return nil }
        return build
    }

    /// Whether every part of the installed marketing version matches the
    /// catalog's marketing version from its start ("3.5" leads "3.5.262").
    private static func marketingLeads(_ installed: String, _ catalog: String) -> Bool {
        let installedParts = parts(of: versionCore(installed))
        let catalogParts = parts(of: versionCore(catalog))
        return !installedParts.isEmpty && installedParts.count <= catalogParts.count
            && zip(installedParts, catalogParts).allSatisfy { comparePart($0, $1) == .orderedSame }
    }

    /// The installed build only when the bundle reports one apart from its
    /// marketing version, the same distinctness rule the publisher feed
    /// comparison uses.
    private static func distinctBuild(of app: InstalledApp) -> String? {
        let build = app.buildVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !build.isEmpty, build != app.version,
              build.contains(where: { $0.isASCII && $0.isNumber }) else { return nil }
        return build
    }

    private static func isCompatible(_ entry: CatalogEntry,
                                     operatingSystemVersion: String) -> Bool {
        guard !entry.hasUnsupportedOSConstraint else { return false }
        guard entry.minimumOSVersions.allSatisfy({
            compare(operatingSystemVersion, $0) != .orderedAscending
        }) else { return false }
        guard !entry.exactOSVersions.isEmpty else { return true }
        return entry.exactOSVersions.contains {
            compare(operatingSystemVersion, $0) == .orderedSame
                || operatingSystemVersion.hasPrefix("\($0).")
        }
    }

    private static func bundleName(_ path: String) -> String {
        URL(fileURLWithPath: path).lastPathComponent
    }

    private static func uniqueNonempty(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private struct RawCatalogEntry: Decodable {
        let token: String
        let version: String
        let artifacts: [RawCatalogArtifact]
        let dependsOn: RawCatalogDependencies?

        enum CodingKeys: String, CodingKey {
            case token, version, artifacts
            case dependsOn = "depends_on"
        }
    }

    private struct RawCatalogDependencies: Decodable {
        let macOS: [String: [String]]?

        enum CodingKeys: String, CodingKey {
            case macOS = "macos"
        }
    }

    private struct RawCatalogArtifact: Decodable {
        let app: [RawCatalogApp]?
        let target: String?
        let uninstall: [RawCatalogUninstall]?
    }

    private struct RawCatalogApp: Decodable {
        let source: String?
        let target: String?

        enum CodingKeys: String, CodingKey { case target }

        init(from decoder: Decoder) throws {
            if let value = try? decoder.singleValueContainer().decode(String.self) {
                source = value
                target = nil
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            source = nil
            target = try container.decode(String.self, forKey: .target)
        }
    }

    private struct RawCatalogUninstall: Decodable {
        let quit: [String]
        let appNames: [String]

        enum CodingKeys: String, CodingKey { case quit, delete }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func strings(_ key: CodingKeys) -> [String] {
                if let values = try? container.decode([String].self, forKey: key) { return values }
                if let value = try? container.decode(String.self, forKey: key) { return [value] }
                return []
            }
            quit = strings(.quit)
            // Installer packages often declare their app only in removal
            // metadata. Accept a literal app in a standard application folder.
            appNames = strings(.delete).filter {
                let parent = ($0 as NSString).deletingLastPathComponent
                return (parent == "/Applications" || parent == "~/Applications")
                    && $0.hasSuffix(".app") && !$0.contains(where: { "*?[]".contains($0) })
            }.map { ($0 as NSString).lastPathComponent }
        }
    }

    /// Só a versão instalada da mesma cópia confirma a atualização solicitada.
    /// Uma linha pode desaparecer por falta de cobertura, filtros ou indisponibilidade.
    static func confirmedUpdates(_ targets: [Item], installed: [InstalledApp]) -> Int {
        targets.filter { target in
            guard let path = target.bundlePath, let id = target.bundleID,
                  let app = installed.first(where: { $0.path == path && $0.bundleID == id })
            else { return false }
            let expected = target.targetBuild ?? target.latestVersion
            let actual = target.targetBuild == nil ? app.version : app.buildVersion
            guard isComparableCatalogVersion(actual), isComparableCatalogVersion(expected) else { return false }
            return !isNewer(expected, than: actual)
        }.count
    }

    /// One list for the panel: apps that can be updated on the spot first,
    /// then store and online findings, each group alphabetical.
    static func merged(_ groups: [Item]...) -> [Item] {
        var seen = Set<String>()
        let all = groups.flatMap { $0 }.filter { seen.insert($0.id).inserted }
        return all.sorted { lhs, rhs in
            if lhs.source.sortOrder != rhs.source.sortOrder {
                return lhs.source.sortOrder < rhs.source.sortOrder
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Package tokens of one brew kind for the rows the person ticked, in
    /// list order, so a formula token never reaches a cask command.
    static func packageTokens(in items: [Item],
                              selection: Set<String>,
                              kind: HomebrewPackageKind) -> [String] {
        items
            .filter { selection.contains($0.id) && $0.packageKind == kind }
            .compactMap(\.token)
    }

    static func hasStoreSelection(in items: [Item], selection: Set<String>) -> Bool {
        items.contains { selection.contains($0.id) && $0.source == .appStore }
    }

    /// The page a store hand-off can land on. With one store row ticked that is
    /// its product page, the same place the row's own button goes; the store
    /// shows one product at a time, so several rows have no such page and the
    /// hand-off falls back to the updates page.
    static func singleStorePage(in items: [Item], selection: Set<String>) -> String? {
        let store = items.filter { selection.contains($0.id) && $0.source == .appStore }
        guard store.count == 1 else { return nil }
        return store[0].storePage
    }

    /// Selection kept honest against a list that just changed: rows that are
    /// gone drop out, and rows that appeared arrive already ticked, which is
    /// what "update everything" expects without any extra click.
    static func reconciledSelection(previous: Set<String>,
                                    knownIDs: Set<String>,
                                    items: [Item]) -> Set<String> {
        let selectable = items.filter(\.isSelectable)
        var next = previous.intersection(Set(selectable.map(\.id)))
        for item in selectable where !knownIDs.contains(item.id) {
            next.insert(item.id)
        }
        return next
    }

    // MARK: - Rechecking

    /// How old a finished check can be before a surface opening again is
    /// worth a fresh scan. Short enough that coming back from the store shows
    /// the truth, long enough that flipping between panel and Settings does
    /// not run the package manager over and over.
    static let staleAfter: TimeInterval = 10 * 60

    /// Whether opening a surface should scan again. The list is a claim about
    /// the Mac right now, so it re-reads after an update was installed
    /// somewhere else (the store), after nothing has been scanned in this
    /// process, and once the last answer is simply old.
    static func shouldRecheck(hasCheckedThisSession: Bool,
                              handoffPending: Bool,
                              lastCheck: Date?,
                              now: Date) -> Bool {
        if handoffPending { return true }
        guard hasCheckedThisSession, let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= staleAfter
    }
}
