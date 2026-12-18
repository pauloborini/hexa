// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import XCTest

@testable import Hexa

final class StartupManagerLaunchctlTests: XCTestCase {

    // MARK: - bootoutArguments

    func testBootoutArgumentsExactArgv() {
        XCTAssertEqual(
            StartupLaunchctl.bootoutArguments(label: "com.example.agent", uid: 501),
            ["bootout", "gui/501/com.example.agent"])
    }

    func testBootoutArgumentsRejectUnsafeLabels() {
        XCTAssertNil(StartupLaunchctl.bootoutArguments(label: "com/example", uid: 501))
        XCTAssertNil(StartupLaunchctl.bootoutArguments(label: "com..example", uid: 501))
        XCTAssertNil(StartupLaunchctl.bootoutArguments(label: "com example", uid: 501))
        XCTAssertNil(StartupLaunchctl.bootoutArguments(label: "", uid: 501))
        XCTAssertNil(StartupLaunchctl.bootoutArguments(
            label: String(repeating: "a", count: 201), uid: 501))
    }

    func testBootoutArgumentsAcceptsLabelAtLimit() {
        let label = String(repeating: "a", count: 200)
        XCTAssertEqual(
            StartupLaunchctl.bootoutArguments(label: label, uid: 501),
            ["bootout", "gui/501/\(label)"])
    }

    // MARK: - bootstrapArguments

    func testBootstrapArgumentsExactArgv() {
        XCTAssertEqual(
            StartupLaunchctl.bootstrapArguments(
                plistPath: "/Users/test/Library/LaunchAgents/com.example.agent.plist",
                uid: 501),
            ["bootstrap", "gui/501",
             "/Users/test/Library/LaunchAgents/com.example.agent.plist"])
    }

    func testBootstrapArgumentsRejectDisabledSuffix() {
        XCTAssertNil(StartupLaunchctl.bootstrapArguments(
            plistPath: "/Users/test/Library/LaunchAgents/com.example.agent.plist.disabled",
            uid: 501))
    }

    func testBootstrapArgumentsRejectParentComponent() {
        XCTAssertNil(StartupLaunchctl.bootstrapArguments(
            plistPath: "/Users/test/Library/../LaunchAgents/com.example.agent.plist",
            uid: 501))
        XCTAssertNil(StartupLaunchctl.bootstrapArguments(
            plistPath: "../com.example.agent.plist", uid: 501))
    }

    func testBootstrapArgumentsRejectEmptyPath() {
        XCTAssertNil(StartupLaunchctl.bootstrapArguments(plistPath: "", uid: 501))
    }

    // MARK: - printArguments

    func testPrintArgumentsExactArgv() {
        XCTAssertEqual(
            StartupLaunchctl.printArguments(label: "com.example.agent", uid: 501),
            ["print", "gui/501/com.example.agent"])
    }

    func testPrintArgumentsRejectUnsafeLabels() {
        XCTAssertNil(StartupLaunchctl.printArguments(label: "com/example", uid: 501))
        XCTAssertNil(StartupLaunchctl.printArguments(label: "com..example", uid: 501))
        XCTAssertNil(StartupLaunchctl.printArguments(label: "com example", uid: 501))
        XCTAssertNil(StartupLaunchctl.printArguments(label: "", uid: 501))
        XCTAssertNil(StartupLaunchctl.printArguments(
            label: String(repeating: "a", count: 201), uid: 501))
    }

    // MARK: - parsePrintOutput

    func testParsePrintOutputExtractsStatePidAndLastExitCode() {
        let text = """
        gui/501/com.example.agent = {
        \tactive count = 1
        \tpath = /Users/test/Library/LaunchAgents/com.example.agent.plist
        \ttype = LaunchAgent
        \tstate = running
        \tprogram = /usr/bin/example
        \targuments = {
        \t\t/usr/bin/example
        \t}
        \tpid = 4242
        \tlast exit code = 0
        }
        """

        XCTAssertEqual(
            StartupLaunchctl.parsePrintOutput(text),
            StartupPrintStatus(plistPath: "/Users/test/Library/LaunchAgents/com.example.agent.plist",
                               state: "running", pid: 4242, lastExitCode: 0))
    }

    func testParsePrintOutputToleratesTabsSpacesAndNonNumericFields() {
        let text = "\t  state = waiting   \n\tpid = not-a-number\n   last exit code = 1  \n"

        XCTAssertEqual(
            StartupLaunchctl.parsePrintOutput(text),
            StartupPrintStatus(state: "waiting", pid: nil, lastExitCode: 1))
    }

    func testLaunchctlStatusDistinguishesAbsenceFromUnknownOutput() {
        XCTAssertEqual(
            StartupLaunchctl.parsePrintOutput(""),
            StartupPrintStatus(state: nil, pid: nil, lastExitCode: nil))
        let label = "com.example.agent"
        let missing = "Could not find service \"\(label)\" in domain for user gui: 501"
        XCTAssertEqual(StartupLaunchctl.printStatus(exitCode: 113, output: missing, label: label), .absent)
        XCTAssertEqual(StartupLaunchctl.printStatus(exitCode: -1, output: missing, label: label), .unknown)
        XCTAssertEqual(StartupLaunchctl.printStatus(exitCode: 113, output: "", label: label), .unknown)

        let preferences = """
        disabled services = {
            "com.example.agent" => disabled
            "com.example.agent2" => enabled
            "com.example.legacy" => true
        }
        """
        XCTAssertEqual(StartupLaunchctl.isDisabled(label: label, plistDefault: false, in: preferences), true)
        XCTAssertEqual(StartupLaunchctl.isDisabled(label: "com.example.agent2", plistDefault: true,
                                                   in: preferences), false)
        XCTAssertEqual(StartupLaunchctl.isDisabled(label: "com.example.legacy", plistDefault: false,
                                                   in: preferences), true)
        XCTAssertEqual(StartupLaunchctl.isDisabled(label: "com.example.other", plistDefault: true,
                                                   in: preferences), true)
        XCTAssertNil(StartupLaunchctl.isDisabled(label: label, plistDefault: true, in: ""))
        XCTAssertNil(StartupLaunchctl.isDisabled(label: label, plistDefault: false,
                                                 in: "disabled services = {\n\"\(label)\" => disabled"))
    }

    func testParsePrintOutputReturnsUnknownForForeignText() {
        let text = """
        something entirely unrelated
        state park = open
        pids = 12
        last exit codes = 3
        """

        XCTAssertEqual(
            StartupLaunchctl.parsePrintOutput(text),
            StartupPrintStatus(state: nil, pid: nil, lastExitCode: nil))
    }
}
