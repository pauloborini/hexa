// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import XCTest

@testable import Hexa

final class MixerSimulatorAttributionTests: XCTestCase {
    func testOwningRegularAppReturnsResponsibleWhenItIsRegular() {
        let owner = MixerRoutingSupport.owningRegularAppPid(
            responsiblePid: 100,
            isRegularApp: { $0 == 100 },
            parentPid: { _ in 0 }
        )
        XCTAssertEqual(owner, 100)
    }

    func testOwningRegularAppWalksParentChainToNearestRegularApp() {
        // Helper detached from the responsibility chain: only the BSD
        // parent chain leads back to the regular app that spawned it.
        let parents: [pid_t: pid_t] = [100: 101, 101: 102]
        let owner = MixerRoutingSupport.owningRegularAppPid(
            responsiblePid: 100,
            isRegularApp: { $0 == 102 },
            parentPid: { parents[$0] ?? 0 }
        )
        XCTAssertEqual(owner, 102)
    }

    func testOwningRegularAppStopsAtLaunchdForSimulatorTrampolineChain() {
        // A simulated app's chain ends at launchd (pid 1): no regular app
        // owns it, so the caller falls back to the simulator host.
        let parents: [pid_t: pid_t] = [200: 201, 201: 1]
        let owner = MixerRoutingSupport.owningRegularAppPid(
            responsiblePid: 200,
            isRegularApp: { _ in false },
            parentPid: { parents[$0] ?? 0 }
        )
        XCTAssertNil(owner)
    }

    func testOwningRegularAppRejectsNonPositivePid() {
        XCTAssertNil(MixerRoutingSupport.owningRegularAppPid(
            responsiblePid: 0, isRegularApp: { _ in true }, parentPid: { _ in 0 }))
        XCTAssertNil(MixerRoutingSupport.owningRegularAppPid(
            responsiblePid: -3, isRegularApp: { _ in true }, parentPid: { _ in 0 }))
    }

    func testOwningRegularAppHonorsSearchDepthCap() {
        // Regular app seven steps up is beyond owningAppSearchDepth (6).
        let owner = MixerRoutingSupport.owningRegularAppPid(
            responsiblePid: 100,
            isRegularApp: { $0 == 107 },
            parentPid: { pid_t($0 + 1) }
        )
        XCTAssertNil(owner)
    }

    private let trampoline = MixerRoutingSupport.simulatorTrampolineBundleIdentifier
    private let deviceHub = "com.apple.dt.Devices"
    private let simulatorApp = "com.apple.iphonesimulator"

    func testSimulatorHostPrefersDeviceHubWhenBothHostsRun() {
        let host = MixerRoutingSupport.simulatorHostIdentifier(
            responsibleBundleIdentifier: trampoline,
            runningBundleIdentifiers: [simulatorApp, deviceHub])
        XCTAssertEqual(host, deviceHub)
    }

    func testSimulatorHostFallsBackToSimulatorApp() {
        let host = MixerRoutingSupport.simulatorHostIdentifier(
            responsibleBundleIdentifier: trampoline,
            runningBundleIdentifiers: [simulatorApp])
        XCTAssertEqual(host, simulatorApp)
    }

    func testSimulatorHostNilWhenNoHostRuns() {
        XCTAssertNil(MixerRoutingSupport.simulatorHostIdentifier(
            responsibleBundleIdentifier: trampoline,
            runningBundleIdentifiers: []))
        XCTAssertNil(MixerRoutingSupport.simulatorHostIdentifier(
            responsibleBundleIdentifier: trampoline,
            runningBundleIdentifiers: ["com.google.Chrome"]))
    }

    func testSimulatorHostNilWhenResponsibleIsNotTheTrampoline() {
        XCTAssertNil(MixerRoutingSupport.simulatorHostIdentifier(
            responsibleBundleIdentifier: deviceHub,
            runningBundleIdentifiers: [deviceHub]))
        XCTAssertNil(MixerRoutingSupport.simulatorHostIdentifier(
            responsibleBundleIdentifier: nil,
            runningBundleIdentifiers: [deviceHub]))
    }
}
