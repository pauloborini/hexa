// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Darwin
import Foundation

/// Status read from one `launchctl print gui/<uid>/<label>` output.
/// A nil field means the value was absent or not understood.
struct StartupPrintStatus: Equatable {
    var plistPath: String?
    var state: String?
    var pid: Int?
    var lastExitCode: Int?

    init(plistPath: String? = nil, state: String? = nil, pid: Int? = nil, lastExitCode: Int? = nil) {
        self.plistPath = plistPath
        self.state = state
        self.pid = pid
        self.lastExitCode = lastExitCode
    }
}

enum StartupJobStatus: Equatable {
    case loaded(StartupPrintStatus)
    case absent
    case unknown

    func isLoaded(from url: URL) -> Bool {
        guard case .loaded(let details) = self, let path = details.plistPath,
              path.hasPrefix("/") else { return false }
        return URL(fileURLWithPath: path).standardizedFileURL == url.standardizedFileURL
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

    static func isDisabled(label: String, plistDefault: Bool, in output: String) -> Bool? {
        let lines = output.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        if lines.contains("disabled services = {}") { return plistDefault }
        guard let start = lines.firstIndex(of: "disabled services = {"),
              let end = lines[(start + 1)...].firstIndex(of: "}") else { return nil }
        let key = "\"\(label)\""
        for entry in lines[(start + 1)..<end] where !entry.isEmpty {
            guard let separator = entry.range(of: "=>") else { return nil }
            let entryKey = entry[..<separator.lowerBound].trimmingCharacters(in: .whitespaces)
            guard entryKey.first == "\"", entryKey.last == "\"" else { return nil }
            guard entryKey == key else { continue }
            switch entry[separator.upperBound...].trimmingCharacters(in: .whitespaces) {
            case "disabled", "true": return true
            case "enabled", "false": return false
            default: return nil
            }
        }
        return plistDefault
    }

    static func printStatus(exitCode: Int32, output: String, label: String) -> StartupJobStatus {
        if exitCode == 0 { return .loaded(parsePrintOutput(output)) }
        // launchd reports a missing service as 113. Require the service-specific
        // diagnostic as well, since a missing GUI domain is inconclusive.
        let missingService = "Could not find service \"\(label)\" in domain"
        if exitCode == 113, output.split(whereSeparator: \.isNewline).contains(where: {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix(missingService)
        }) {
            return .absent
        }
        return .unknown
    }

    /// Reads service fields without interpreting nested values as job status.
    static func parsePrintOutput(_ text: String) -> StartupPrintStatus {
        let lines = text.split(whereSeparator: \.isNewline)
        let firstLine = lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let isJobBlock = firstLine?.trimmingCharacters(in: .whitespaces).hasSuffix(" = {") == true
        var status = StartupPrintStatus()
        for rawLine in lines {
            if isJobBlock {
                if rawLine == "}" { break }
                guard rawLine.hasPrefix("\t"), rawLine.dropFirst().first?.isWhitespace == false else { continue }
            }
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if rawLine.hasPrefix("\tpath = "), status.plistPath == nil {
                let value = String(rawLine.dropFirst("\tpath = ".count))
                status.plistPath = value.isEmpty ? nil : value
            } else if line.hasPrefix("state =") {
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
