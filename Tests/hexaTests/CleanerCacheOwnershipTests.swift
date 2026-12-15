// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import XCTest

@testable import Hexa

/// A plug-in hides only its own identifier family from the cache and log
/// passes, never every cache of its vendor.
final class CleanerCacheOwnershipTests: XCTestCase {
    private let index = CleanerSupport.OwnershipIndex(installed: ["com.microsoft.audio.driver"])

    func testVendorNeighboursStayListed() {
        XCTAssertFalse(CleanerPolicy.entryBelongsToLivingOwner("com.microsoft.teams2", ownership: index))
        XCTAssertFalse(CleanerPolicy.entryBelongsToLivingOwner("com.microsoft.VSCode.ShipIt", ownership: index))
    }

    func testThePluginFamilyIsHidden() {
        XCTAssertTrue(CleanerPolicy.entryBelongsToLivingOwner("com.microsoft.audio.driver", ownership: index))
        XCTAssertTrue(CleanerPolicy.entryBelongsToLivingOwner("com.Microsoft.Audio.Driver.cache", ownership: index))
    }

    func testParentPrefixOfThePluginStaysListed() {
        let zoom = CleanerSupport.OwnershipIndex(installed: ["zoom.us.zoomaudiodevice"])
        XCTAssertFalse(CleanerPolicy.entryBelongsToLivingOwner("zoom.us", ownership: zoom))
        XCTAssertFalse(CleanerPolicy.entryBelongsToLivingOwner("com.microsoft.audio", ownership: index))
        XCTAssertTrue(CleanerPolicy.entryBelongsToLivingOwner("zoom.us.ZoomAudioDevice", ownership: zoom))
    }

    func testPlainNamesAndMissingIndexKeepTheStandingBehavior() {
        XCTAssertFalse(CleanerPolicy.entryBelongsToLivingOwner("SomePlainFolder", ownership: index))
        XCTAssertFalse(CleanerPolicy.entryBelongsToLivingOwner("com.microsoft.audio.driver", ownership: nil))
    }
}
