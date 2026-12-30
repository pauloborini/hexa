// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import XCTest

@testable import Hexa

final class CleanerAccountingTests: XCTestCase {
    private let gib: Int64 = 1 << 30

    func testCleanerAddsAllPermanentRemovals() {
        let totals = CleanerSupport.removalTotals([
            .removedPermanently(size: gib),
            .removedPermanently(size: 2 * gib),
        ])

        XCTAssertEqual(totals.freedPermanently, 3 * gib)
        XCTAssertEqual(totals.failed, 0)
    }

    func testCleanerDeletesInPlace() throws {
        let file = try makeScratchDirectory().appendingPathComponent("item")
        try Data("x".utf8).write(to: file)
        try JunkCleaner.removalRunner(file)
        XCTAssertTrue(UninstallerSupport.isConfirmedAbsent(at: file))
    }

    func testFailedItemEntersNoSizeTotal() {
        let totals = CleanerSupport.removalTotals([.failed, .removedPermanently(size: 5)])

        XCTAssertEqual(totals.failed, 1)
        XCTAssertEqual(totals.freedPermanently, 5)
    }

    func testHomebrewRemovalCountsAsPermanent() {
        let totals = UninstallerSupport.removalTotals([.removedPermanently(size: 3 * gib)])

        XCTAssertEqual(totals.freedPermanently, 3 * gib)
        XCTAssertEqual(totals.movedToTrash, 0)
    }

    func testMovedLeftoverCountsAsMovedAndNotAsFreed() {
        let totals = UninstallerSupport.removalTotals([
            .removedPermanently(size: 3 * gib),
            .movedToTrash(size: 4_096),
        ])

        XCTAssertEqual(totals.freedPermanently, 3 * gib)
        XCTAssertEqual(totals.movedToTrash, 4_096)
    }

    // MARK: Confirmed absence (Finder branch classification)

    /// A unique scratch folder under the system temporary directory, removed
    /// when the test ends. Never a real user path.
    private func makeScratchDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("hexa-accounting-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testConfirmedAbsenceIsFalseForAnExistingFile() throws {
        let file = try makeScratchDirectory().appendingPathComponent("present.txt")
        try Data("x".utf8).write(to: file)

        XCTAssertFalse(UninstallerSupport.isConfirmedAbsent(at: file))
    }

    func testConfirmedAbsenceIsTrueForAMissingPath() throws {
        let root = try makeScratchDirectory()

        XCTAssertTrue(UninstallerSupport.isConfirmedAbsent(at: root.appendingPathComponent("missing.txt")))
    }

    func testConfirmedAbsenceIsFalseForADanglingSymlink() throws {
        let root = try makeScratchDirectory()
        let link = root.appendingPathComponent("dangling")
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: root.appendingPathComponent("no-target"))

        XCTAssertFalse(UninstallerSupport.isConfirmedAbsent(at: link))
    }
}
