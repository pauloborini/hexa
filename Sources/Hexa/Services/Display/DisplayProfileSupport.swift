// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Foundation

/// A named set of display levels the user saved to come back to in one click.
struct DisplayProfile: Codable, Equatable, Identifiable {
    /// What one display was showing when the profile was saved.
    struct Level: Codable, Equatable {
        var extraDimming = false
        /// The display's own backlight level. Nil when only its picture can
        /// be dimmed, or when the level was never known.
        var monitor: Double?
        /// The picture level, for displays dimmed in software.
        var picture: Double?
    }

    /// Fixed position, which is also what ties the profile to its shortcut.
    let slot: Int
    var name: String
    /// By physical display; see `BrightnessService.profileKeys`.
    var displays: [String: Level]

    var id: Int { slot }
}

/// The decisions behind display profiles, apart from any hardware.
enum DisplayProfileSupport {
    static let slotCount = 4
    static let nameLimit = 24

    /// What taking one display to a saved level asks of the service.
    enum Step: Equatable {
        case level(Double)
        case extraDimming(Bool, monitor: Double?, picture: Double?)
    }

    static func profiles(from data: Data?) -> [DisplayProfile] {
        guard let data, let decoded = try? JSONDecoder().decode([DisplayProfile].self, from: data)
        else { return [] }
        var seen = Set<Int>()
        return decoded
            .filter { (0..<slotCount).contains($0.slot) && seen.insert($0.slot).inserted }
            .sorted { $0.slot < $1.slot }
    }

    static func freeSlot(in profiles: [DisplayProfile]) -> Int? {
        let used = Set(profiles.map(\.slot))
        return (0..<slotCount).first { !used.contains($0) }
    }

    /// The trimmed name, or nil when nothing is left of it.
    static func sanitizedName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(nameLimit))
    }

    static func level(of display: BrightnessDisplay, extraDimming: Bool,
                      saved: BrightnessSupport.DisplayLevels?) -> DisplayProfile.Level? {
        guard display.isActive, let method = display.method else { return nil }
        switch method {
        case .system:
            return DisplayProfile.Level(monitor: display.brightness)
        case .ddc:
            // The slider's initial midpoint on a write-only channel is not a measurement.
            let monitor = display.readable ? display.brightness : saved?.monitor
            guard monitor != nil || saved?.picture != nil else { return nil }
            return DisplayProfile.Level(monitor: monitor, picture: saved?.picture)
        case .software:
            return DisplayProfile.Level(extraDimming: extraDimming,
                                        monitor: extraDimming ? display.monitorLevel : nil,
                                        picture: display.brightness)
        }
    }

    /// Nil when the display cannot take the saved level on the route it has
    /// now: a backlight level says nothing about how dark a picture should be.
    static func step(to target: DisplayProfile.Level, from display: BrightnessDisplay,
                     extraDimming: Bool) -> Step? {
        guard display.isActive, let method = display.method else { return nil }
        let picture = target.picture.map(BrightnessSupport.restoredPictureLevel)
        let monitor = target.monitor.map { min(max($0, 0), 1) }
        guard display.canChooseDimming, method == .ddc || extraDimming else {
            return (method == .software ? picture : monitor).map(Step.level)
        }
        if target.extraDimming {
            if extraDimming, monitor == nil || sameLevel(monitor, display.monitorLevel) {
                return picture.map(Step.level)
            }
            return .extraDimming(true, monitor: monitor, picture: picture)
        }
        if extraDimming { return .extraDimming(false, monitor: monitor, picture: picture) }
        return monitor.map(Step.level)
    }

    /// Whether a display already shows a saved level, to the whole percent
    /// the panel prints.
    static func matches(_ target: DisplayProfile.Level, _ current: DisplayProfile.Level) -> Bool {
        guard target.extraDimming == current.extraDimming else { return false }
        let picture = target.picture.map(BrightnessSupport.restoredPictureLevel)
        return (target.monitor == nil || sameLevel(target.monitor, current.monitor))
            && (picture == nil || sameLevel(picture, current.picture))
    }

    private static func sameLevel(_ lhs: Double?, _ rhs: Double?) -> Bool {
        lhs.map(BrightnessSupport.wholePercent) == rhs.map(BrightnessSupport.wholePercent)
    }
}
