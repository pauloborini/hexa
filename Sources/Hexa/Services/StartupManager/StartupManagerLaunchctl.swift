// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Darwin
import Foundation

/// Status read from one `launchctl print gui/<uid>/<label>` output.
/// A nil field means the value was absent or not understood.
struct StartupPrintStatus: Equatable {
    var state: String?
    var pid: Int?
    var lastExitCode: Int?

    init(state: String? = nil, pid: Int? = nil, lastExitCode: Int? = nil) {
        self.state = state
        self.pid = pid
        self.lastExitCode = lastExitCode
    }
}

/// Pure launchctl argument plans for the user domain (`gui/<uid>`),
/// plus a tolerant parser for `launchctl print` output. Nothing here
/// runs a process or touches the filesystem, and no plan ever targets
/// the `system/` domain.
enum StartupLaunchctl {

    static func bootoutArguments(label: String, uid: uid_t) -> [String]? {
        guard UninstallerSupport.isSafeLaunchLabel(label) else { return nil }
        return ["bootout", "gui/\(uid)/\(label)"]
    }

    static func bootstrapArguments(plistPath: String, uid: uid_t) -> [String]? {
        guard !plistPath.isEmpty, plistPath.hasSuffix(".plist"),
              !plistPath.split(separator: "/").contains(where: { $0 == ".." }) else { return nil }
        return ["bootstrap", "gui/\(uid)", plistPath]
    }

    static func printArguments(label: String, uid: uid_t) -> [String]? {
        guard UninstallerSupport.isSafeLaunchLabel(label) else { return nil }
        return ["print", "gui/\(uid)/\(label)"]
    }

    /// Reads `state`, `pid` and `last exit code` from `launchctl print`
    /// output. Lines match after trimming whitespace; a non-numeric
    /// pid or exit code leaves that field nil. Never fails: unknown
    /// output yields an all-nil status.
    static func parsePrintOutput(_ text: String) -> StartupPrintStatus {
        var status = StartupPrintStatus()
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("state =") {
                if status.state == nil {
                    let value = String(line.dropFirst("state =".count))
                        .trimmingCharacters(in: .whitespaces)
                    status.state = value.isEmpty ? nil : value
                }
            } else if line.hasPrefix("pid =") {
                if status.pid == nil {
                    let value = String(line.dropFirst("pid =".count))
                        .trimmingCharacters(in: .whitespaces)
                    status.pid = Int(value)
                }
            } else if line.hasPrefix("last exit code =") {
                if status.lastExitCode == nil {
                    let value = String(line.dropFirst("last exit code =".count))
                        .trimmingCharacters(in: .whitespaces)
                    status.lastExitCode = Int(value)
                }
            }
        }
        return status
    }
}
