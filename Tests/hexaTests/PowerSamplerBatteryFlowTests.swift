// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import XCTest

@testable import Hexa

final class PowerSamplerBatteryFlowTests: XCTestCase {
    private func flow(batteryPowerMw: Int? = nil, voltageMv: Int = 0, amperageMa: Int = 0,
                      externalConnected: Bool = false) -> Double? {
        PowerSampler.batteryFlowWatts(batteryPowerMw: batteryPowerMw, voltageMv: voltageMv,
                                      amperageMa: amperageMa, externalConnected: externalConnected)
    }

    private func flowValue(batteryPowerMw: Int? = nil, voltageMv: Int = 0, amperageMa: Int = 0,
                           externalConnected: Bool = false) -> Double {
        if let value = flow(batteryPowerMw: batteryPowerMw, voltageMv: voltageMv,
                            amperageMa: amperageMa, externalConnected: externalConnected) {
            return value
        }
        XCTFail("expected a battery flow value")
        return .nan
    }

    func testBatteryPowerMagnitudeSignsFromNegativeAmperageWhileDischarging() {
        // The reported magnitude is positive even while discharging; the
        // negative amperage carries the direction.
        XCTAssertEqual(flowValue(batteryPowerMw: 8500, amperageMa: -1200, externalConnected: false),
                       -8.5, accuracy: 0.0001)
    }

    func testBatteryPowerMagnitudeIsPositiveWhileCharging() {
        XCTAssertEqual(flowValue(batteryPowerMw: 8500, amperageMa: 900, externalConnected: true),
                       8.5, accuracy: 0.0001)
    }

    func testAmperageSignWinsOverAdapterPresenceWhileBatterySupplements() {
        XCTAssertEqual(flowValue(batteryPowerMw: 8500, amperageMa: -1200, externalConnected: true),
                       -8.5, accuracy: 0.0001)
    }

    func testNoReportedCurrentOffAdapterReadsAsDischarging() {
        XCTAssertEqual(flowValue(batteryPowerMw: 8500, amperageMa: 0, externalConnected: false),
                       -8.5, accuracy: 0.0001)
    }

    func testNoReportedCurrentOnAdapterReadsAsCharging() {
        XCTAssertEqual(flowValue(batteryPowerMw: 8500, amperageMa: 0, externalConnected: true),
                       8.5, accuracy: 0.0001)
    }

    func testMissingBatteryPowerFallsThroughToSignedVoltageTimesAmperage() {
        XCTAssertEqual(flowValue(voltageMv: 11800, amperageMa: -1000), -11.8, accuracy: 0.0001)
        XCTAssertEqual(flowValue(voltageMv: 11800, amperageMa: 1000), 11.8, accuracy: 0.0001)
    }

    func testZeroBatteryPowerFallsThroughToVoltageTimesAmperage() {
        XCTAssertEqual(flowValue(batteryPowerMw: 0, voltageMv: 11800, amperageMa: 1000),
                       11.8, accuracy: 0.0001)
    }

    func testSignedNegativeBatteryPowerFallsThroughToVoltageTimesAmperage() {
        // Hardware that already signs BatteryPower must not be read as a
        // positive magnitude; V x I carries the signed result instead.
        XCTAssertEqual(flowValue(batteryPowerMw: -8500, voltageMv: 11800, amperageMa: -1000),
                       -11.8, accuracy: 0.0001)
    }

    func testNoPowerEvidenceReturnsNil() {
        XCTAssertNil(flow())
        XCTAssertNil(flow(voltageMv: 11800, amperageMa: 0))
        XCTAssertNil(flow(batteryPowerMw: 0, voltageMv: 0, amperageMa: -1000))
    }
}
