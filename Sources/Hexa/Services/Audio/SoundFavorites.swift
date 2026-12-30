// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

/// The devices chosen for the command center's menus, saved as their UIDs, one
/// per line. A device that is away stays chosen and comes back with it.
enum SoundFavorites {
    static func uids(in stored: String) -> [String] {
        stored.split(separator: "\n").map(String.init)
    }

    static func toggling(_ uid: String, in stored: String) -> String {
        var chosen = uids(in: stored)
        if let index = chosen.firstIndex(of: uid) {
            chosen.remove(at: index)
        } else {
            chosen.append(uid)
        }
        return chosen.joined(separator: "\n")
    }

    /// The connected devices to list, always with the one in use among them.
    /// All of them when no chosen device is connected.
    static func offered(from connected: [String], chosen stored: String, current: String?) -> [String] {
        let chosen = Set(uids(in: stored))
        guard connected.contains(where: chosen.contains) else { return connected }
        return connected.filter { chosen.contains($0) || $0 == current }
    }
}
