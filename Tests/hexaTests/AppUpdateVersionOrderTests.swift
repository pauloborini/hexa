// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import XCTest

@testable import Hexa

/// Release order of the version comparator: pre-release stages, commit
/// hashes, Go pseudo-versions and build metadata.
final class AppUpdateVersionOrderTests: XCTestCase {
    func testPreReleaseComesBeforeItsRelease() {
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.2.3", than: "1.2.3-beta.2"))
        XCTAssertFalse(AppUpdatesSupport.isNewer("1.2.3-beta.2", than: "1.2.3"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.2.3", than: "1.2.3-rc1"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.2.3", than: "1.2.3 Preview 2"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.2", than: "1.2.0-beta"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.0", than: "1.0b2"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.2.4-beta.1", than: "1.2.3"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.2.3.1", than: "1.2.3-rc.9"))
    }

    func testStagesFollowReleaseOrderAndSpellingsMatch() {
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.2.3-alpha", than: "1.2.3-dev"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.2.3-beta", than: "1.2.3-alpha.9"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.2.3-preview", than: "1.2.3-beta"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.2.3-rc.1", than: "1.2.3-beta.5"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.0rc1", than: "1.0b2"))
        XCTAssertEqual(AppUpdatesSupport.compare("1.0a1", "1.0alpha1"), .orderedSame)
        XCTAssertEqual(AppUpdatesSupport.compare("1.2.3-BETA.2", "1.2.3-beta.2"), .orderedSame)
    }

    func testOrderIsStrictAcrossMixedForms() {
        let ordered = ["1.2.2", "1.2.3-dev", "1.2.3-alpha", "1.2.3-alpha.2", "1.2.3-beta", "1.2.3b2",
                       "1.2.3-preview.1", "1.2.3-rc1", "1.2.3", "1.2.3.1", "1.2.4-beta"]
        for i in ordered.indices {
            for j in ordered.indices {
                let expected: ComparisonResult = i < j ? .orderedAscending : (i == j ? .orderedSame : .orderedDescending)
                XCTAssertEqual(AppUpdatesSupport.compare(ordered[i], ordered[j]), expected, "\(ordered[i]) vs \(ordered[j])")
            }
        }
    }

    func testBareRevisionLettersKeepAlphabeticalOrder() {
        XCTAssertTrue(AppUpdatesSupport.isNewer("2026d", than: "2026b"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("2026d", than: "2026a"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("8.30c", than: "8.30a"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("4.2d", than: "4.2b"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.4.13d", than: "1.4.13a"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("163.0b4", than: "163.0a1"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("163.0", than: "163.0b4"))
    }

    func testStagesComeBeforeOtherWordsWithoutCycles() {
        let words = ["1.0-dev", "1.0-alpha", "1.0-beta", "1.0-rc", "1.0-build", "1.0-release", "1.0-snapshot",
                     "1.0-hotfix", "1.0-preview", "1.0-final"]
        for a in words {
            for b in words {
                let forward = AppUpdatesSupport.compare(a, b)
                let backward = AppUpdatesSupport.compare(b, a)
                XCTAssertEqual(forward.rawValue, -backward.rawValue, "\(a) vs \(b)")
                for c in words where forward == .orderedAscending && AppUpdatesSupport.compare(b, c) == .orderedAscending {
                    XCTAssertEqual(AppUpdatesSupport.compare(a, c), .orderedAscending, "\(a) < \(b) < \(c)")
                }
            }
        }
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.0-build", than: "1.0-rc"))
    }

    func testSuffixesThatAreNotStagesKeepTheStandingRule() {
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.2.3-hotfix", than: "1.2.3"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.2.3-20250509", than: "1.2.3"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("8.0.11-8A90", than: "8.0.11"))
    }

    func testCommitHashNamesTheReleaseInFrontOfIt() {
        XCTAssertEqual(AppUpdatesSupport.compare("1.52.3-5a9d8d20", "1.52.3"), .orderedSame)
        XCTAssertEqual(AppUpdatesSupport.compare("2026.12.14-b001b4d", "2026.12.14"), .orderedSame)
        XCTAssertEqual(AppUpdatesSupport.compare("1.10.0.1489-68f77abf-a4d9-36cb-8be3-b50f96446ef9", "1.10.0.1489"),
                       .orderedSame)
        XCTAssertFalse(AppUpdatesSupport.isNewer("1.52.3-7b1c2d3e", than: "1.52.3-5a9d8d20"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.52.4", than: "1.52.3-5a9d8d20"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("2.1.20-14-5a3070e4", than: "2.1.20"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("3.7.3", than: "3.7.3-beta2-89dec543"))
    }

    func testBuildMetadataCountsOnlyWithoutAHash() {
        XCTAssertEqual(AppUpdatesSupport.compare("1.0.2214+1f0bfebb14", "1.0.2214"), .orderedSame)
        XCTAssertEqual(AppUpdatesSupport.compare("3.14.31833+next.a165b2eb0a", "3.14.31833"), .orderedSame)
        XCTAssertTrue(AppUpdatesSupport.isNewer("3.14.31834", than: "3.14.31833+next.a165b2eb0a"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("1.2.6+3", than: "1.2.6+2"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("3.22.3+105", than: "3.22.3"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("0.47.05+dfhack-r1", than: "0.47.05"))
    }

    func testGoPseudoVersionIsASnapshotBeforeItsRelease() {
        let snapshot = "0.34.0-rl.1.0.20261214184222-1769c1265615"
        XCTAssertTrue(AppUpdatesSupport.isNewer("0.34.0", than: snapshot))
        XCTAssertFalse(AppUpdatesSupport.isNewer(snapshot, than: "0.34.0"))
        XCTAssertTrue(AppUpdatesSupport.isNewer(snapshot, than: "0.33.9"))
        XCTAssertTrue(AppUpdatesSupport.isNewer("0.34.0-rl.1.0.20261215000000-aaaaaa111111", than: snapshot))
        XCTAssertFalse(AppUpdatesSupport.isNewer("1.2.3-0.20260101000000-abcdef123456", than: "1.2.3"))
    }
}
