// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import Foundation

/// The saved display profiles and their optional shortcuts. Nothing runs
/// between clicks: the levels are read and written by `BrightnessService`.
/// Main thread only.
final class DisplayProfileService: ObservableObject {
    static let shared = DisplayProfileService()

    @Published private(set) var profiles = DisplayProfileSupport.profiles(
        from: UserDefaults.standard.data(forKey: DefaultsKey.displayProfiles))
    @Published private(set) var shortcutRegistrationFailed = false

    private let hotkeys: [QuickToolHotkey]

    private init() {
        hotkeys = (0..<DisplayProfileSupport.slotCount).map { QuickToolHotkey(id: 62 + UInt32($0)) }
        for (slot, hotkey) in hotkeys.enumerated() {
            hotkey.onPress = { [weak self] in
                guard SessionActivity.shared.isActive else { return }
                self?.apply(slot: slot)
            }
        }
    }

    func apply(slot: Int) {
        guard let profile = profiles.first(where: { $0.slot == slot }) else { return }
        BrightnessService.shared.apply(profile)
    }

    /// Saves what every adjustable display shows now as a new profile, and
    /// returns its position.
    @discardableResult
    func saveCurrent(nameFormat: String) -> Int? {
        let levels = BrightnessService.shared.currentProfileLevels()
        guard !levels.isEmpty, let slot = DisplayProfileSupport.freeSlot(in: profiles) else { return nil }
        store(profiles + [DisplayProfile(slot: slot, name: String(format: nameFormat, slot + 1),
                                         displays: levels)])
        return slot
    }

    /// Whether the displays show anything the profile does not hold yet.
    func differsFromDisplays(_ profile: DisplayProfile) -> Bool {
        BrightnessService.shared.currentProfileLevels(for: profile).contains { key, level in
            !(profile.displays[key].map { DisplayProfileSupport.matches($0, level) } ?? false)
        }
    }

    /// Saves an edit. Taking the current levels replaces those of the
    /// displays that are here; one that is away keeps what it was saved with.
    func update(slot: Int, name: String, usingCurrentLevels: Bool) {
        guard let name = DisplayProfileSupport.sanitizedName(name) else { return }
        edit(slot) { profile in
            profile.name = name
            if usingCurrentLevels {
                let levels = BrightnessService.shared.currentProfileLevels(for: profile)
                profile.displays.merge(levels) { _, current in current }
            }
        }
    }

    func delete(slot: Int) {
        store(profiles.filter { $0.slot != slot })
        // The next profile in this position starts with the default shortcut.
        let shortcutKey = GlobalShortcutRole.displayProfile(slot).storageKey
        UserDefaults.standard.removeObject(forKey: shortcutKey)
        SystemShortcutTakeover.setTakeOver(shortcutKey, false)
        syncShortcuts()
    }

    private func edit(_ slot: Int, _ change: (inout DisplayProfile) -> Void) {
        guard let index = profiles.firstIndex(where: { $0.slot == slot }) else { return }
        var updated = profiles
        change(&updated[index])
        store(updated)
    }

    private func store(_ updated: [DisplayProfile]) {
        let sorted = updated.sorted { $0.slot < $1.slot }
        guard sorted != profiles, let data = try? JSONEncoder().encode(sorted) else { return }
        UserDefaults.standard.set(data, forKey: DefaultsKey.displayProfiles)
        profiles = sorted
        syncShortcuts()
    }

    func syncShortcuts() {
        let defaults = UserDefaults.standard
        let enabled = AppFeature.brightness.isAvailable
            && defaults.bool(forKey: DefaultsKey.brightnessControlEnabled)
            && defaults.bool(forKey: DefaultsKey.displayProfileShortcutsEnabled)
        var failed = false
        for (slot, hotkey) in hotkeys.enumerated() {
            let role = GlobalShortcutRole.displayProfile(slot)
            let shortcut = role.savedShortcut
            let wanted = enabled && profiles.contains { $0.slot == slot }
            let conflicts = wanted && shortcut.conflictsWithSystemShortcut
                && !SystemShortcutTakeover.isTakenOver(role.storageKey)
            let registered = hotkey.sync(enabled: wanted && !conflicts, shortcut: shortcut,
                                         storageKey: role.storageKey)
            failed = failed || conflicts || !registered
        }
        if shortcutRegistrationFailed != failed { shortcutRegistrationFailed = failed }
    }
}
