// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import XCTest

@testable import Hexa

/// Every candidate app ends checked as current, offered as an update or
/// reported unchecked: never dropped in silence and never in two states.
final class AppUpdateCatalogMatchingTests: XCTestCase {
    private static func app(_ name: String, id: String, version: String, build: String = "",
                            path: String? = nil, store: Bool = false) -> AppUpdatesSupport.InstalledApp {
        AppUpdatesSupport.InstalledApp(name: name, bundleID: id, path: path ?? "/Applications/\(name).app",
                                       version: version, isFromAppStore: store, buildVersion: build)
    }

    private static func cask(_ token: String, version: String, app: String, ids: [String] = [],
                             minimumOS: [String] = []) -> AppUpdatesSupport.CatalogEntry {
        AppUpdatesSupport.CatalogEntry(token: token, version: version, appNames: ["\(app).app"], bundleIDs: ids,
                                       minimumOSVersions: minimumOS, exactOSVersions: [],
                                       hasUnsupportedOSConstraint: false)
    }

    private static func findings(_ apps: [AppUpdatesSupport.InstalledApp], _ catalog: [AppUpdatesSupport.CatalogEntry]) ->
        (items: [AppUpdatesSupport.Item], checkedPaths: Set<String>, uncheckedPaths: Set<String>) {
        AppUpdatesSupport.onlineCatalogFindings(apps: apps, catalog: catalog, operatingSystemVersion: "27.2")
    }

    // MARK: - Online catalog

    func testTwoCompatibleClaimantsLeaveTheAppUnchecked() {
        let onyx = Self.app("OnyX", id: "com.titanium.OnyX", version: "4.9.1")
        let result = Self.findings([onyx], [Self.cask("onyx", version: "4.9.2", app: "OnyX"),
                                            Self.cask("onyx@beta", version: "5.0.0", app: "OnyX")])
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.uncheckedPaths, [onyx.path])
        XCTAssertTrue(result.checkedPaths.isEmpty)
    }

    func testAClaimantForAnotherMacOSDoesNotDispute() {
        let onyx = Self.app("OnyX", id: "com.titanium.OnyX", version: "4.9.1")
        let result = Self.findings([onyx], [Self.cask("onyx", version: "4.9.2", app: "OnyX"),
                                            Self.cask("onyx@legacy", version: "3.0", app: "OnyX", minimumOS: ["99"])])
        XCTAssertEqual(result.items.map(\.latestVersion), ["4.9.2"])
        XCTAssertEqual(result.checkedPaths, [onyx.path])
        XCTAssertTrue(result.uncheckedPaths.isEmpty)
    }

    func testIncompatibleCaskDoesNotDisputeTheBundleIDRoute() {
        let tool = Self.app("Tool Renamed", id: "com.example.tool", version: "1.0")
        let result = Self.findings([tool], [Self.cask("tool", version: "1.1", app: "Tool", ids: ["com.example.tool"]),
                                            Self.cask("tool-old", version: "0.9", app: "Tool Old",
                                                      ids: ["com.example.tool"], minimumOS: ["99"])])
        XCTAssertEqual(result.items.map(\.latestVersion), ["1.1"])
        XCTAssertTrue(result.uncheckedPaths.isEmpty)
    }

    func testTwoInstalledCopiesAreUnchecked() {
        let first = Self.app("Tool", id: "com.example.tool", version: "1.0")
        let second = Self.app("Tool", id: "com.example.tool", version: "1.0", path: "/Users/someone/Applications/Tool.app")
        let result = Self.findings([first, second], [Self.cask("tool", version: "1.1", app: "Tool")])
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.uncheckedPaths, [first.path, second.path])
    }

    func testCatalogVersionSpellingTheInstalledBuildIsTheSameRelease() {
        let spark = Self.app("Spark", id: "com.readdle.spark", version: "3.33.3", build: "3.33.3.141967")
        let result = Self.findings([spark], [Self.cask("spark", version: "3.33.3.141967", app: "Spark")])
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.checkedPaths, [spark.path])
    }

    func testSmallBuildCounterNeverHidesANewerRelease() {
        let tool = Self.app("Tool", id: "com.example.tool", version: "3.9", build: "4")
        let result = Self.findings([tool], [Self.cask("tool", version: "4.0", app: "Tool")])
        XCTAssertEqual(result.items.map(\.latestVersion), ["4.0"])
    }

    func testCatalogHashIsNotAnUpdate() {
        let tool = Self.app("Tool", id: "com.example.tool", version: "1.52.3")
        let result = Self.findings([tool], [Self.cask("tool", version: "1.52.3-5a9d8d20", app: "Tool")])
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.checkedPaths, [tool.path])
    }

    // MARK: - Homebrew receipts

    private static func outdated(_ token: String, to version: String) -> HomebrewPackageUpdate {
        HomebrewPackageUpdate(kind: .cask, name: token, installedVersions: ["1.0"], currentVersion: version, isPinned: false)
    }

    private static func record(_ token: String, paths: [String]) -> HomebrewCaskRecord {
        HomebrewCaskRecord(token: token, displayName: token, installedVersion: "1.0",
                           appFileNames: paths.map { URL(fileURLWithPath: $0).lastPathComponent }, appPaths: paths)
    }

    func testReceiptOwnedByOneBundleOffersTheUpdate() {
        let tool = Self.app("Tool", id: "com.example.tool", version: "1.0")
        let result = AppUpdatesSupport.packageUpdates(outdated: [Self.outdated("tool", to: "1.1")],
                                                      installed: [Self.record("tool", paths: [tool.path])], apps: [tool])
        XCTAssertEqual(result.items.map(\.latestVersion), ["1.1"])
        XCTAssertTrue(result.uncheckedApps.isEmpty)
    }

    func testPathClaimedByTwoTokensIsUnchecked() {
        let tool = Self.app("Tool", id: "com.example.tool", version: "1.0")
        let result = AppUpdatesSupport.packageUpdates(
            outdated: [Self.outdated("tool", to: "1.1")],
            installed: [Self.record("tool", paths: [tool.path]), Self.record("tool-nightly", paths: [tool.path])],
            apps: [tool])
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.uncheckedApps, [tool])
    }

    func testReceiptMatchingTwoBundlesIsUnchecked() {
        let first = Self.app("Tool", id: "com.example.tool", version: "1.0")
        let second = Self.app("Tool Helper", id: "com.example.tool.helper", version: "1.0")
        let result = AppUpdatesSupport.packageUpdates(
            outdated: [Self.outdated("tool", to: "1.1")],
            installed: [Self.record("tool", paths: [first.path, second.path])], apps: [first, second])
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(Set(result.uncheckedApps), [first, second])
    }

    func testStoreCopyStaysWithTheStoreSource() {
        let store = Self.app("Tool", id: "com.example.tool", version: "1.0", store: true)
        let result = AppUpdatesSupport.packageUpdates(outdated: [Self.outdated("tool", to: "1.1")],
                                                      installed: [Self.record("tool", paths: [store.path])], apps: [store])
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertTrue(result.uncheckedApps.isEmpty)
    }

    func testUncomparableInstalledVersionIsUnchecked() {
        let tool = Self.app("Tool", id: "com.example.tool", version: "unknown")
        let result = AppUpdatesSupport.packageUpdates(outdated: [Self.outdated("tool", to: "1.1")],
                                                      installed: [Self.record("tool", paths: [tool.path])], apps: [tool])
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.uncheckedApps, [tool])
    }

    func testTokenWithTwoReceiptsIsUnchecked() {
        let tool = Self.app("Tool", id: "com.example.tool", version: "1.0")
        let result = AppUpdatesSupport.packageUpdates(
            outdated: [Self.outdated("tool", to: "1.1")],
            installed: [Self.record("tool", paths: [tool.path]), Self.record("tool", paths: [tool.path])],
            apps: [tool])
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(Set(result.uncheckedApps), [tool])
    }

    // MARK: - Store

    func testDirectDownloadSharingTheStoreIDIsNotAStoreCandidate() {
        let store = Self.app("Xcode", id: "com.apple.dt.Xcode", version: "26.0", store: true)
        let beta = Self.app("Xcode-beta", id: "com.apple.dt.Xcode", version: "26.1")
        let split = AppUpdatesSupport.appStoreCandidates(apps: [store, beta], coveredPaths: [])
        XCTAssertEqual(split.candidates, [store])
        XCTAssertTrue(split.ambiguous.isEmpty)
    }

    func testTwoStoreCopiesAreAmbiguous() {
        let first = Self.app("Pages", id: "com.apple.iWork.Pages", version: "14.0", store: true)
        let second = Self.app("Pages", id: "com.apple.iWork.Pages", version: "14.0",
                              path: "/Users/someone/Applications/Pages.app", store: true)
        let split = AppUpdatesSupport.appStoreCandidates(apps: [first, second], coveredPaths: [])
        XCTAssertTrue(split.candidates.isEmpty)
        XCTAssertEqual(split.ambiguous, [first, second])
    }
}
