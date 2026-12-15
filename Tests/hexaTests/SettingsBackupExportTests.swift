// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Darwin
import XCTest

@testable import Hexa

/// The exported backup is private to its owner from the moment it exists,
/// whatever the destination folder inherits, and a failure leaves nothing
/// behind.
final class SettingsBackupExportTests: XCTestCase {
    private var folder: URL!
    private let payload = Data("<plist>settings</plist>".utf8)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("hexa-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        _ = try? run("/bin/chmod", "-R", "-N", folder.path)
        try? FileManager.default.removeItem(at: folder)
    }

    @discardableResult
    private func run(_ tool: String, _ arguments: String...) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func mode(_ url: URL) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? -1
    }

    private func hasExtendedACL(_ url: URL) -> Bool {
        errno = 0
        guard let acl = acl_get_file(url.path, ACL_TYPE_EXTENDED) else { return false }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        var entry: acl_entry_t?
        return acl_get_entry(acl, ACL_FIRST_ENTRY.rawValue, &entry) == 0
    }

    private func leftovers() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".hexa-settings-") }
    }

    func testNewExportIsOwnerOnly() throws {
        let target = folder.appendingPathComponent("Hexa Settings.plist")
        XCTAssertTrue(SettingsBackup.writeExport(payload, to: target))
        XCTAssertEqual(try Data(contentsOf: target), payload)
        XCTAssertEqual(try mode(target), 0o600)
        XCTAssertFalse(hasExtendedACL(target))
        XCTAssertEqual(try leftovers(), [])
    }

    func testExistingReadableFileIsReplacedByAPrivateOne() throws {
        let target = folder.appendingPathComponent("Hexa Settings.plist")
        try Data("old".utf8).write(to: target)
        chmod(target.path, 0o644)
        XCTAssertEqual(try run("/bin/chmod", "+a", "everyone allow read", target.path), 0)
        XCTAssertTrue(SettingsBackup.writeExport(payload, to: target))
        XCTAssertEqual(try Data(contentsOf: target), payload)
        XCTAssertEqual(try mode(target), 0o600)
        XCTAssertFalse(hasExtendedACL(target))
    }

    func testInheritedACLsNeverReachTheExport() throws {
        XCTAssertEqual(try run("/bin/chmod", "+a",
                               "everyone allow read,list,search,readattr,file_inherit,directory_inherit",
                               folder.path), 0)
        XCTAssertEqual(try run("/bin/chmod", "+a",
                               "everyone deny delete,file_inherit,directory_inherit", folder.path), 0)
        let target = folder.appendingPathComponent("Hexa Settings.plist")
        XCTAssertTrue(SettingsBackup.writeExport(payload, to: target))
        XCTAssertEqual(try Data(contentsOf: target), payload)
        XCTAssertEqual(try mode(target), 0o600)
        XCTAssertEqual(try leftovers(), [])
    }

    func testSymlinkToAFileKeepsTheLinkAndWritesItsTarget() throws {
        let real = folder.appendingPathComponent("real.plist")
        try Data("old".utf8).write(to: real)
        let link = folder.appendingPathComponent("link.plist")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertTrue(SettingsBackup.writeExport(payload, to: link))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), real.path)
        XCTAssertEqual(try Data(contentsOf: real), payload)
        XCTAssertEqual(try mode(real), 0o600)
    }

    func testDirectoryDestinationsAreRefusedWithNothingWritten() throws {
        let directory = folder.appendingPathComponent("dir", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let link = folder.appendingPathComponent("dir-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory)
        XCTAssertFalse(SettingsBackup.writeExport(payload, to: directory))
        XCTAssertFalse(SettingsBackup.writeExport(payload, to: link))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
        XCTAssertEqual(try leftovers(), [])
    }
}
