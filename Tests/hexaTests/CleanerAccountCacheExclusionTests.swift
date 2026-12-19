// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import XCTest

@testable import Hexa

/// Apple account session caches never appear in the cleaner list: removing
/// them breaks the session the Xcode accounts ride on (service sign outs).
final class CleanerAccountCacheExclusionTests: XCTestCase {
    func testAccountCachesAreExcluded() {
        for name in [
            "com.apple.akd",
            "com.apple.AuthKit",
            "com.apple.appleaccountd",
            "com.apple.amsaccountsd",
        ] {
            XCTAssertTrue(CleanerPolicy.isExcludedCacheEntry(name), name)
        }
    }

    func testAccountCacheSubentriesAndCaseAreExcluded() {
        XCTAssertTrue(CleanerPolicy.isExcludedCacheEntry("com.apple.akd.cache"))
        XCTAssertTrue(CleanerPolicy.isExcludedCacheEntry("COM.APPLE.APPLEACCOUNTD"))
    }

    func testOrdinaryCachesStayListed() {
        XCTAssertFalse(CleanerPolicy.isExcludedCacheEntry("com.google.Chrome"))
        XCTAssertFalse(CleanerPolicy.isExcludedCacheEntry("com.apple.Safari"))
    }
}
