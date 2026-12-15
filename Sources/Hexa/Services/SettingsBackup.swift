// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import AppKit
import Darwin
import Darwin.membership
import UniformTypeIdentifiers

/// Settings backup: writes the exportable preferences to a plist and brings
/// one back in. Importing replaces the current preferences and relaunches, so
/// every service, panel and status item comes back from a clean state instead
/// of chasing 25 live re-syncs.
enum SettingsBackup {
    /// Shows the save panel and writes the file. nil = user cancelled.
    @discardableResult
    static func runExportPanel() -> Bool? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Hexa Settings.plist"
        panel.allowedContentTypes = [.propertyList]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let data = currentSettingsData() else { return false }
        return writeExport(data, to: url)
    }

    /// Owner-only export: the staging file is created inside a private
    /// folder beside the destination (same volume, so the rename stays
    /// atomic). The folder's inherited extended ACL is cleared and its mode
    /// set to 0700 before the file exists, so the file inherits no entry and
    /// no other user can reach it at any moment, not even through a
    /// descriptor opened early. The file is written at 0600, checked, and
    /// renamed over the resolved destination. A destination on a volume that
    /// ignores ownership or through a symlink to a directory is refused with
    /// nothing written, a broad ACL still present after the write refuses
    /// the export, and the private folder and anything in it are always
    /// removed, so a failure leaves the destination as it was. Writing the
    /// resolved path preserves a symlink's target instead of replacing the
    /// link itself.
    static func writeExport(_ data: Data, to url: URL) -> Bool {
        let manager = FileManager.default
        let target = destinationTarget(for: url)
        guard let target, capabilitiesAllowOwnerOnlyWrite(at: target) else { return false }
        let directory = target.deletingLastPathComponent()
        let stagingDirectory = directory.appendingPathComponent(".hexa-settings-\(UUID().uuidString)")
        guard mkdir(stagingDirectory.path, 0o700) == 0 else { return false }
        defer { try? manager.removeItem(at: stagingDirectory) }
        guard makePrivate(stagingDirectory) else { return false }
        let staging = stagingDirectory.appendingPathComponent("settings.tmp")
        let descriptor = open(staging.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard writeAll(data, to: handle), (try? handle.synchronize()) != nil else {
            handle.closeFile()
            return false
        }
        handle.closeFile()
        let verified = (try? Data(contentsOf: staging)) == data
            && posixPermissions(of: staging) == 0o600
            && !broadACLPresent(on: staging)
        guard verified, rename(staging.path, target.path) == 0 else { return false }
        syncDirectory(directory)
        return posixPermissions(of: target) == 0o600
            && (try? Data(contentsOf: target)) == data
            && !broadACLPresent(on: target)
    }

    /// Clears the folder's inherited extended ACL and sets it to 0700, then
    /// confirms both, so only the owner can look inside it.
    private static func makePrivate(_ directory: URL) -> Bool {
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        guard clearExtendedACL(descriptor), fchmod(descriptor, 0o700) == 0 else { return false }
        return posixPermissions(of: directory) == 0o700 && !broadACLPresent(on: directory)
    }

    private static func writeAll(_ data: Data, to handle: FileHandle) -> Bool {
        var offset = 0
        while offset < data.count {
            let written = data.withUnsafeBytes { bytes -> Int in
                guard let base = bytes.baseAddress?.advanced(by: offset) else { return -1 }
                return write(handle.fileDescriptor, base, data.count - offset)
            }
            guard written > 0 else { return false }
            offset += written
        }
        return data.isEmpty || offset == data.count
    }

    /// Replaces the open item's extended ACL with an empty one, so only the
    /// owner and the POSIX mode decide who can reach it. A volume that holds
    /// no extended ACLs at all (ENOTSUP) already leaves the mode alone.
    private static func clearExtendedACL(_ descriptor: Int32) -> Bool {
        guard let empty = acl_init(0) else { return false }
        defer { _ = acl_free(UnsafeMutableRawPointer(empty)) }
        return acl_set_fd_np(descriptor, empty, ACL_TYPE_EXTENDED) == 0 || errno == ENOTSUP
    }

    private static func posixPermissions(of url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
    }

    private static func syncDirectory(_ url: URL) {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        _ = fsync(descriptor)
    }

    /// The path the export really lands on: symlinks resolved, so a link to a
    /// regular file keeps pointing at the file just written. An existing
    /// directory (reached directly or through a link) or a non-file leaves
    /// nothing safe to write.
    private static func destinationTarget(for url: URL) -> URL? {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDirectory)
        guard !exists || !isDirectory.boolValue else { return nil }
        if exists {
            var info = stat()
            guard stat(resolved.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        }
        return resolved
    }

    /// The destination volume must honor ownership (POSIX permissions): on a
    /// volume that ignores them, 0600 would be a promise the file system
    /// breaks, so the export is refused before anything is written. A volume
    /// can support permissions and still be mounted ignoring ownership
    /// (`noowners`, the Finder's "Ignore ownership on this volume"): every
    /// user is then treated as the owner, so that mount is refused too.
    private static func capabilitiesAllowOwnerOnlyWrite(at url: URL) -> Bool {
        // Ask about the destination's own directory: a not-yet-created file
        // on a path whose links are still unresolved can report no volume.
        let directory = url.deletingLastPathComponent()
        guard let values = try? directory.resourceValues(forKeys: [.volumeSupportsAccessPermissionsKey]),
              values.volumeSupportsAccessPermissions == true
        else { return false }
        var mount = statfs()
        guard statfs(directory.path, &mount) == 0 else { return false }
        return mount.f_flags & UInt32(MNT_IGNORE_OWNERSHIP) == 0
    }

    /// Broad ACL check: any ALLOW entry that grants read or write to anyone
    /// but our own user, or the right to rewrite the file's security or
    /// owner (which lets them grant themselves read), means the file could
    /// be read by someone else despite 0600. DENY entries only withhold
    /// access, so they never widen it, and ownership itself is enforced by
    /// the mode, so entries for our own user never widen access either. An
    /// ACL, entry or owner identity that cannot be read exempts nothing, so
    /// the check fails closed; only a file with no extended ACL, or on a
    /// volume that cannot hold one (ENOTSUP), passes.
    private static func broadACLPresent(on url: URL) -> Bool {
        errno = 0
        let acl = acl_get_file(url.path, ACL_TYPE_EXTENDED)
        guard let acl else { return errno != ENOENT && errno != ENOTSUP }
        defer { _ = acl_free(UnsafeMutableRawPointer(acl)) }
        let owner = ownerUUID()
        var entryID: Int32 = ACL_FIRST_ENTRY.rawValue
        while true {
            var entry: acl_entry_t? = nil
            guard acl_get_entry(acl, entryID, &entry) == 0, let entry else { break }
            if broadACLEntry(entry, owner: owner) { return true }
            entryID = ACL_NEXT_ENTRY.rawValue
        }
        return false
    }

    /// The membership UUID of our effective user, the identity extended ACL
    /// entries name (their qualifier is a guid_t, never a uid).
    private static func ownerUUID() -> [UInt8]? {
        var uuid = [UInt8](repeating: 0, count: 16)
        guard mbr_uid_to_uuid(geteuid(), &uuid) == 0 else { return nil }
        return uuid
    }

    private static func broadACLEntry(_ entry: acl_entry_t, owner: [UInt8]?) -> Bool {
        var tag: acl_tag_t = ACL_UNDEFINED_TAG
        guard acl_get_tag_type(entry, &tag) == 0 else { return true }
        guard tag == ACL_EXTENDED_ALLOW else { return false }
        var permset: acl_permset_t? = nil
        guard acl_get_permset(entry, &permset) == 0, let permset else { return true }
        let widening: [acl_perm_t] = [ACL_READ_DATA, ACL_WRITE_DATA, ACL_APPEND_DATA,
                                      ACL_READ_EXTATTRIBUTES, ACL_WRITE_EXTATTRIBUTES,
                                      ACL_WRITE_SECURITY, ACL_CHANGE_OWNER]
        // acl_get_perm_np answers 1 (set), 0 (clear) or -1 (unreadable):
        // anything but a clear answer counts as granted.
        guard widening.contains(where: { acl_get_perm_np(permset, $0) != 0 }) else { return false }
        guard let owner, let qualifier = acl_get_qualifier(entry) else { return true }
        defer { _ = acl_free(qualifier) }
        let qualifierUUID = Array(UnsafeRawBufferPointer(start: qualifier, count: MemoryLayout<guid_t>.size))
        return qualifierUUID != owner
    }

    private static func currentSettingsData() -> Data? {
        let defaults = UserDefaults.standard
        // object(forKey:) sees through to registered defaults, so the file is
        // a complete snapshot: importing it reproduces this exact setup even
        // where the user never touched a control.
        let payload = SettingsBackupSupport.payload(appVersion: AppInfo.version) {
            defaults.object(forKey: $0)
        }
        return try? PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0)
    }

    /// The settings as they were before the last import, in the export
    /// format, so an import can be undone like any other backup.
    static var previousSettingsURL: URL? {
        PrivateFileStore.containerURL?.appendingPathComponent("Settings Before Import.plist")
    }

    static var hasPreviousSettings: Bool {
        guard let url = previousSettingsURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// Shows the open panel; nil = user cancelled.
    static func runImportPanel() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList, .xml]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    /// Reads and validates a backup; nil when the file is not one of ours.
    static func readSettings(at url: URL) -> [String: Any]? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        var coordinatedData: Data?
        let coordinator = NSFileCoordinator()
        var error: NSError?
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { readURL in
            coordinatedData = try? Data(contentsOf: readURL)
        }
        guard let data = coordinatedData ?? (try? Data(contentsOf: url)),
              let payload = try? PropertyListSerialization.propertyList(from: data,
                                                                        options: [],
                                                                        format: nil) as? [String: Any]
        else { return nil }
        return SettingsBackupSupport.sanitizedSettings(from: payload)
    }

    enum ImportFailure {
        /// Nothing was imported: without a copy, the import could not be undone.
        case copyNotSaved
        /// The settings are in place but the app is still running on the old
        /// ones; only a quit and reopen applies them.
        case relaunchNotStarted
    }

    /// Keeps a copy of the current settings, clears the exportable keys
    /// (unset ones fall back to their registered defaults), writes the file's
    /// values and relaunches. Returns only when the app stays open.
    static func applyAndRelaunch(settings: [String: Any]) -> ImportFailure? {
        guard let copyURL = previousSettingsURL,
              let container = PrivateFileStore.containerURL,
              PrivateFileStore.createDirectory(at: container),
              let current = currentSettingsData(),
              PrivateFileStore.write(current, to: copyURL)
        else { return .copyNotSaved }
        let defaults = UserDefaults.standard
        let hadWindowManager = AppFeature.windowManager.isAvailable
        for key in SettingsBackupSupport.keysToClear(whenImporting: settings) {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in settings {
            defaults.set(value, forKey: key)
        }
        SystemShortcutTakeover.clearRecordedTakeOvers()
        if hadWindowManager { WindowManagerService.shared.suspend() }
        if FeatureRuntime.shared.relaunchApp() { return nil }
        FeatureRuntime.shared.sync([.windowManager])
        return .relaunchNotStarted
    }
}
