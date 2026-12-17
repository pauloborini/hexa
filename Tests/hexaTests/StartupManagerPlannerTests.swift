// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Foundation
import XCTest

@testable import Hexa

/// Pins the pure disable/restore planner. Every case is a string-only
/// fixture: no file is created, read or renamed, and no process runs.
/// The real home `LaunchAgents` folder is only named as a string.
final class StartupManagerPlannerTests: XCTestCase {
    private let uid: uid_t = 501
    private let userRoot = "/Users/hexa-test-home/Library/LaunchAgents"

    private func makeItem(
        path: String = "/Users/hexa-test-home/Library/LaunchAgents/com.example.helper.plist",
        domain: StartupItemDomain = .userAgents,
        label: String? = "com.example.helper",
        isSymlink: Bool = false,
        isDisabledByHexa: Bool = false,
        parseFailed: Bool = false
    ) -> StartupLaunchItem {
        StartupLaunchItem(
            plistURL: URL(fileURLWithPath: path),
            domain: domain,
            label: label,
            executables: ["/usr/bin/true"],
            runAtLoad: true,
            keepAliveSummary: "",
            startInterval: nil,
            startCalendarSummary: nil,
            disabledInPlist: false,
            isSymlink: isSymlink,
            isDisabledByHexa: isDisabledByHexa,
            parseFailed: parseFailed)
    }

    private func makeDisabledItem(
        path: String = "/Users/hexa-test-home/Library/LaunchAgents/com.example.helper.plist.disabled",
        domain: StartupItemDomain = .userAgents,
        isSymlink: Bool = false,
        isDisabledByHexa: Bool = true
    ) -> StartupLaunchItem {
        makeItem(
            path: path,
            domain: domain,
            isSymlink: isSymlink,
            isDisabledByHexa: isDisabledByHexa)
    }

    // DoD: a valid user agent produces the exact bootout argv and URLs.
    func testDisablePlanForValidUserAgent() {
        let item = makeItem()

        let plan = StartupPlanner.disablePlan(
            for: item, classification: .normal, uid: uid,
            userAgentsRoot: userRoot)

        XCTAssertEqual(
            plan?.bootoutArguments, ["bootout", "gui/501/com.example.helper"])
        XCTAssertEqual(
            plan?.sourceURL,
            URL(fileURLWithPath: "/Users/hexa-test-home/Library/LaunchAgents/com.example.helper.plist"))
        XCTAssertEqual(
            plan?.disabledURL,
            URL(fileURLWithPath: "/Users/hexa-test-home/Library/LaunchAgents/com.example.helper.plist.disabled"))
    }

    // DoD: the root normalization accepts a trailing slash as well.
    func testDisablePlanAcceptsRootWithTrailingSlash() {
        let plan = StartupPlanner.disablePlan(
            for: makeItem(), classification: .orphan, uid: uid,
            userAgentsRoot: userRoot + "/")

        XCTAssertEqual(
            plan?.disabledURL,
            URL(fileURLWithPath: "/Users/hexa-test-home/Library/LaunchAgents/com.example.helper.plist.disabled"))
    }

    // DoD: system domains never produce a disable plan.
    func testDisablePlanRefusesSystemDomains() {
        for (domain, path) in [
            (StartupItemDomain.systemAgents, "/Library/LaunchAgents/com.example.helper.plist"),
            (StartupItemDomain.systemDaemons, "/Library/LaunchDaemons/com.example.helper.plist"),
        ] {
            XCTAssertNil(StartupPlanner.disablePlan(
                for: makeItem(path: path, domain: domain),
                classification: .normal, uid: uid,
                userAgentsRoot: userRoot))
        }
    }

    // DoD: symlink, parse failure and already-disabled items are refused.
    func testDisablePlanRefusesSymlinkParseFailedAndAlreadyDisabled() {
        XCTAssertNil(StartupPlanner.disablePlan(
            for: makeItem(isSymlink: true),
            classification: .normal, uid: uid, userAgentsRoot: userRoot))
        XCTAssertNil(StartupPlanner.disablePlan(
            for: makeItem(parseFailed: true),
            classification: .normal, uid: uid, userAgentsRoot: userRoot))
        XCTAssertNil(StartupPlanner.disablePlan(
            for: makeItem(isDisabledByHexa: true),
            classification: .normal, uid: uid, userAgentsRoot: userRoot))
    }

    // DoD: a protected classification never produces a disable plan.
    func testDisablePlanRefusesProtectedClassification() {
        XCTAssertNil(StartupPlanner.disablePlan(
            for: makeItem(), classification: .protected, uid: uid,
            userAgentsRoot: userRoot))
    }

    // DoD: a missing or unsafe label never produces a disable plan.
    func testDisablePlanRefusesMissingAndUnsafeLabel() {
        XCTAssertNil(StartupPlanner.disablePlan(
            for: makeItem(label: nil),
            classification: .normal, uid: uid, userAgentsRoot: userRoot))
        XCTAssertNil(StartupPlanner.disablePlan(
            for: makeItem(label: "com.example/evil"),
            classification: .normal, uid: uid, userAgentsRoot: userRoot))
        XCTAssertNil(StartupPlanner.disablePlan(
            for: makeItem(label: ""),
            classification: .normal, uid: uid, userAgentsRoot: userRoot))
    }

    // DoD: nested paths and sibling prefixes are not direct children.
    func testDisablePlanRefusesNestedSiblingAndNonPlistPaths() {
        XCTAssertNil(StartupPlanner.disablePlan(
            for: makeItem(
                path: "/Users/hexa-test-home/Library/LaunchAgents/nested/com.example.helper.plist"),
            classification: .normal, uid: uid, userAgentsRoot: userRoot))
        XCTAssertNil(StartupPlanner.disablePlan(
            for: makeItem(
                path: "/Users/hexa-test-home/Library/LaunchAgents2/com.example.helper.plist"),
            classification: .normal, uid: uid, userAgentsRoot: userRoot))
        XCTAssertNil(StartupPlanner.disablePlan(
            for: makeItem(
                path: "/Users/hexa-test-home/Library/LaunchAgents/com.example.helper.txt"),
            classification: .normal, uid: uid, userAgentsRoot: userRoot))
    }

    // DoD: restore strips exactly the final ".disabled" suffix.
    func testRestorePlanForDisabledUserAgent() {
        let plan = StartupPlanner.restorePlan(
            for: makeDisabledItem(), userAgentsRoot: userRoot)

        XCTAssertEqual(
            plan?.sourceURL,
            URL(fileURLWithPath: "/Users/hexa-test-home/Library/LaunchAgents/com.example.helper.plist.disabled"))
        XCTAssertEqual(
            plan?.restoredURL,
            URL(fileURLWithPath: "/Users/hexa-test-home/Library/LaunchAgents/com.example.helper.plist"))
    }

    // DoD: restore is the exact inverse of disable.
    func testRestorePlanInvertsDisablePlan() {
        let item = makeItem()
        let disable = StartupPlanner.disablePlan(
            for: item, classification: .normal, uid: uid,
            userAgentsRoot: userRoot)
        let disabledItem = makeItem(
            path: disable!.disabledURL.path, isDisabledByHexa: true)

        let restore = StartupPlanner.restorePlan(
            for: disabledItem, userAgentsRoot: userRoot)

        XCTAssertEqual(restore?.sourceURL, disable?.disabledURL)
        XCTAssertEqual(restore?.restoredURL, item.plistURL)
    }

    // DoD: an item not disabled by the hexa never produces a restore plan.
    func testRestorePlanRefusesItemNotDisabledByHexa() {
        XCTAssertNil(StartupPlanner.restorePlan(
            for: makeItem(), userAgentsRoot: userRoot))
        XCTAssertNil(StartupPlanner.restorePlan(
            for: makeDisabledItem(isDisabledByHexa: false),
            userAgentsRoot: userRoot))
        XCTAssertNil(StartupPlanner.restorePlan(
            for: makeItem(
                path: "/Users/hexa-test-home/Library/LaunchAgents/com.example.helper.plist",
                isDisabledByHexa: true),
            userAgentsRoot: userRoot))
    }

    // DoD: restore accepts only a ".plist.disabled" direct child of the
    // user root: system, symlink, nested and sibling paths are refused.
    func testRestorePlanRefusesSystemSymlinkNestedAndSibling() {
        XCTAssertNil(StartupPlanner.restorePlan(
            for: makeDisabledItem(
                path: "/Library/LaunchAgents/com.example.helper.plist.disabled",
                domain: .systemAgents),
            userAgentsRoot: userRoot))
        XCTAssertNil(StartupPlanner.restorePlan(
            for: makeDisabledItem(isSymlink: true),
            userAgentsRoot: userRoot))
        XCTAssertNil(StartupPlanner.restorePlan(
            for: makeDisabledItem(
                path: "/Users/hexa-test-home/Library/LaunchAgents/nested/com.example.helper.plist.disabled"),
            userAgentsRoot: userRoot))
        XCTAssertNil(StartupPlanner.restorePlan(
            for: makeDisabledItem(
                path: "/Users/hexa-test-home/Library/LaunchAgents2/com.example.helper.plist.disabled"),
            userAgentsRoot: userRoot))
    }

    // DoD: restore refuses a disabled item whose plist no longer parses.
    func testRestorePlanRefusesParseFailedDisabledItem() {
        XCTAssertNil(StartupPlanner.restorePlan(
            for: makeItem(
                path: "/Users/hexa-test-home/Library/LaunchAgents/com.example.helper.plist.disabled",
                isDisabledByHexa: true,
                parseFailed: true),
            userAgentsRoot: userRoot))
    }

    // DoD: restore refuses a disabled item with a protected label.
    func testRestorePlanRefusesProtectedDisabledItem() {
        XCTAssertNil(StartupPlanner.restorePlan(
            for: makeItem(
                path: "/Users/hexa-test-home/Library/LaunchAgents/com.apple.helper.plist.disabled",
                label: "com.apple.helper",
                isDisabledByHexa: true),
            userAgentsRoot: userRoot))
    }
}
