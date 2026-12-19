// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Foundation
import XCTest

@testable import Hexa

/// Pins the startup-manager inventory model: launchd plist parsing into
/// `StartupLaunchItem` and the orphan classification. Every plist is a
/// literal dictionary and every path is a string that is never touched,
/// so no test reads the real LaunchAgents or LaunchDaemons folders.
final class StartupManagerInventoryTests: XCTestCase {
    private let plistURL = URL(fileURLWithPath:
        "/Users/hexa-test-home/Library/LaunchAgents/com.example.helper.plist")

    /// Builds an item directly, with only the fields under test set.
    private func makeItem(label: String? = "com.example.helper",
                          executables: [String] = ["/opt/example/bin/helper"],
                          parseFailed: Bool = false) -> StartupLaunchItem {
        StartupLaunchItem(
            plistURL: plistURL,
            domain: .userAgents,
            label: label,
            executables: executables,
            runAtLoad: false,
            keepAlive: .disabled,
            startInterval: nil,
            calendar: nil,
            disabledInPlist: false,
            isSymlink: false,
            isDisabledByHexa: false,
            parseFailed: parseFailed)
    }

    // MARK: - Parsing triggers and flags

    /// A full-featured plist: every trigger and flag lands on the model,
    /// and the symlink/disabled facts pass through untouched.
    func testModelParsesTriggersFlagsAndExecutables() {
        let plist: [String: Any] = [
            "Label": "com.example.helper",
            "Program": "/opt/example/bin/helper",
            "ProgramArguments": ["/usr/bin/true", "--example"],
            "RunAtLoad": true,
            "KeepAlive": true,
            "StartInterval": 60,
            "Disabled": true,
        ]

        let item = StartupInventory.model(
            from: plist, plistURL: plistURL, domain: .userAgents,
            isSymlink: true, isDisabledByHexa: true)

        XCTAssertEqual(item.label, "com.example.helper")
        XCTAssertEqual(item.domain, .userAgents)
        XCTAssertEqual(item.executables, ["/opt/example/bin/helper"])
        XCTAssertTrue(item.runAtLoad)
        XCTAssertEqual(item.keepAlive, .enabled)
        XCTAssertEqual(item.startInterval, TimeInterval(60))
        XCTAssertTrue(item.disabledInPlist)
        XCTAssertTrue(item.isSymlink)
        XCTAssertTrue(item.isDisabledByHexa)
        XCTAssertFalse(item.parseFailed)
    }

    /// Absent keys take launchd's own defaults: not run at load, never
    /// kept alive, no interval, no calendar schedule, not disabled.
    func testModelDefaultsAbsentKeys() {
        let plist: [String: Any] = [
            "Label": "com.example.helper",
            "Program": "/opt/example/bin/helper",
        ]

        let item = StartupInventory.model(
            from: plist, plistURL: plistURL, domain: .systemAgents,
            isSymlink: false, isDisabledByHexa: false)

        XCTAssertEqual(item.domain, .systemAgents)
        XCTAssertFalse(item.runAtLoad)
        XCTAssertEqual(item.keepAlive, .disabled)
        XCTAssertNil(item.startInterval)
        XCTAssertNil(item.calendar)
        XCTAssertFalse(item.disabledInPlist)
        XCTAssertFalse(item.parseFailed)
    }

    /// KeepAlive false is "never", and a bool NSNumber from a real plist
    /// still reads as "always".
    func testModelKeepAliveBooleanSpellings() {
        let off: [String: Any] = ["Label": "com.example.helper", "KeepAlive": false]
        XCTAssertEqual(
            StartupInventory.model(from: off, plistURL: plistURL, domain: .userAgents,
                                   isSymlink: false, isDisabledByHexa: false).keepAlive,
            .disabled)

        let on: [String: Any] = ["Label": "com.example.helper",
                                 "KeepAlive": NSNumber(value: true)]
        XCTAssertEqual(
            StartupInventory.model(from: on, plistURL: plistURL, domain: .userAgents,
                                   isSymlink: false, isDisabledByHexa: false).keepAlive,
            .enabled)
    }

    /// A KeepAlive dictionary summarizes as its sorted condition keys.
    func testModelKeepAliveDictionaryJoinsSortedKeys() {
        let plist: [String: Any] = [
            "Label": "com.example.helper",
            "KeepAlive": ["SuccessfulExit": false, "NetworkState": true],
        ]

        let item = StartupInventory.model(
            from: plist, plistURL: plistURL, domain: .userAgents,
            isSymlink: false, isDisabledByHexa: false)

        XCTAssertEqual(item.keepAlive, .conditions(["NetworkState", "SuccessfulExit"]))
    }

    /// StartInterval arrives as an NSNumber in real plists.
    func testModelStartIntervalFromNSNumber() {
        let plist: [String: Any] = [
            "Label": "com.example.helper",
            "StartInterval": NSNumber(value: 3600),
        ]

        let item = StartupInventory.model(
            from: plist, plistURL: plistURL, domain: .systemDaemons,
            isSymlink: false, isDisabledByHexa: false)

        XCTAssertEqual(item.startInterval, TimeInterval(3600))
    }

    /// StartCalendarInterval: a dictionary joins its sorted keys, an
    /// array counts its schedules, and any other present value is
    /// simply "scheduled".
    func testModelStartCalendarIntervalSummaries() {
        let url = plistURL
        func summary(_ value: Any) -> StartupCalendar? {
            let plist: [String: Any] = ["Label": "com.example.helper",
                                        "StartCalendarInterval": value]
            return StartupInventory.model(
                from: plist, plistURL: url, domain: .userAgents,
                isSymlink: false, isDisabledByHexa: false).calendar
        }

        XCTAssertEqual(summary(["Minute": 0, "Hour": 3]), .fields(["Hour", "Minute"]))
        XCTAssertEqual(summary([["Hour": 3], ["Hour": 9]]), .scheduleCount(2))
        XCTAssertEqual(summary([["Hour": 3]]), .scheduleCount(1))
        XCTAssertEqual(summary("daily"), .scheduled)
    }

    // MARK: - Classification

    /// Two signals and only two: every executable gone, and the label
    /// has no living owner. The owner closure receives the label.
    func testClassificationOrphanNeedsBothSignals() {
        let item = makeItem(label: "com.example.gone",
                            executables: ["/opt/gone/bin/helper"])
        var ownerLabel: String?

        let result = StartupInventory.classification(
            for: item,
            executablePresence: { _ in .missing },
            hasLivingOwner: { label in
                ownerLabel = label
                return false
            })

        XCTAssertEqual(result, .orphan)
        XCTAssertEqual(ownerLabel, "com.example.gone")
    }

    /// Every executable gone but a living owner found: not an orphan.
    func testClassificationLivingOwnerIsNormal() {
        let result = StartupInventory.classification(
            for: makeItem(),
            executablePresence: { _ in .missing },
            hasLivingOwner: { _ in true })

        XCTAssertEqual(result, .normal)
    }

    /// Any surviving executable makes the item normal, and the owner
    /// question is never asked.
    func testClassificationExistingExecutableIsNormalWithoutAskingOwner() {
        let item = makeItem(executables: ["/opt/gone/bin/helper",
                                         "/opt/example/bin/helper"])
        var ownerAsked = false

        let result = StartupInventory.classification(
            for: item,
            executablePresence: { $0 == "/opt/example/bin/helper" ? .present : .missing },
            hasLivingOwner: { _ in
                ownerAsked = true
                return false
            })

        XCTAssertEqual(result, .normal)
        XCTAssertFalse(ownerAsked)
    }

    /// An unavailable volume leaves executable presence inconclusive.
    func testClassificationUnavailableVolumeIsUndecidable() {
        let item = makeItem(executables: ["/Volumes/External/bin/helper"])

        let result = StartupInventory.classification(
            for: item,
            executablePresence: { $0.hasPrefix("/Volumes/") ? .unknown : .missing },
            hasLivingOwner: { _ in false })

        XCTAssertEqual(result, .undecidable)
    }

    /// Missing or non-host executable evidence is inconclusive.
    func testClassificationWithoutHostExecutableEvidenceIsUndecidable() {
        let result = StartupInventory.classification(
            for: makeItem(executables: []),
            executablePresence: { _ in .missing },
            hasLivingOwner: { _ in false })

        XCTAssertEqual(result, .undecidable)

        let item = StartupInventory.model(
            from: ["Label": "com.example.worker", "Program": "/bin/worker", "RootDirectory": "/opt/example/root"],
            plistURL: plistURL, domain: .systemDaemons, isSymlink: false, isDisabledByHexa: false)
        XCTAssertEqual(item.executables, ["/bin/worker"])
        XCTAssertEqual(StartupInventory.classification(for: item, executablePresence: { _ in
            XCTFail("O caminho no host não prova a presença dentro de RootDirectory.")
            return .missing
        }, hasLivingOwner: { _ in false }), .undecidable)
    }

    /// A missing or empty label cannot be classified at all.
    func testClassificationMissingOrEmptyLabelIsUndecidable() {
        let labels: [String?] = [nil, ""]
        for label in labels {
            let result = StartupInventory.classification(
                for: makeItem(label: label),
                executablePresence: { _ in .missing },
                hasLivingOwner: { _ in false })
            XCTAssertEqual(result, .undecidable)
        }
    }

    /// A protected label is never an orphan, even with every executable
    /// gone, and the verdict holds with no executables to check.
    func testClassificationProtectedLabelIsProtected() {
        let gone = StartupInventory.classification(
            for: makeItem(label: "com.apple.example", executables: ["/opt/x/bin/y"]),
            executablePresence: { _ in .missing },
            hasLivingOwner: { _ in false })
        XCTAssertEqual(gone, .protected)

        let noExecutables = StartupInventory.classification(
            for: makeItem(label: "com.apple.example", executables: []),
            executablePresence: { _ in .missing },
            hasLivingOwner: { _ in false })
        XCTAssertEqual(noExecutables, .protected)
    }

    /// A parse failure outranks every other signal, protected included.
    func testClassificationParseFailedIsUndecidable() {
        let result = StartupInventory.classification(
            for: makeItem(label: "com.apple.example", parseFailed: true),
            executablePresence: { _ in .missing },
            hasLivingOwner: { _ in false })

        XCTAssertEqual(result, .undecidable)
    }
}
