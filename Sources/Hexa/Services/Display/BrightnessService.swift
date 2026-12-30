// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import AppKit
import IOKit.graphics
import ObjectiveC.runtime
import os

/// One display the brightness feature can talk to.
struct BrightnessDisplay: Identifiable, Equatable {
    enum Method: Equatable {
        /// The system brightness pipeline: the built-in panel and Apple
        /// external displays.
        case system
        /// DDC/CI over the display's own I2C channel (regular external
        /// monitors).
        case ddc
        /// Gamma-curve dimming for displays whose connection carries no DDC
        /// (HDMI conversions, TVs): the slider darkens the picture itself.
        case software
    }

    /// The route each display's brightness actually takes, as the last
    /// rebuild resolved it. `ddcReadable` and `ddcWriteOnly` split the DDC
    /// method by whether the monitor answers reads, which is the difference
    /// between a slider that shows the monitor's own value and one that only
    /// writes.
    enum RouteKind: Equatable {
        case system
        case ddcReadable
        case ddcWriteOnly
        case software
        /// Picture dimming taken automatically from a fresh non-applying
        /// verdict: a channel that answers reads and accepts writes without
        /// applying them. Kept apart from `.software`, which is a dead
        /// channel or a person's own choice, so the panel can tell them
        /// apart.
        case softwareAuto
        /// Picture dimming for a display whose monitor the matcher could
        /// not tell apart from an identical one: no service was assigned,
        /// so no DDC write could be trusted to reach the right screen. The
        /// rebuild that runs when the panel opens re-evaluates the pair.
        case softwareAmbiguous
        case none
    }

    let id: CGDirectDisplayID
    let name: String
    let isBuiltIn: Bool
    /// Nil while the display is off, or when it can be switched but does not
    /// expose a brightness route of its own.
    var method: Method?
    var isActive: Bool
    /// 0...1 for the UI slider.
    var brightness: Double
    /// False when the monitor never answered a brightness read: the slider
    /// still works (writes go through), it just starts from the last value
    /// applied here instead of the monitor's own.
    let readable: Bool
    /// Manual dimming choices need a stable display-and-connection key.
    var canChooseDimming = false
    /// The route this display's brightness writes take, shown in the panel so
    /// a display that ignores its slider can be understood without the
    /// unified log.
    var routeKind: RouteKind = .none
    /// True while the DDC route runs on a write-only verdict that came from
    /// the expiring cache rather than this rebuild's own probe.
    var writeOnlyVerdictCached = false
    /// With extra dimming on, the backlight level the monitor was left at.
    /// Nil when it is off or the level was never known.
    var monitorLevel: Double? = nil
    /// Captured before this display is disabled, while its identity is still
    /// available. A reused display number must not transfer recovery ownership.
    var restorationFingerprint: String? = nil
}

/// Brightness sliders for every display, built-in and external. The built-in
/// panel and Apple displays go through the system brightness pipeline; other
/// external monitors are driven over DDC/CI, the same protocol their own
/// buttons use, addressed per display through its I2C service.
///
/// Display control stops its screen observer, brightness routes and I2C work
/// when turned off. Pending restores keep wake and lid observation until they
/// succeed. Keyboard light state is read when Quick toggles opens or one of
/// its global shortcuts is pressed.
/// While display control is on, the standing resources are one screen change
/// observer and a pair of wake observers, and no timers; everything else
/// happens when a slider moves, a panel opens or the Mac wakes. All I2C work
/// runs on a serial queue with the pacing displays need, and slider drags
/// coalesce to the newest value per display.
final class BrightnessService: ObservableObject {
    static let shared = BrightnessService()
    private static let defaultKeyboardLightBridge: KeyboardLightPort? = KeyboardLightBridge()
    /// Test seam: a fake lighting port. Production leaves it nil, so the real
    /// CoreBrightness bridge serves every keyboard write and read.
    static var keyboardLightPortOverride: KeyboardLightPort?
    /// Test seam: a fake DDC sender. Production leaves it nil, so `ddcSend`
    /// drives the real I2C bridge.
    static var ddcSendOverride: ((CGDirectDisplayID, [UInt8]) -> Bool)?
    private static var sharedKeyboardLightBridge: KeyboardLightPort? {
        keyboardLightPortOverride ?? defaultKeyboardLightBridge
    }
    static var keyboardLightIsSupported: Bool { sharedKeyboardLightBridge != nil }

    /// Field diagnosis channel: external display trouble is invisible from
    /// here, so the display pipeline narrates
    /// its decisions to the unified log, where a user can collect them with
    /// one `log show` command after something goes wrong.
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "hexa",
                                    category: "display")

    @Published private(set) var displays: [BrightnessDisplay] = []
    /// The displays that currently put a picture in front of a person, as the
    /// last rebuild found them. The panel decides from this snapshot instead
    /// of asking the display server itself: `canToggleDisplay` is read from a
    /// SwiftUI body, and a body is laid out again from inside the display
    /// reconfiguration this app drives on the main thread, where a question
    /// for the display server is one the same thread is already busy
    /// answering.
    @Published private(set) var drawableDisplays = Set<CGDirectDisplayID>()
    @Published private(set) var pendingDisplayIDs = Set<CGDirectDisplayID>()
    /// Displays with extra dimming on: the slider scales the picture and the
    /// monitor stays where it was. It is also the way out for a channel that
    /// accepts writes and swallows them, which only someone watching the
    /// panel can tell.
    @Published private(set) var extraDimmingPreferred = Set<CGDirectDisplayID>()
    /// Displays moving between their own level and extra dimming, with the
    /// rebuild that settles each one. Their sliders wait for it.
    @Published private var dimmingSwitches: [CGDirectDisplayID: Int] = [:]
    /// The profile on its way to the displays. Every level control waits for
    /// it, so a drag cannot land in the middle of the change.
    @Published private(set) var applyingProfileSlot: Int?
    private var profileRun = 0
    @Published private(set) var displayControlFailure: DisplayControlFailure?
    /// The display the last failure belongs to, so the page can show the
    /// message on that row instead of under every display. Nil keeps a
    /// failure that names no single display (recovery with several targets).
    @Published private(set) var displayControlFailureDisplayID: CGDirectDisplayID?
    /// A rebuild is queued or running. The page shows a reading state instead
    /// of an empty list while the first probe of every display is answered.
    @Published private(set) var isRefreshing = false
    @Published private(set) var brightnessOSDSupported = false
    @Published private(set) var keyboardLightEnabled: Bool?
    @Published private(set) var displayBrightnessShortcutRegistrationFailed = false
    @Published private(set) var keyboardBrightnessShortcutRegistrationFailed = false

    enum DisplayControlFailure: Equatable {
        case unavailable
        case lastActive
        case failed
        case closedLid
    }

    private struct Route {
        var method: BrightnessDisplay.Method
        var service: CFTypeRef?
        var chipAddress: UInt32 = BrightnessSupport.chipAddress
        var maximum: UInt16
        var ddcReadable = false
        var ddcPathKey: String?
        /// Where this display's levels are saved. Nil when its monitor and
        /// connection cannot be told apart from another's.
        var levelKey: String?
        var deferredHardwarePromotion = false
    }

    private var deferredRestoration = BrightnessSupport.DeferredDisplayRestoration()
    private var lidNotificationPort: IONotificationPortRef?
    private var lidNotification: io_object_t = 0
    private var screenObserver: NSObjectProtocol?
    private var rebuildDebounce: DispatchWorkItem?
    private var wakeObservers: [NSObjectProtocol] = []
    private var wakeRebuild: DispatchWorkItem?
    /// Single bounded retry when an online external display's DCP AV service
    /// has not finished appearing in the IORegistry yet.
    private var ddcRetry: DispatchWorkItem?
    private var serviceDiscoveryRetries = BrightnessSupport.ServiceDiscoveryRetries()
    /// How long displays are given to finish coming back before they are
    /// spoken to again. A monitor still bringing its connection up answers
    /// nothing, and taking that silence at face value would move it off the
    /// protocol its own buttons use.
    private static let wakeSettleDelay: TimeInterval = 3
    /// Media-key tap, alive while pointer routing, the optional overlay or a
    /// finer key step is on and Accessibility is granted. Its mask covers
    /// system-defined events only, so ordinary typing never touches it.
    private var keyTap: CFMachPort?
    private var keyTapSource: CFRunLoopSource?
    private var keyOwnership = BrightnessSupport.BrightnessKeyOwnership()
    /// Second tap for keyboards that send brightness as an ordinary key
    /// press instead of a media key. Every keystroke in the session passes
    /// through it, so it runs on its own thread: the window server waits for
    /// a tap to answer, and waiting on the main run loop is what made typing
    /// stutter once already.
    private let keyThreadLock = NSLock()
    private var functionKeyTap: CFMachPort?
    private var functionKeyRunLoop: CFRunLoop?
    private var functionKeyThread: Thread?
    private var shouldStopFunctionKeyThread = false
    private var pendingFunctionKeyRestart = false
    /// Whether F14 and F15 still mean brightness for the system. Sampled when
    /// the tap goes up, never from the tap thread.
    private var functionKeysAdjustBrightness = true
    /// Whether the app's own overlay stands in for the system's, sampled with
    /// the tap so the tap thread never reads published state.
    private var overlayReplacesNativeOSD = false
    /// Where a plain key press lands, sampled the same way: the display under
    /// the pointer, or the one the system's own keys move.
    private var functionKeysFollowPointer = false
    private var functionKeySystemTarget: CGDirectDisplayID?
    /// The chosen key step, sampled the same way, for the presses this app
    /// sends on to the system as its own quarter steps.
    private var functionKeyStep = BrightnessSupport.KeyStep.standard
    /// Codes whose press this app consumed, so the matching release is
    /// consumed as well and the system never sees half a key.
    private var swallowedKeyCodes = Set<Int>()
    /// Serializes every I2C transaction and rebuild; DDC displays drop
    /// commands that interleave.
    private let workQueue = DispatchQueue(label: "com.hexa.utils.brightness", qos: .userInitiated)
    private let stateLock = NSLock()
    private var routes: [CGDirectDisplayID: Route] = [:]
    private struct PendingWrite {
        let value: Double
        let showOSD: Bool
        let sequence: UInt64
        let fromProfile: Bool
        /// A key step, which a system display eases into like the system's
        /// own keys. Slider drags land at once.
        let smooth: Bool
    }
    private var pendingLevels: [CGDirectDisplayID: PendingWrite] = [:]
    private var writeSequence: UInt64 = 0
    /// Keeps fast system-key repeats based on the newest requested value while
    /// DisplayServices is still applying the previous asynchronous write.
    private var systemWritesInFlight = Set<CGDirectDisplayID>()
    /// Steps that arrived while the monitor behind a display was being read,
    /// waiting to be added to the step that read commits. The UUID identifies
    /// the active read request so an invalidated read never commits a stale step.
    /// Main thread only, like the key presses that fill it.
    private var ddcPendingSteps: [CGDirectDisplayID: (request: UUID, delta: Double)] = [:]
    private var drainScheduled = false
    /// Session memory for write-only monitors, so their slider does not jump
    /// back to a placeholder between panel openings. Each value remembers
    /// which physical monitor it belonged to: display numbers are handed out
    /// again after a reconnection, and a level saved for one monitor must
    /// never dim whatever inherits its number.
    private struct RememberedLevel {
        var value: Double
        var fingerprint: String
    }
    private var lastApplied: [CGDirectDisplayID: RememberedLevel] = [:]
    /// The monitor's own level and the picture level of each display, by
    /// monitor and connection, kept across launches. Guarded by the state
    /// lock.
    private var savedLevels = BrightnessSupport.displayLevels(
        from: UserDefaults.standard.dictionary(forKey: DefaultsKey.brightnessDisplayLevels))
    private var levelSaveWork: DispatchWorkItem?
    /// Monitor levels a profile asked for along with a change of extra
    /// dimming, by monitor and connection, until the rebuild that holds the
    /// channel writes them. Touched only on the work queue.
    private var profileMonitorLevels: [String: Double] = [:]
    /// A profile picked while a display was still switching extra dimming.
    /// Only the newest one waits. Main thread only.
    private var queuedProfile: DisplayProfile?
    /// When each display's remembered level was last known to match the
    /// monitor, so a step can tell a value it just wrote from one that has
    /// been sitting around while the monitor moved on without it.
    private var levelKnownAt: [CGDirectDisplayID: Date] = [:]
    /// How long a remembered level is taken at face value. Long enough that
    /// holding a key steps smoothly off the running value, short enough that
    /// the first press after a pause asks the monitor where it actually is.
    private static let levelTrustWindow: TimeInterval = 3
    /// When the previous DDC command to each display finished, so the next
    /// one keeps the standard's spacing. Touched only on the work queue.
    private var ddcCommandEnds: [CGDirectDisplayID: UInt64] = [:]
    /// The device value the next confirming read compares against, per
    /// display. An entry existing means that display's confirmation is
    /// queued; a newer write replaces the value, so a drag folds into one
    /// read that compares against the newest write when it runs. Touched
    /// only on the work queue.
    private var pendingDDCConfirmations:
        [CGDirectDisplayID: (pathKey: String?, expected: UInt16)] = [:]
    /// Consecutive diverging confirmations per display, remembered with the
    /// path key they were earned on so a rebuilt route does not inherit
    /// them. Touched only on the work queue.
    private var nonApplyingDivergenceStreaks:
        [CGDirectDisplayID: (pathKey: String?, count: Int)] = [:]
    /// The unmodified gamma curve of each software-dimmed display, captured
    /// before the first change so restoring is exact. Touched only on the
    /// work queue.
    private var gammaBaselines: [CGDirectDisplayID: GammaTable] = [:]
    /// How many untouched curves are worth keeping for displays that are not
    /// attached right now. A curve is a few kilobytes and keeping it is what
    /// makes a reconnection safe, so the cap only exists so a long session
    /// full of different monitors cannot grow without bound.
    private static let rememberedGammaBaselines = 16
    /// Displays whose picture is currently scaled by this app. While a display
    /// is in here its live curve is ours, not its own, so it is never read
    /// back as a baseline. Touched only on the work queue.
    private var dimmedDisplays = Set<CGDirectDisplayID>()

    private struct GammaTable {
        var red: [CGGammaValue]
        var green: [CGGammaValue]
        var blue: [CGGammaValue]
        var count: UInt32
        /// Which monitor the curve was read from. Display numbers are handed
        /// out again after a reconnection, so this is what stops one
        /// monitor's curve from ever being written to another.
        var fingerprint: String
    }

    /// Identifies the physical monitor behind a display number.
    private static func displayFingerprint(_ id: CGDirectDisplayID) -> String {
        "\(CGDisplayVendorNumber(id)):\(CGDisplayModelNumber(id)):\(CGDisplaySerialNumber(id))"
    }

    /// Nil when CoreGraphics names no monitor: zeroes for a connection with
    /// nothing identified on it, all ones for a number no display uses, and
    /// the unknown vendor ('unkn') for a monitor IOKit could not identify.
    private static func restorationDisplayFingerprint(_ id: CGDirectDisplayID) -> String? {
        let fingerprint = displayFingerprint(id)
        guard fingerprint != "0:0:0", !fingerprint.contains(String(UInt32.max)),
              !fingerprint.hasPrefix("\(0x756E6B6E):") else { return nil }
        return fingerprint
    }

    /// A remembered level, only if it was saved for the monitor currently
    /// behind this display number. Callers hold the state lock.
    private func rememberedLevel(for id: CGDirectDisplayID) -> Double? {
        guard let remembered = lastApplied[id],
              remembered.fingerprint == Self.displayFingerprint(id) else { return nil }
        return remembered.value
    }
    private var knownTopology = Set<CGDirectDisplayID>()
    private var knownActiveTopology = Set<CGDirectDisplayID>()
    /// Keep a managed display's latest identified monitor across connection
    /// gaps, when CoreGraphics may answer zeroes or all ones for its display number.
    private var knownDisplayFingerprints: [CGDirectDisplayID: String] = [:]
    /// Only displays disabled by this process are restored when the feature
    /// is switched off. A display another app disabled is never changed
    /// without a direct click from the user.
    private var managedDisabledIDs = Set<CGDirectDisplayID>()
    /// A disabled display leaves even CoreGraphics' online list. Keep its
    /// last row for that monitor until an enable succeeds, so a transient active
    /// reading during sleep or an input change cannot take its button away.
    private var managedDisabledDisplays: [CGDirectDisplayID: BrightnessDisplay] = [:]
    private var running = false
    /// Permission reset removes only the two Accessibility event taps. The
    /// display routes, disabled-display journal and gamma state stay live so
    /// revoking permission cannot undo a user's current brightness setup.
    private var inputTapsSuspended = false
    private func tapsAreSuspended() -> Bool {
        keyThreadLock.withLock { inputTapsSuspended }
    }
    @Published private(set) var keyboardLightLevel: Float?
    private var keyboardNoticeWork: DispatchWorkItem?
    /// A drag folds into one write of its newest value, like the display
    /// sliders. Non-nil means a write is already scheduled.
    private var keyboardLevelWork: DispatchWorkItem?
    /// Set between the slider's begin and end events. Holds the level the
    /// light was at before the drag, which is what the switch brings back
    /// when the drag ends at 0 (nil inside when it started off).
    private var keyboardDragStart: Float??
    private var lastKeyboardLightLevel: Float = BrightnessSupport.defaultKeyboardLightLevel
    private var keyboardLightBridge: KeyboardLightPort? { Self.sharedKeyboardLightBridge }
    private let displayBrightnessDecreaseHotkey = QuickToolHotkey(id: 59)
    private let displayBrightnessIncreaseHotkey = QuickToolHotkey(id: 60)
    private let keyboardBrightnessDecreaseHotkey = QuickToolHotkey(id: 57)
    private let keyboardBrightnessIncreaseHotkey = QuickToolHotkey(id: 58)
    /// Stale rebuilds (an unplug mid-scan) must not overwrite fresh state.
    private var rebuildGeneration = 0
    /// The topology a queued or running rebuild already covers. Opening the
    /// panel must not put the same slow monitor probe behind itself again.
    private var rebuildingTopology: BrightnessSupport.DisplayTopology?

    private init() {
        SessionActivity.shared.onChange { [weak self] _ in self?.syncKeyTap() }
        displayBrightnessDecreaseHotkey.onPress = { [weak self] in
            self?.stepDisplayBrightness(delta: -BrightnessSupport.brightnessKeyStep)
        }
        displayBrightnessIncreaseHotkey.onPress = { [weak self] in
            self?.stepDisplayBrightness(delta: BrightnessSupport.brightnessKeyStep)
        }
        keyboardBrightnessDecreaseHotkey.onPress = { [weak self] in
            self?.stepKeyboardLight(direction: -1)
        }
        keyboardBrightnessIncreaseHotkey.onPress = { [weak self] in
            self?.stepKeyboardLight(direction: 1)
        }
    }

    func setKeyboardLightEnabled(_ enabled: Bool) {
        guard keyboardLightEnabled != nil, let keyboardLightBridge else { return }
        finishKeyboardLightDrag()
        if !enabled, let level = keyboardLightLevel, level > 0 {
            lastKeyboardLightLevel = level
        }
        let target = enabled
            ? BrightnessSupport.keyboardLightOnLevel(lastNonzero: lastKeyboardLightLevel)
            : 0
        guard keyboardLightBridge.setBrightness(target) else {
            refreshKeyboardLight()
            return
        }
        keyboardLightLevel = target
        keyboardLightEnabled = target > 0
        showKeyboardLightNotice(target)
    }

    /// Writes an absolute level, for the sliders in the panel and in Settings.
    /// The published value moves on the spot for a responsive slider; the
    /// write is folded so a drag reaches the keyboard once, with its newest
    /// value. The Quick toggles switch keeps to `setKeyboardLightEnabled`,
    /// which restores the last level rather than naming one.
    func setKeyboardLightLevel(_ level: Float) {
        guard keyboardLightEnabled != nil,
              let target = BrightnessSupport.sliderKeyboardLightLevel(level)
        else { return }
        keyboardLightLevel = target
        keyboardLightEnabled = target > 0
        // A step with no drag around it (VoiceOver, arrow keys) settles now.
        if keyboardDragStart == nil, target > 0 { lastKeyboardLightLevel = target }
        guard keyboardLevelWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.keyboardLevelWork = nil
            self.commitKeyboardLightLevel()
        }
        keyboardLevelWork = work
        // One frame of folding; a real throttle if a drag ever outruns the
        // private setter by more than this.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60.0, execute: work)
    }

    private func commitKeyboardLightLevel() {
        guard let target = keyboardLightLevel, let keyboardLightBridge else { return }
        guard keyboardLightBridge.setBrightness(target) else {
            refreshKeyboardLight()
            return
        }
        showKeyboardLightNotice(target)
    }

    /// The slider's own begin and end events bracket a drag. A pause while
    /// still holding it is not an end.
    func keyboardLightDragChanged(_ editing: Bool) {
        if editing {
            finishKeyboardLightDrag()
            let current = keyboardLightLevel
            keyboardDragStart = .some(current.flatMap { $0 > 0 ? $0 : nil })
        } else {
            finishKeyboardLightDrag()
        }
    }

    /// Settles the level the switch brings back: where the drag left it, or,
    /// if it went all the way off, the level held before the drag rather than
    /// whatever it passed on the way down. Anything else that takes over the
    /// light (the switch, a key step) calls this first.
    private func finishKeyboardLightDrag() {
        guard let start = keyboardDragStart else { return }
        keyboardDragStart = nil
        if let level = keyboardLightLevel, level > 0 {
            lastKeyboardLightLevel = level
        } else if let start {
            lastKeyboardLightLevel = start
        }
    }

    /// Reads this Mac's keyboard light when a surface that shows it opens.
    func refreshKeyboardLight() {
        // A read landing mid-drag would show the level the keyboard is still
        // catching up to, so the slider keeps its own value until the write lands.
        guard keyboardLevelWork == nil else { return }
        guard let level = keyboardLightBridge?.brightness(), level >= 0, level <= 1 else {
            keyboardLightLevel = nil
            keyboardLightEnabled = nil
            return
        }
        keyboardLightLevel = level
        if level > 0 { lastKeyboardLightLevel = level }
        keyboardLightEnabled = level > 0
    }

    func stepKeyboardLight(direction: Int) {
        guard AppFeature.brightness.isAvailable,
              UserDefaults.standard.bool(forKey: DefaultsKey.keyboardBrightnessShortcutsEnabled),
              direction != 0,
              let keyboardLightBridge,
              let current = keyboardLightLevel(using: keyboardLightBridge)
        else { return }
        finishKeyboardLightDrag()
        let target = BrightnessSupport.steppedKeyboardLightLevel(
            current: current, direction: direction)
        guard keyboardLightBridge.setBrightness(target) else {
            refreshKeyboardLight()
            return
        }
        keyboardLightLevel = target
        if target > 0 { lastKeyboardLightLevel = target }
        keyboardLightEnabled = target > 0
        showKeyboardLightNotice(target)
    }

    private func showKeyboardLightNotice(_ level: Float) {
        guard NotchSupport.routes(.keyboardLight), SessionActivity.shared.isActive,
              level.isFinite, (0...1).contains(level) else { return }
        NotchService.shared.showKeyboardLight(Double(level))
    }

    /// Observe native keys without consuming them. A bounded, coalesced read
    /// follows the system's own adjustment and never predicts a percentage.
    private func scheduleKeyboardLightNotice() {
        guard keyboardNoticeWork == nil, NotchSupport.routes(.keyboardLight),
              SessionActivity.shared.isActive, keyboardLightBridge != nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.keyboardNoticeWork = nil
            guard NotchSupport.routes(.keyboardLight), SessionActivity.shared.isActive else { return }
            self.refreshKeyboardLight()
            if let level = self.keyboardLightLevel { self.showKeyboardLightNotice(level) }
        }
        keyboardNoticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    /// Read at the press, not from the last value this app wrote. Control
    /// Center and ambient-light changes can move the backlight between two
    /// shortcut presses.
    private func keyboardLightLevel(using bridge: KeyboardLightPort) -> Float? {
        let level = bridge.brightness()
        guard level >= 0, level <= 1 else {
            keyboardLightEnabled = nil
            return nil
        }
        return level
    }

    func syncWithPreferences() {
        let wanted = AppFeature.brightness.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.brightnessControlEnabled)
        if wanted { start() } else if running { stop() }
        syncKeyTap()
        syncKeyboardBrightnessHotkeys()
        syncDisplayBrightnessHotkeys()
        DisplayProfileService.shared.syncShortcuts()
    }

    private func syncDisplayBrightnessHotkeys() {
        let enabled = running && AppFeature.brightness.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.displayBrightnessShortcutsEnabled)
        let decrease = GlobalShortcutRole.displayBrightnessDecrease.savedShortcut
        let increase = GlobalShortcutRole.displayBrightnessIncrease.savedShortcut
        let decreaseConflicts = enabled && decrease.conflictsWithSystemShortcut
            && !SystemShortcutTakeover.isTakenOver(GlobalShortcutRole.displayBrightnessDecrease.storageKey)
        let increaseConflicts = enabled && increase.conflictsWithSystemShortcut
            && !SystemShortcutTakeover.isTakenOver(GlobalShortcutRole.displayBrightnessIncrease.storageKey)
        let decreaseRegistered = displayBrightnessDecreaseHotkey.sync(
            enabled: enabled && !decreaseConflicts, shortcut: decrease,
            storageKey: GlobalShortcutRole.displayBrightnessDecrease.storageKey)
        let increaseRegistered = displayBrightnessIncreaseHotkey.sync(
            enabled: enabled && !increaseConflicts, shortcut: increase,
            storageKey: GlobalShortcutRole.displayBrightnessIncrease.storageKey)
        displayBrightnessShortcutRegistrationFailed = decreaseConflicts || increaseConflicts
            || !(decreaseRegistered && increaseRegistered)
    }

    private func stepDisplayBrightness(delta: Double) {
        guard running, AppFeature.brightness.isAvailable, SessionActivity.shared.isActive,
              UserDefaults.standard.bool(forKey: DefaultsKey.displayBrightnessShortcutsEnabled)
        else { return }
        let pointer = NSEvent.mouseLocation
        let pointerDisplay = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) }
            .flatMap { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
        let eligible = Set(displays.filter { $0.isActive && $0.method != nil
            && !pendingDisplayIDs.contains($0.id) }.map(\.id))
        guard let id = BrightnessSupport.shortcutDisplay(
            followsPointer: UserDefaults.standard.bool(forKey: DefaultsKey.brightnessKeysEnabled),
            pointerDisplay: pointerDisplay, primaryDisplay: CGMainDisplayID(), eligible: eligible),
              let method = displays.first(where: { $0.id == id })?.method else { return }
        step(id, method: method, delta: keyStep.limited(delta),
             showOSD: UserDefaults.standard.bool(forKey: DefaultsKey.brightnessOSDEnabled))
    }

    /// Read at each press, like the other key options.
    private var keyStep: BrightnessSupport.KeyStep {
        .sanitized(UserDefaults.standard.string(forKey: DefaultsKey.brightnessKeyStep))
    }

    private func syncKeyboardBrightnessHotkeys() {
        let enabled = AppFeature.brightness.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.keyboardBrightnessShortcutsEnabled)
            && keyboardLightBridge != nil
        let decreaseShortcut = GlobalShortcutRole.keyboardBrightnessDecrease.savedShortcut
        let increaseShortcut = GlobalShortcutRole.keyboardBrightnessIncrease.savedShortcut
        let decreaseConflicts = enabled && decreaseShortcut.conflictsWithSystemShortcut
            && !SystemShortcutTakeover.isTakenOver(GlobalShortcutRole.keyboardBrightnessDecrease.storageKey)
        let increaseConflicts = enabled && increaseShortcut.conflictsWithSystemShortcut
            && !SystemShortcutTakeover.isTakenOver(GlobalShortcutRole.keyboardBrightnessIncrease.storageKey)
        let decreaseRegistered = keyboardBrightnessDecreaseHotkey.sync(
            enabled: enabled && !decreaseConflicts, shortcut: decreaseShortcut,
            storageKey: GlobalShortcutRole.keyboardBrightnessDecrease.storageKey)
        let increaseRegistered = keyboardBrightnessIncreaseHotkey.sync(
            enabled: enabled && !increaseConflicts, shortcut: increaseShortcut,
            storageKey: GlobalShortcutRole.keyboardBrightnessIncrease.storageKey)
        keyboardBrightnessShortcutRegistrationFailed = decreaseConflicts || increaseConflicts
            || !(decreaseRegistered && increaseRegistered)
    }

    private func start() {
        guard !running else { return }
        running = true
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged()
        }
        installWakeObservers()
        refresh()
    }

    func stop() {
        // Keep the reset guard intact while preferences or feature state
        // changes during the asynchronous permission teardown. The reset
        // owner releases it explicitly through resumeInputTaps().
        keyboardNoticeWork?.cancel(); keyboardNoticeWork = nil
        keyboardLevelWork?.cancel(); keyboardLevelWork = nil
        keyboardDragStart = nil
        removeKeyTap()
        displayBrightnessDecreaseHotkey.unregister()
        displayBrightnessIncreaseHotkey.unregister()
        displayBrightnessShortcutRegistrationFailed = false
        guard running else { return }
        running = false
        removeFunctionKeyTap()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        removeWakeObservers()
        rebuildDebounce?.cancel()
        rebuildDebounce = nil
        stateLock.lock()
        ddcRetry?.cancel()
        ddcRetry = nil
        serviceDiscoveryRetries.reset()
        rebuildGeneration += 1
        rebuildingTopology = nil
        routes = [:]
        pendingLevels = [:]
        writeSequence = 0
        systemWritesInFlight = []
        lastApplied = [:]
        knownTopology = []
        knownActiveTopology = []
        stateLock.unlock()
        ddcPendingSteps = [:]
        pendingDisplayIDs = []
        dimmingSwitches = [:]
        queuedProfile = nil
        applyingProfileSlot = nil
        saveLevels()
        displayControlFailure = nil
        displayControlFailureDisplayID = nil
        isRefreshing = false
        brightnessOSDSupported = false
        BrightnessOSD.teardown()
        if !displays.isEmpty { displays = [] }
        if !drawableDisplays.isEmpty { drawableDisplays = [] }
        // Queue on the work queue first so this lands AFTER any operation
        // already in flight, then hand the reconfigurations to the main
        // thread, which is the only place they may run (see
        // `configureDisplay`), and put the gamma curves back behind them.
        // Normal app termination uses the synchronous restoration below;
        // gamma also reverts with the process.
        workQueue.async { [weak self] in
            self?.profileMonitorLevels = [:]
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.restoreManagedDisplays()
                self.workQueue.async { [weak self] in
                    guard let self else { return }
                    self.restoreAllGamma()
                    self.ddcCommandEnds = [:]
                    self.pendingDDCConfirmations = [:]
                    self.nonApplyingDivergenceStreaks = [:]
                    Self.log.log("brightness service stopped; displays and gamma restored")
                }
            }
        }
    }

    /// Re-reads every display. Called when the panel section or the Settings
    /// page appears, so the sliders match changes made elsewhere (brightness
    /// keys, System Settings, the monitor's own buttons).
    func refresh(force: Bool = false) {
        guard running else { return }
        let topology = Self.currentTopology()
        let previousDisplays = displays
        stateLock.lock()
        guard BrightnessSupport.shouldQueueRebuild(topology: topology,
                                                   pending: rebuildingTopology,
                                                   force: force) else {
            stateLock.unlock()
            return
        }
        ddcRetry?.cancel()
        ddcRetry = nil
        rebuildGeneration += 1
        let generation = rebuildGeneration
        rebuildingTopology = topology
        stateLock.unlock()
        // refresh() is called from the UI, the screen observer and wake paths,
        // all on the main thread; the background handoff keeps the published
        // flag on its own thread anyway.
        if Thread.isMainThread {
            isRefreshing = true
        } else {
            DispatchQueue.main.async { [weak self] in self?.isRefreshing = true }
        }
        let screenNames = Self.localizedScreenNames()
        workQueue.async { [weak self] in
            self?.rebuild(generation: generation, previousDisplays: previousDisplays,
                          screenNames: screenNames)
        }
    }

    /// The display names a person sees in System Settings, which is what the
    /// sliders are labelled with. `NSScreen` is main thread only while the
    /// rebuild runs on `workQueue`, so the whole set is read here and carried
    /// into the rebuild rather than looked up from it.
    private static func localizedScreenNames() -> [CGDirectDisplayID: String] {
        var names: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                             as? NSNumber)?.uint32Value else { continue }
            names[id] = screen.localizedName
        }
        return names
    }

    /// Moves one display's brightness. The published value updates on the
    /// spot for a responsive slider; the hardware write happens on the work
    /// queue, and a drag folds into one write of the newest value. A key
    /// step passes `smooth`, so a system display eases into it.
    /// Test seam: gives a display a DDC route (or removes it when `service` is
    /// nil), so a write takes the `.ddc` branch of `drainPendingLevels`
    /// without probing hardware.
    func installDDCRouteForTesting(_ id: CGDirectDisplayID, service: CFTypeRef?, maximum: UInt16) {
        stateLock.lock()
        routes[id] = service.map { Route(method: .ddc, service: $0, maximum: maximum) }
        stateLock.unlock()
    }

    func setBrightness(_ value: Double, for id: CGDirectDisplayID,
                       showOSD: Bool = false, smooth: Bool = false, fromProfile: Bool = false) {
        guard value.isFinite, applyingProfileSlot == nil, dimmingSwitches[id] == nil else { return }
        let clamped = min(max(value, 0), 1)
        let shownInNotch = NotchSupport.routes(.brightness) && NotchService.shared.showBrightness(clamped)
        if !fromProfile, let index = displays.firstIndex(where: { $0.id == id }),
           displays[index].brightness != clamped {
            displays[index].brightness = clamped
        }
        stateLock.lock()
        writeSequence &+= 1
        pendingLevels[id] = PendingWrite(value: clamped,
                                         showOSD: showOSD && !shownInNotch,
                                         sequence: writeSequence, fromProfile: fromProfile, smooth: smooth)
        if !fromProfile { rememberBrightness(clamped, for: id) }
        let save = !fromProfile && routes[id]?.levelKey != nil
        let schedule = !drainScheduled
        if schedule { drainScheduled = true }
        stateLock.unlock()
        if save { scheduleLevelSave() }
        guard schedule else { return }
        workQueue.async { [weak self] in
            self?.drainPendingLevels()
        }
    }

    /// Callers hold stateLock. Profile writes reach here only after the device accepts them.
    private func rememberBrightness(_ value: Double, for id: CGDirectDisplayID) {
        lastApplied[id] = RememberedLevel(value: value, fingerprint: Self.displayFingerprint(id))
        levelKnownAt[id] = Date()
        guard let key = routes[id]?.levelKey else { return }
        if routes[id]?.method == .software {
            savedLevels[key, default: .init()].picture = value
        } else {
            savedLevels[key, default: .init()].monitor = value
        }
    }

    // MARK: - Display power

    var displaySwitchingAvailable: Bool { DisplayConfigurationBridge.configureEnabled != nil }

    func isDisplayPending(_ id: CGDirectDisplayID) -> Bool {
        pendingDisplayIDs.contains(id)
    }

    /// Whether this display's slider has to wait, for a power change or for
    /// its level to settle.
    func isBrightnessPending(_ id: CGDirectDisplayID) -> Bool {
        isDisplayPending(id) || isLevelSettling(id)
    }

    /// Whether a profile or extra dimming is still changing this display.
    func isLevelSettling(_ id: CGDirectDisplayID) -> Bool {
        applyingProfileSlot != nil || dimmingSwitches[id] != nil
    }

    func canToggleDisplay(_ display: BrightnessDisplay) -> Bool {
        guard displaySwitchingAvailable, !isDisplayPending(display.id) else { return false }
        guard display.isActive else { return true }
        return BrightnessSupport.canDisableDisplay(drawableDisplayIDs: drawableDisplays,
                                                  target: display.id)
    }

    /// Enables or disables one connected display without changing the saved
    /// system arrangement. The transaction is app-only and never overwrites
    /// the user's saved display configuration.
    func toggleDisplay(_ display: BrightnessDisplay) {
        guard !isDisplayPending(display.id) else { return }
        guard displaySwitchingAvailable else {
            displayControlFailure = .unavailable
            displayControlFailureDisplayID = display.id
            return
        }
        let targetEnabled = !display.isActive
        if !targetEnabled {
            stateLock.lock()
            let online = knownTopology
            let active = knownActiveTopology
            stateLock.unlock()
            let drawable = Self.drawableDisplayIDs(online: online, active: active)
            guard BrightnessSupport.canDisableDisplay(drawableDisplayIDs: drawable,
                                                       target: display.id) else {
                displayControlFailure = .lastActive
                displayControlFailureDisplayID = display.id
                return
            }
        }

        displayControlFailure = nil
        displayControlFailureDisplayID = nil
        pendingDisplayIDs.insert(display.id)
        workQueue.async { [weak self] in
            guard let self else { return }
            if !targetEnabled {
                let topology = Self.currentTopology()
                let drawable = Self.drawableDisplayIDs(online: topology.online,
                                                       active: topology.active)
                guard BrightnessSupport.canDisableDisplay(drawableDisplayIDs: drawable,
                                                           target: display.id) else {
                    self.finishDisplayToggle(id: display.id, enabled: targetEnabled,
                                             failure: .lastActive)
                    return
                }
                // A software-dimmed screen should return with its clean gamma
                // before the saved dim level is reapplied by the rebuild. The
                // number may already belong to another monitor (see `GammaTable`).
                if let baseline = self.gammaBaselines[display.id],
                   baseline.fingerprint == Self.displayFingerprint(display.id) {
                    CGSetDisplayTransferByTable(display.id, baseline.count, baseline.red,
                                                baseline.green, baseline.blue)
                }
            }

            // The gamma curve above is work-queue state; the reconfiguration
            // itself belongs to the main thread (see `configureDisplay`).
            DispatchQueue.main.async { [weak self] in
                self?.commitDisplayToggle(display, enabled: targetEnabled)
            }
        }
    }

    /// Second half of `toggleDisplay`, on the main thread: the display
    /// reconfiguration and the bookkeeping that follows it.
    private func commitDisplayToggle(_ display: BrightnessDisplay, enabled: Bool) {
        if enabled, discardReplacedDisplay(display.id) {
            finishDisplayToggle(id: display.id, enabled: enabled, failure: .failed)
            refresh(force: true)
            return
        }
        // The built-in's number never passes to another monitor, so it keeps
        // no identity that could later retire its row.
        let fingerprint = display.isBuiltIn ? nil : Self.restorationDisplayFingerprint(display.id)
        if !enabled { Self.rememberDisplaySwitchedOff(display.id, fingerprint: fingerprint) }
        let result = Self.configureDisplay(display.id, enabled: enabled)
        guard result == .success else {
            if !enabled { Self.forgetDisplaySwitchedOff(display.id) }
            if result == .closedLid {
                // The panel tells the person to open the lid, so opening it
                // has to finish what the tap asked for.
                deferredRestoration.keep(display.id)
                deferredRestoration.record(display.id, result: .closedLid)
                syncLidObserver()
            }
            finishDisplayToggle(id: display.id, enabled: enabled,
                                failure: result == .closedLid ? .closedLid : .failed)
            return
        }

        stateLock.lock()
        if let fingerprint { knownDisplayFingerprints[display.id] = fingerprint }
        pendingLevels.removeValue(forKey: display.id)
        if enabled {
            managedDisabledIDs.remove(display.id)
            managedDisabledDisplays.removeValue(forKey: display.id)
            knownActiveTopology.insert(display.id)
        } else {
            managedDisabledIDs.insert(display.id)
            var disabled = display
            disabled.method = nil
            disabled.routeKind = .none
            disabled.isActive = false
            disabled.restorationFingerprint = fingerprint
            managedDisabledDisplays[display.id] = disabled
            knownActiveTopology.remove(display.id)
        }
        stateLock.unlock()
        // The stored list is written with the lock released, like every other
        // place that touches it. A `UserDefaults` write posts
        // `didChangeNotification`, and the observers registered with
        // `queue: .main` make that post wait for the main thread; held under
        // `stateLock` it waits on a main thread that is itself waiting for the
        // same lock inside `canToggleDisplay`, called from a SwiftUI body.
        // Running here on the main thread is what keeps that from
        // happening today, and the thread this runs on is not something the
        // lock should have to depend on.
        deferredRestoration.record(display.id, result: .success)
        syncLidObserver()
        if enabled { Self.forgetDisplaySwitchedOff(display.id) }
        finishDisplayToggle(id: display.id, enabled: enabled, failure: nil)
    }

    private func finishDisplayToggle(id: CGDirectDisplayID, enabled: Bool,
                                     failure: DisplayControlFailure?) {
        let finish = { [weak self] in
            guard let self else { return }
            self.pendingDisplayIDs.remove(id)
            self.displayControlFailure = failure
            self.displayControlFailureDisplayID = failure == nil ? nil : id
            if failure == nil, let index = self.displays.firstIndex(where: { $0.id == id }) {
                self.displays[index].isActive = enabled
                if !enabled { self.displays[index].method = nil }
                // Ownership changed even if macOS briefly reports the same
                // topology. Invalidate probes started before this transaction.
                self.refresh(force: true)
            }
        }
        // Publish a main-thread transaction before queued lid recovery can
        // succeed, otherwise its old failure could overwrite that success.
        if Thread.isMainThread { finish() } else { DispatchQueue.main.async(execute: finish) }
    }

    /// The active list can include virtual devices with no picture a person
    /// can use. Those must not hide a stranded physical display.
    private static func drawableDisplayIDs(online: Set<CGDirectDisplayID>,
                                           active: Set<CGDirectDisplayID>) -> Set<CGDirectDisplayID> {
        let virtual = Set(online.filter {
            displayInfoDictionary($0)?["kCGDisplayIsVirtualDevice"] as? Bool ?? false
        })
        return BrightnessSupport.drawableDisplayIDs(
            onlineDisplayIDs: online, activeDisplayIDs: active, virtualDisplayIDs: virtual)
    }

    /// Switches one display on or off inside a display reconfiguration
    /// transaction. **Main thread only.** CoreGraphics runs a
    /// reconfiguration's callbacks inline on whichever thread drives the
    /// transaction, and in this process those callbacks are AppKit's: they
    /// rebuild `NSScreen` and post the screen-parameters notification, which
    /// is main-thread work. Driven from the work queue they run off the main
    /// thread while the main thread is itself inside CoreGraphics asking for
    /// the display list, and neither side can finish, so the app freezes with
    /// nothing left that can end it. A caller on the wrong
    /// thread is refused and logged rather than allowed to hang.
    private static func configureDisplay(
        _ id: CGDirectDisplayID, enabled: Bool
    ) -> BrightnessSupport.DisplayConfigurationResult {
        guard Thread.isMainThread else {
            log.error("refused to reconfigure display \(id) off the main thread")
            return .failed
        }
        guard let configure = DisplayConfigurationBridge.configureEnabled else { return .failed }
        guard BrightnessSupport.canConfigureDisplay(
            enabled: enabled, isBuiltIn: CGDisplayIsBuiltin(id) != 0,
            lidClosed: enabled ? lidClosed() : nil) else { return .closedLid }
        var reference: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&reference) == .success,
              let configuration = reference else { return .failed }
        guard configure(configuration, id, enabled) == 0 else {
            CGCancelDisplayConfiguration(configuration)
            return .failed
        }
        return CGCompleteDisplayConfiguration(configuration, .forAppOnly) == .success ? .success : .failed
    }

    static func lidClosed() -> Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString,
                                              kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
    }

    /// These requests outlive the brightness feature, but never the app.
    private func restoreDisplay(_ id: CGDirectDisplayID) -> BrightnessSupport.DisplayConfigurationResult {
        guard !discardReplacedDisplay(id) else { return .failed }
        let result: BrightnessSupport.DisplayConfigurationResult = canRestoreDisplay(id)
            ? Self.configureDisplay(id, enabled: true) : .failed
        deferredRestoration.record(id, result: result)
        syncLidObserver()
        if result == .success {
            displayControlFailure = nil
            displayControlFailureDisplayID = nil
        }
        return result
    }

    /// Switching on is the safe direction, so automatic recovery is refused
    /// only when this number positively names another monitor. A display that
    /// is off may report no identity at all, and old records carry none.
    private func canRestoreDisplay(_ id: CGDirectDisplayID) -> Bool {
        guard let current = Self.restorationDisplayFingerprint(id) else { return true }
        stateLock.lock()
        let original = managedDisabledDisplays[id]?.restorationFingerprint
        stateLock.unlock()
        return original == nil || original == current
    }

    private func syncLidObserver() {
        // Failed recovery outlives the feature, like closed-lid recovery.
        // Keep wake observation only while either has work left to do.
        if running || !deferredRestoration.ids.isEmpty {
            installWakeObservers()
        } else {
            removeWakeObservers()
        }
        if deferredRestoration.ids.isEmpty {
            if lidNotification != 0 { IOObjectRelease(lidNotification) }
            lidNotification = 0
            if let lidNotificationPort { IONotificationPortDestroy(lidNotificationPort) }
            lidNotificationPort = nil
            return
        }
        guard lidNotificationPort == nil else { return }
        let root = IOServiceGetMatchingService(kIOMainPortDefault,
                                               IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return }
        defer { IOObjectRelease(root) }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        let result = IOServiceAddInterestNotification(
            port, root, kIOGeneralInterest, { context, _, _, _ in
                guard let context else { return }
                let service = Unmanaged<BrightnessService>.fromOpaque(context).takeUnretainedValue()
                // Root-domain general interest includes clamshell changes. Read
                // the current property outside the callback before configuring.
                DispatchQueue.main.async { [weak service] in service?.restoreDeferredDisplays() }
            }, Unmanaged.passUnretained(self).toOpaque(), &lidNotification)
        guard result == KERN_SUCCESS else {
            IONotificationPortDestroy(port)
            Self.log.error("could not observe deferred display restoration: \(result)")
            return
        }
        lidNotificationPort = port
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        // Subscribe before rechecking: the lid may have opened since denial.
        DispatchQueue.main.async { [weak self] in self?.restoreDeferredDisplays() }
    }

    private func restoreDeferredDisplays(retryFailures: Bool = false) {
        for id in deferredRestoration.candidates(lidClosed: Self.lidClosed(),
                                                 retryFailures: retryFailures) {
            guard restoreDisplay(id) == .success else { continue }
            stateLock.lock()
            managedDisabledIDs.remove(id)
            managedDisabledDisplays.removeValue(forKey: id)
            stateLock.unlock()
            Self.forgetDisplaySwitchedOff(id)
            refresh(force: true)
        }
    }

    private static func activeDisplayIDs() -> Set<CGDirectDisplayID> {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return Set(ids.prefix(Int(count)))
    }

    private static func currentTopology() -> BrightnessSupport.DisplayTopology {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &count)
        return BrightnessSupport.DisplayTopology(
            online: Set(ids.prefix(Int(count))),
            active: activeDisplayIDs())
    }

    /// Callers hold the state lock. Discovery is an observation, not a
    /// completed enable: a disabled display can appear active briefly while
    /// macOS rebuilds its connections. An enable or a different physical
    /// monitor retires its saved row.
    private func recordDiscoveredTopology(online: Set<CGDirectDisplayID>,
                                          active: Set<CGDirectDisplayID>,
                                          fingerprints: [CGDirectDisplayID: String] = [:]) {
        knownTopology = online
        knownActiveTopology = active
        knownDisplayFingerprints = knownDisplayFingerprints.filter {
            online.contains($0.key) || managedDisabledIDs.contains($0.key)
        }
        knownDisplayFingerprints.merge(fingerprints) { _, discovered in discovered }
        let replaced = fingerprints.keys.filter { id in
            guard let original = managedDisabledDisplays[id]?.restorationFingerprint else { return false }
            return original != fingerprints[id]
        }
        if !replaced.isEmpty {
            // Preferences and restoration observers belong to main and must
            // never be changed while this caller holds the state lock.
            DispatchQueue.main.async { [weak self] in
                for id in replaced { _ = self?.discardReplacedDisplay(id) }
            }
        }
    }

    /// Main thread only, before any recovery transaction. Recheck the current
    /// owner so queued discovery cannot discard a newer explicit disable.
    private func discardReplacedDisplay(_ id: CGDirectDisplayID) -> Bool {
        let fingerprint = Self.restorationDisplayFingerprint(id)
        stateLock.lock()
        if let fingerprint { knownDisplayFingerprints[id] = fingerprint }
        guard let original = managedDisabledDisplays[id]?.restorationFingerprint,
              let current = knownDisplayFingerprints[id], original != current else {
            stateLock.unlock()
            return false
        }
        managedDisabledIDs.remove(id)
        managedDisabledDisplays.removeValue(forKey: id)
        stateLock.unlock()
        deferredRestoration.record(id, result: .success)
        Self.forgetDisplaySwitchedOff(id)
        syncLidObserver()
        displays.removeAll { $0.id == id && $0.restorationFingerprint == original }
        return true
    }

    /// AppKit gives termination hooks only a brief synchronous window. Put
    /// every dimmed picture back first, queued behind any operation already in
    /// flight: leaving one behind is the difference between quitting the app
    /// and a screen that stays dark with nothing left running to explain it.
    /// The reconfigurations then run here, on the main thread AppKit calls
    /// this from, which is where they have to run anyway (see
    /// `configureDisplay`).
    func restoreDisplaysBeforeTermination() {
        saveLevels()
        workQueue.sync { restoreAllGamma() }
        restoreManagedDisplays()
    }

    /// Switches every display this process disabled back on. Main thread only,
    /// like every other reconfiguration here.
    private func restoreManagedDisplays() {
        stateLock.lock()
        let ids = managedDisabledIDs
        stateLock.unlock()
        for id in ids {
            deferredRestoration.keep(id)
            guard restoreDisplay(id) == .success else { continue }
            stateLock.lock()
            managedDisabledIDs.remove(id)
            managedDisabledDisplays.removeValue(forKey: id)
            stateLock.unlock()
            Self.forgetDisplaySwitchedOff(id)
        }
    }

    /// Restores only curves this app dimmed, skipping any display number that
    /// now belongs to a different monitor. Runs on the work queue.
    private func restoreAllGamma() {
        for id in dimmedDisplays {
            guard let baseline = gammaBaselines[id],
                  Self.displayFingerprint(id) == baseline.fingerprint else { continue }
            CGSetDisplayTransferByTable(id, baseline.count, baseline.red,
                                        baseline.green, baseline.blue)
            Self.log.log("restored gamma baseline for display \(id)")
        }
        gammaBaselines = [:]
        dimmedDisplays = []
    }

    // MARK: - Displays switched off by this app

    /// A display switched off here disappears from the system entirely, and
    /// the row offering to switch it back on lived only in memory. If the app
    /// went away without putting it back, whether by a crash or by being
    /// forced to quit, the only way left was to unplug the screen. The
    /// intention is written down instead, and honoured on the next start.
    private static func rememberDisplaySwitchedOff(_ id: CGDirectDisplayID, fingerprint: String?) {
        let defaults = UserDefaults.standard
        var fingerprints = defaults.dictionary(forKey: DefaultsKey.displaysSwitchedOffFingerprints)
            as? [String: String] ?? [:]
        fingerprints[String(id)] = fingerprint
        // Save identity first, before the display transaction can make it
        // unavailable. A crash before writing the id cannot disable a display.
        if fingerprints.isEmpty {
            defaults.removeObject(forKey: DefaultsKey.displaysSwitchedOffFingerprints)
        } else {
            defaults.set(fingerprints, forKey: DefaultsKey.displaysSwitchedOffFingerprints)
        }
        var stored = defaults.array(forKey: DefaultsKey.displaysSwitchedOff) as? [Int] ?? []
        if !stored.contains(Int(id)) { stored.append(Int(id)) }
        defaults.set(stored, forKey: DefaultsKey.displaysSwitchedOff)
    }

    private static func forgetDisplaySwitchedOff(_ id: CGDirectDisplayID) {
        let defaults = UserDefaults.standard
        let stored = defaults.array(forKey: DefaultsKey.displaysSwitchedOff) as? [Int] ?? []
        let remaining = stored.filter { $0 != Int(id) }
        if remaining.isEmpty {
            defaults.removeObject(forKey: DefaultsKey.displaysSwitchedOff)
            defaults.removeObject(forKey: DefaultsKey.displaysSwitchedOffFingerprints)
        } else {
            defaults.set(remaining, forKey: DefaultsKey.displaysSwitchedOff)
            var fingerprints = defaults.dictionary(forKey: DefaultsKey.displaysSwitchedOffFingerprints)
                as? [String: String] ?? [:]
            fingerprints.removeValue(forKey: String(id))
            if fingerprints.isEmpty {
                defaults.removeObject(forKey: DefaultsKey.displaysSwitchedOffFingerprints)
            } else {
                defaults.set(fingerprints, forKey: DefaultsKey.displaysSwitchedOffFingerprints)
            }
        }
    }

    /// Recovers displays a previous run left off, using the identity saved
    /// before the connection disappeared. Called at startup on main, before
    /// display work. A display that cannot be switched back on yet keeps its
    /// power-on control and is tried again when the screens wake.
    func restoreDisplaysLeftOff() {
        let stored = UserDefaults.standard.array(forKey: DefaultsKey.displaysSwitchedOff) as? [Int] ?? []
        guard !stored.isEmpty else { return }
        guard DisplayConfigurationBridge.configureEnabled != nil else { return }
        let fingerprints = UserDefaults.standard.dictionary(forKey: DefaultsKey.displaysSwitchedOffFingerprints)
            as? [String: String] ?? [:]
        for id in stored {
            // The list is plain numbers on disk and can arrive edited or
            // imported, so anything that is not a display number is skipped
            // rather than converted.
            guard let displayID = CGDirectDisplayID(exactly: id) else { continue }
            let currentFingerprint = Self.restorationDisplayFingerprint(displayID)
            let display = BrightnessDisplay(
                id: displayID,
                name: Self.displayName(displayID, info: Self.displayInfoDictionary(displayID),
                                       screenNames: [:]),
                isBuiltIn: CGDisplayIsBuiltin(displayID) != 0,
                method: nil, isActive: false, brightness: 1, readable: false,
                restorationFingerprint: fingerprints[String(displayID)])
            stateLock.lock()
            if let currentFingerprint {
                knownDisplayFingerprints[displayID] = currentFingerprint
            }
            managedDisabledIDs.insert(displayID)
            if managedDisabledDisplays[displayID] == nil {
                managedDisabledDisplays[displayID] = display
            }
            stateLock.unlock()
            deferredRestoration.keep(displayID)
            guard restoreDisplay(displayID) == .success else { continue }
            stateLock.lock()
            managedDisabledIDs.remove(displayID)
            managedDisabledDisplays.removeValue(forKey: displayID)
            stateLock.unlock()
            Self.forgetDisplaySwitchedOff(displayID)
        }
    }

    // MARK: - Brightness keys (follow the pointer)

    private func syncKeyTap() {
        guard !tapsAreSuspended() else { return }
        let defaults = UserDefaults.standard
        let wantsKeyRouting = defaults.bool(forKey: DefaultsKey.brightnessKeysEnabled)
        // An island away in full screen, or set to stay hidden until hover,
        // shows no notices while closed, so its keys keep the system's own
        // feedback. The plain key tap runs on its own thread and keeps this
        // sample; the island asks for a new one when full screen hides it.
        // The island is asked only when it routes brightness, so a removed
        // island is never loaded just to answer.
        let islandRoutes = NotchSupport.routes(.brightness)
        let wantsBrightnessOSD = BrightnessSupport.overlayReplacesNative(
            overlayEnabled: defaults.bool(forKey: DefaultsKey.brightnessOSDEnabled),
            islandRoutes: islandRoutes,
            islandShowsNotices: islandRoutes && NotchService.shared.acceptsSystemFeedback
                && !NotchSupport.hidesUntilHover(in: defaults)) && brightnessOSDSupported
        let wantsKeyboardLight = NotchSupport.routes(.keyboardLight) && keyboardLightBridge != nil
        if !wantsKeyboardLight || !SessionActivity.shared.isActive {
            keyboardNoticeWork?.cancel(); keyboardNoticeWork = nil
        }
        let keyStep = self.keyStep
        let wantsFinerSteps = keyStep != .standard
        let wanted = SessionActivitySupport.tapShouldRun(
            featureWanted: (running && (wantsKeyRouting || wantsBrightnessOSD || wantsFinerSteps))
                || wantsKeyboardLight,
            accessibilityGranted: AXIsProcessTrusted(),
            sessionIsActive: SessionActivity.shared.isActive)
        if wanted { installKeyTap() } else { removeKeyTap() }
        // Other keyboards send brightness as plain key presses. Their
        // keystroke tap is only earned when this app answers a brightness key
        // instead of the system: the pointer decides the target, an overlay
        // or the island stands in for the system's own, or a finer step.
        if wanted, running, BrightnessSupport.answersPlainBrightnessKeys(followsPointer: wantsKeyRouting,
                                                                          overlayReplacesNative: wantsBrightnessOSD,
                                                                          finerSteps: wantsFinerSteps) {
            let hotKeys = UserDefaults(suiteName: "com.apple.symbolichotkeys")?
                .dictionary(forKey: "AppleSymbolicHotKeys")
            let adjusts = BrightnessSupport.functionKeysAdjustBrightness(symbolicHotKeys: hotKeys)
            let overlayReplaces = wantsBrightnessOSD
            let systemTarget = systemKeyTarget?.id
            keyThreadLock.withLock {
                functionKeysAdjustBrightness = adjusts
                overlayReplacesNativeOSD = overlayReplaces
                functionKeysFollowPointer = wantsKeyRouting
                functionKeySystemTarget = systemTarget
                functionKeyStep = keyStep
            }
            installFunctionKeyTap()
        } else {
            removeFunctionKeyTap()
        }
    }

    /// The display the system's own brightness keys move: the built-in panel,
    /// or in clamshell mode a display on the same system pipeline.
    private var systemKeyTarget: BrightnessDisplay? {
        displays.first(where: { $0.isBuiltIn && $0.isActive && $0.method == .system })
            ?? displays.first(where: { $0.isActive && $0.method == .system })
    }

    private func installKeyTap() {
        guard !tapsAreSuspended(), keyTap == nil else { return }
        let systemDefined = CGEventType(rawValue: UInt32(NSEvent.EventType.systemDefined.rawValue))!
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let service = Unmanaged<BrightnessService>.fromOpaque(userInfo).takeUnretainedValue()
            return service.handleKeyEvent(type: type, event: event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                          place: .headInsertEventTap,
                                          options: .defaultTap,
                                          eventsOfInterest: CGEventMask(1 << systemDefined.rawValue),
                                          callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return }
        keyTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        keyTapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func removeKeyTap() {
        guard let tap = keyTap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let keyTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), keyTapSource, .commonModes)
        }
        CFMachPortInvalidate(tap)
        keyTapSource = nil
        keyTap = nil
        keyOwnership = BrightnessSupport.BrightnessKeyOwnership()
    }

    // MARK: - Brightness keys on other keyboards

    /// Stops only the media-key and ordinary-function-key event taps before a
    /// permission reset. This intentionally leaves display routes, observers,
    /// OSD state, disabled displays and gamma curves untouched. The guard
    /// keeps session/rebuild callbacks from bringing either tap back while
    /// the reset is in progress. MUST run on the main thread.
    func suspendInputTaps() {
        keyThreadLock.withLock { inputTapsSuspended = true }
        removeKeyTap()
        removeFunctionKeyTap()
    }

    /// Ends the reset-only guard after TCC work has completed (or an
    /// uninstall aborts before TCC is touched), then lets the normal
    /// preference and permission checks decide whether to reinstall the taps.
    /// MUST run on the main thread.
    func resumeInputTaps() {
        keyThreadLock.withLock { inputTapsSuspended = false }
        syncKeyTap()
    }

    private func installFunctionKeyTap() {
        let thread = keyThreadLock.withLock { () -> Thread? in
            guard !inputTapsSuspended else { return nil }
            if functionKeyThread != nil {
                if shouldStopFunctionKeyThread { pendingFunctionKeyRestart = true }
                return nil
            }
            shouldStopFunctionKeyThread = false
            pendingFunctionKeyRestart = false
            let thread = Thread { [weak self] in self?.runFunctionKeyTap() }
            thread.name = "Hexa Brightness Keys"
            thread.qualityOfService = .userInteractive
            functionKeyThread = thread
            return thread
        }
        thread?.start()
    }

    private func removeFunctionKeyTap() {
        let snapshot = keyThreadLock.withLock {
            () -> (runLoop: CFRunLoop?, tap: CFMachPort?, threadExists: Bool) in
            shouldStopFunctionKeyThread = true
            pendingFunctionKeyRestart = false
            swallowedKeyCodes.removeAll()
            return (functionKeyRunLoop, functionKeyTap, functionKeyThread != nil)
        }
        if let tap = snapshot.tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoop = snapshot.runLoop {
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) {
                CFRunLoopStop(runLoop)
            }
            CFRunLoopWakeUp(runLoop)
        } else if !snapshot.threadExists {
            keyThreadLock.withLock {
                shouldStopFunctionKeyThread = false
                functionKeyThread = nil
            }
        }
    }

    private func runFunctionKeyTap() {
        autoreleasepool {
            let runLoop = CFRunLoopGetCurrent()
            keyThreadLock.withLock { functionKeyRunLoop = runLoop }
            let stopBeforeCreating = keyThreadLock.withLock { shouldStopFunctionKeyThread }
            guard !stopBeforeCreating else {
                if clearFunctionKeyThread() { installFunctionKeyTap() }
                return
            }
            let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
                | CGEventMask(1 << CGEventType.keyUp.rawValue)
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, userInfo in
                    guard let userInfo else { return Unmanaged.passUnretained(event) }
                    let service = Unmanaged<BrightnessService>.fromOpaque(userInfo)
                        .takeUnretainedValue()
                    return service.routeFunctionKey(type: type, event: event)
                },
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            ) else {
                _ = clearFunctionKeyThread()
                return
            }
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            keyThreadLock.withLock { functionKeyTap = tap }
            CFRunLoopAddSource(runLoop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            if keyThreadLock.withLock({ shouldStopFunctionKeyThread }) {
                CGEvent.tapEnable(tap: tap, enable: false)
            } else {
                CFRunLoopRun()
            }
            CGEvent.tapEnable(tap: tap, enable: false)
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
            CFMachPortInvalidate(tap)
            if clearFunctionKeyThread() { installFunctionKeyTap() }
        }
    }

    private func clearFunctionKeyThread() -> Bool {
        keyThreadLock.withLock {
            let restart = pendingFunctionKeyRestart
            functionKeyTap = nil
            functionKeyRunLoop = nil
            functionKeyThread = nil
            shouldStopFunctionKeyThread = false
            pendingFunctionKeyRestart = false
            swallowedKeyCodes.removeAll()
            return restart
        }
    }

    /// Runs on the tap thread. The window server holds every keystroke in the
    /// session until this returns, so anything that is not one of the four
    /// brightness codes leaves immediately, and nothing here reads state that
    /// belongs to the main thread: the target display comes from the display
    /// server and the route from behind the state lock.
    private func routeFunctionKey(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let shouldSync = keyThreadLock.withLock { () -> Bool in
                guard SessionActivity.shared.isActive, AXIsProcessTrusted(),
                      !shouldStopFunctionKeyThread, let tap = functionKeyTap else {
                    return true
                }
                guard !inputTapsSuspended else { return false }
                // Keep the lock through the enable so a main-thread suspend
                // cannot disable the tap and then lose a race to re-enable it.
                CGEvent.tapEnable(tap: tap, enable: true)
                return false
            }
            if shouldSync {
                DispatchQueue.main.async { [weak self] in self?.syncKeyTap() }
            }
            return Unmanaged.passUnretained(event)
        }
        guard !tapsAreSuspended() else {
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown || type == .keyUp else {
            return Unmanaged.passUnretained(event)
        }
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        guard BrightnessSupport.isBrightnessKeyCode(keyCode) else {
            return Unmanaged.passUnretained(event)
        }
        // A release is consumed only when its press was, so the system never
        // receives half a key.
        guard type == .keyDown else {
            let consumed = keyThreadLock.withLock { swallowedKeyCodes.remove(keyCode) != nil }
            return consumed ? nil : Unmanaged.passUnretained(event)
        }

        let (adjusts, keyStep) = keyThreadLock.withLock { (functionKeysAdjustBrightness, functionKeyStep) }
        let modifiers = event.flags.intersection([.maskCommand, .maskControl,
                                                  .maskAlternate, .maskShift])
        guard let press = BrightnessSupport.brightnessFunctionKeyEvent(
            keyCode: keyCode,
            isKeyDown: true,
            isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
            hasModifiers: !modifiers.isEmpty,
            functionKeysAdjustBrightness: adjusts)
        else { return Unmanaged.passUnretained(event) }
        // A press the system performs itself still takes a finer step, as
        // the system's own quarter steps. Modified presses never got here.
        func leaveToSystem() -> Unmanaged<CGEvent>? {
            guard let count = keyStep.systemQuarterSteps else { return Unmanaged.passUnretained(event) }
            keyThreadLock.withLock { _ = swallowedKeyCodes.insert(keyCode) }
            let increase = press.delta > 0
            DispatchQueue.main.async { Self.postSystemQuarterSteps(increase: increase, count: count) }
            return nil
        }

        let (followsPointer, systemTarget, overlayReplacesNative) = keyThreadLock.withLock {
            (functionKeysFollowPointer, functionKeySystemTarget, overlayReplacesNativeOSD)
        }
        var pointerDisplay: CGDirectDisplayID = 0
        var matched: UInt32 = 0
        let underPointer = followsPointer
            && CGGetDisplaysWithPoint(event.location, 1, &pointerDisplay, &matched) == .success && matched > 0
        guard let displayID = BrightnessSupport.plainKeyTarget(followsPointer: followsPointer,
                                                               pointerDisplay: underPointer ? pointerDisplay : nil,
                                                               systemTarget: systemTarget)
        else { return leaveToSystem() }

        stateLock.lock()
        let route = routes[displayID]
        stateLock.unlock()
        guard let route, followsPointer || route.method == .system else { return leaveToSystem() }
        if route.method == .system {
            // Same rule the media keys follow, so both kinds of keyboard
            // behave alike: the built-in panel keeps the system's own handling
            // and its animation unless the app's own overlay replaces it, and
            // every other system-routed display has to be stepped here,
            // because the system only ever moves its native target.
            guard BrightnessSupport.stepsSystemRoutedDisplay(
                followsPointer: followsPointer,
                displayIsBuiltIn: CGDisplayIsBuiltin(displayID) != 0,
                overlayReplacesNative: overlayReplacesNative
            ), BrightnessBridge.setBrightness != nil else {
                return leaveToSystem()
            }
        }
        keyThreadLock.withLock { _ = swallowedKeyCodes.insert(keyCode) }
        DispatchQueue.main.async { [weak self] in
            self?.applyKeyStep(press, to: displayID, method: route.method)
        }
        return nil
    }

    /// The actual step, always on the main thread, shared by both key paths.
    private func applyKeyStep(_ press: BrightnessSupport.BrightnessKeyEvent,
                              to displayID: CGDirectDisplayID,
                              method: BrightnessDisplay.Method) {
        // The island shows the step on its own; the overlay needs its option.
        let showOSD = UserDefaults.standard.bool(forKey: DefaultsKey.brightnessOSDEnabled)
        step(displayID, method: method, delta: keyStep.limited(press.delta), showOSD: showOSD)
    }

    /// One brightness key press sent on as the system's own Option-Shift
    /// quarter steps: the system moves its display and shows its usual
    /// feedback, only in finer steps. Main thread only.
    private static func postSystemQuarterSteps(increase: Bool, count: Int) {
        for event in BrightnessSupport.systemQuarterStepEvents(increase: increase, count: count) {
            event.post(tap: .cgSessionEventTap)
        }
    }

    /// Moves a display one step from where it actually is.
    ///
    /// A step is only as good as the value it starts from, and a remembered
    /// one goes out of date on its own: the monitor has buttons of its own,
    /// and its level is read once when the routes are built, which can be a
    /// moment when the panel answers badly. Starting from a stale value and
    /// writing the result is what threw a monitor sitting at 80% down to one
    /// step above nothing. So a step that follows a pause asks
    /// the monitor where it is first, exactly as the system-routed path
    /// already did; steps in a burst keep using the running value, so holding
    /// a key stays smooth and does not put a read between every press.
    private func step(_ displayID: CGDirectDisplayID,
                      method: BrightnessDisplay.Method,
                      delta: Double,
                      showOSD: Bool) {
        let display = displays.first(where: { $0.id == displayID })
        stateLock.lock()
        let known = levelKnownAt[displayID]
        let route = routes[displayID]
        let onlinePathKeys = routes.values.map(\.ddcPathKey)
        stateLock.unlock()
        guard route?.method == method, display?.method == method else { return }
        guard !(route?.method == .ddc && route?.ddcPathKey.map { forcedSoftwarePaths().contains($0) } == true) else {
            return
        }
        let cached = display?.brightness
        if method == .system {
            guard let current = currentSystemBrightness(for: displayID, fallback: cached) else { return }
            commitStep(from: current, delta: delta, to: displayID, method: method, showOSD: showOSD)
            return
        }
        let fresh = BrightnessSupport.trustsRememberedLevel(lastKnownAt: known, now: Date(),
                                                            window: Self.levelTrustWindow)
        // Gamma dimming is this app's own doing, so the remembered value is
        // the truth by construction and there is nothing to ask.
        guard method == .ddc, let route, route.ddcReadable, !fresh,
              let service = route.service else {
            guard let current = cached else { return }
            commitStep(from: current, delta: delta, to: displayID, method: method, showOSD: showOSD)
            return
        }
        // A press that lands while the monitor is being read joins the step
        // that read is about to commit. Starting a second read instead would
        // begin from the same value the first press has not written yet, and
        // two taps would move the monitor a single step.
        if var pending = ddcPendingSteps[displayID] {
            pending.delta += delta
            ddcPendingSteps[displayID] = pending
            return
        }
        let request = UUID()
        ddcPendingSteps[displayID] = (request: request, delta: 0)
        // Reading a monitor takes long enough to be felt, so it happens off
        // the main thread and the step follows the answer.
        workQueue.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let stillMatching = self.routes[displayID]?.method == route.method
                && self.routes[displayID]?.ddcPathKey == route.ddcPathKey
            self.stateLock.unlock()
            let forcedBeforeProbe = route.ddcPathKey.map { self.forcedSoftwarePaths().contains($0) } ?? false
            let probe: DDCProbe?
            if stillMatching, !forcedBeforeProbe {
                let measured = self.ddcProbeLuminance(for: displayID, service: service,
                                                      chip: route.chipAddress)
                probe = measured
                self.stateLock.lock()
                let routeValid = self.routes[displayID]?.method == route.method
                    && self.routes[displayID]?.ddcPathKey == route.ddcPathKey
                if case .replied = measured {
                    self.stateLock.unlock()
                    if routeValid, !(route.ddcPathKey.map { self.forcedSoftwarePaths().contains($0) } ?? false) {
                        self.forgetWriteOnlyDDCPath(route.ddcPathKey)
                    }
                } else {
                    if routeValid {
                        self.routes[displayID]?.ddcReadable = false
                    }
                    self.stateLock.unlock()
                    if routeValid, !(route.ddcPathKey.map { self.forcedSoftwarePaths().contains($0) } ?? false) {
                        if case .writeOnly = measured {
                            // Same rule as the rebuild's verdict store: a fallback key
                            // two identical monitors share carries no verdict, or the
                            // twin staying online inherits this one's bad moment.
                            let unambiguous = BrightnessSupport.unambiguousPathKeys(onlinePathKeys)
                            if let key = route.ddcPathKey, unambiguous.contains(key) {
                                self.rememberWriteOnlyDDCPath(key)
                            }
                        }
                        Self.log.log("ddc reads stopped answering for display \(displayID); future steps will write only")
                    }
                }
            } else {
                probe = nil
            }
            DispatchQueue.main.async {
                guard self.ddcPendingSteps[displayID]?.request == request else { return }
                let queued = self.ddcPendingSteps.removeValue(forKey: displayID)?.delta ?? 0
                guard let probe else { return }
                var current = cached
                self.stateLock.lock()
                let superseded = self.levelKnownAt[displayID] != known
                let currentRoute = self.routes[displayID]
                let routeChanged = currentRoute?.method != route.method
                    || currentRoute?.ddcPathKey != route.ddcPathKey
                self.stateLock.unlock()
                guard !routeChanged else { return }
                if let pathKey = route.ddcPathKey, self.forcedSoftwarePaths().contains(pathKey) { return }
                if superseded {
                    // A level set while the monitor was being read is newer than the read.
                    current = self.displays.first(where: { $0.id == displayID })?.brightness ?? cached
                } else if case let .replied(value, maximum) = probe {
                    let level = BrightnessSupport.normalized(
                        current: value, maximum: BrightnessSupport.sanitizedMaximum(maximum))
                    Self.log.log("display \(displayID) reads \(level) before stepping")
                    current = level
                    if let index = self.displays.firstIndex(where: { $0.id == displayID }) {
                        self.displays[index].brightness = level
                    }
                }
                guard let current else { return }
                self.commitStep(from: current, delta: delta + queued, to: displayID,
                                method: method, showOSD: showOSD)
            }
        }
    }

    private func commitStep(from current: Double,
                            delta: Double,
                            to displayID: CGDirectDisplayID,
                            method: BrightnessDisplay.Method,
                            showOSD: Bool) {
        let stepped = BrightnessSupport.steppedBrightness(current, delta: delta)
        Self.log.log("key step display \(displayID) route \(String(describing: method), privacy: .public) \(current) to \(stepped)")
        setBrightness(stepped, for: displayID, showOSD: showOSD, smooth: true)
    }

    /// Routes a handled brightness key press to the pointer display when that
    /// option is on, otherwise replacing only the system target's overlay.
    /// Both halves are swallowed so the system never performs the same step.
    /// With a finer step, a press left to the system becomes its own quarter
    /// steps instead.
    private func handleKeyEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard !tapsAreSuspended() else { return Unmanaged.passUnretained(event) }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if SessionActivity.shared.isActive, AXIsProcessTrusted(), let keyTap {
                CGEvent.tapEnable(tap: keyTap, enable: true)
            } else {
                DispatchQueue.main.async { [weak self] in self?.syncKeyTap() }
            }
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == UInt32(NSEvent.EventType.systemDefined.rawValue),
              let nsEvent = NSEvent(cgEvent: event) else { return Unmanaged.passUnretained(event) }
        if BrightnessSupport.isKeyboardLightPress(subtype: Int(nsEvent.subtype.rawValue), data1: nsEvent.data1) {
            let modifiers = nsEvent.modifierFlags
            if modifiers.intersection([.command, .control]).isEmpty,
               !modifiers.contains(.option) || modifiers.contains(.shift) {
                scheduleKeyboardLightNotice()
            }
            return Unmanaged.passUnretained(event)
        }
        // The quarter steps this app sends on below belong to the system.
        guard event.getIntegerValueField(.eventSourceUserData) != BrightnessSupport.systemQuarterStepMarker else {
            return Unmanaged.passUnretained(event)
        }
        guard running, let press = BrightnessSupport.brightnessKeyEvent(subtype: Int(nsEvent.subtype.rawValue),
                                                               data1: nsEvent.data1)
        else { return Unmanaged.passUnretained(event) }
        guard case .app(let ownedDelta) = keyOwnership.owner(
            of: press,
            option: event.flags.contains(.maskAlternate),
            shift: event.flags.contains(.maskShift),
            commandOrControl: !event.flags.isDisjoint(with: [.maskCommand, .maskControl]))
        else { return Unmanaged.passUnretained(event) }

        let defaults = UserDefaults.standard
        let followsPointer = defaults.bool(forKey: DefaultsKey.brightnessKeysEnabled)
        let showsOverlay = defaults.bool(forKey: DefaultsKey.brightnessOSDEnabled)
        let keyStep = self.keyStep
        let delta = keyStep.limited(ownedDelta)
        // A press left to the system still takes a finer step, as the
        // system's own quarter steps, and both of its halves are replaced.
        func leaveToSystem() -> Unmanaged<CGEvent>? {
            guard let count = BrightnessSupport.systemQuarterSteps(
                for: keyStep, command: event.flags.contains(.maskCommand),
                control: event.flags.contains(.maskControl),
                option: event.flags.contains(.maskAlternate))
            else { return Unmanaged.passUnretained(event) }
            if press.isKeyDown { Self.postSystemQuarterSteps(increase: press.delta > 0, count: count) }
            return nil
        }
        // This tap runs on the main thread, so every press asks the island
        // whether it shows notices right now.
        let islandRoutes = NotchSupport.routes(.brightness)
        let wantsBrightnessOSD = BrightnessSupport.overlayReplacesNative(
            overlayEnabled: showsOverlay, islandRoutes: islandRoutes,
            islandShowsNotices: islandRoutes && NotchService.shared.showsSystemFeedback)
        let displayID: CGDirectDisplayID
        if followsPointer {
            let pointer = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: {
                NSMouseInRect(pointer, $0.frame, false)
            }), let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                           as? NSNumber)?.uint32Value else {
                return leaveToSystem()
            }
            displayID = id
        } else if wantsBrightnessOSD, let systemTarget = systemKeyTarget {
            // With pointer routing off, keep the native target. In clamshell
            // mode this can be a system-managed external display.
            displayID = systemTarget.id
        } else {
            return leaveToSystem()
        }

        stateLock.lock()
        let route = routes[displayID]
        stateLock.unlock()
        guard let route else { return leaveToSystem() }
        if route.method == .system {
            // The system's own key handling only ever steps its native
            // target, never the display under the pointer, so a pointer
            // routed press on a system-routed external display (Apple
            // pipeline monitors, or any display in clamshell mode) is
            // stepped here instead of passed through.
            // The published list can lag a rebuild by a beat; resolve the
            // panel kind from the display server so a press never lands on
            // the wrong side of the built-in check.
            let isBuiltIn = displays.first(where: { $0.id == displayID })?.isBuiltIn
                ?? (CGDisplayIsBuiltin(displayID) != 0)
            guard BrightnessSupport.stepsSystemRoutedDisplay(
                followsPointer: followsPointer,
                displayIsBuiltIn: isBuiltIn,
                overlayReplacesNative: wantsBrightnessOSD && brightnessOSDSupported
            ), BrightnessBridge.setBrightness != nil else {
                // The built-in panel keeps the system's native brightness
                // handling and animation unless the overlay replaces it.
                return leaveToSystem()
            }
            if press.isKeyDown, let current = currentSystemBrightness(
                for: displayID,
                fallback: displays.first(where: { $0.id == displayID })?.brightness
            ) {
                let stepped = BrightnessSupport.steppedBrightness(current, delta: delta)
                Self.log.log("key step display \(displayID) route system \(current) to \(stepped)")
                setBrightness(stepped, for: displayID, showOSD: showsOverlay, smooth: true)
            }
            // Both halves are replaced so the system never draws a second OSD.
            return nil
        }
        guard followsPointer else {
            return leaveToSystem()
        }
        if press.isKeyDown {
            step(displayID, method: route.method, delta: delta, showOSD: showsOverlay)
        }
        return nil
    }

    private func currentSystemBrightness(for id: CGDirectDisplayID,
                                         fallback: Double?) -> Double? {
        stateLock.lock()
        let queued = pendingLevels[id]?.value
        let requested = systemWritesInFlight.contains(id) ? rememberedLevel(for: id) : nil
        stateLock.unlock()
        if let queued { return queued }
        if let requested { return requested }
        // Same reason as the rebuild: a sleeping panel answers a number it
        // cannot honour, so the last value known good is the better base.
        var live: Float = -1
        if CGDisplayIsAsleep(id) == 0, let read = BrightnessBridge.getBrightness,
           read(id, &live) == 0, live >= 0, live <= 1 {
            return Double(live)
        }
        return fallback
    }

    // MARK: - Screen changes

    /// EDR ramps fire this notification in storms with no topology change
    /// (over a hundred times in two seconds, measured). Use one fixed settle
    /// window from the first event: resetting it for every notification made
    /// a newly connected display wait behind the whole storm.
    private func screensChanged() {
        guard running, rebuildDebounce == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.running else { return }
            self.rebuildDebounce = nil
            let topology = Self.currentTopology()
            self.stateLock.lock()
            let changed = topology.online != self.knownTopology
                || topology.active != self.knownActiveTopology
            self.stateLock.unlock()
            if changed {
                Self.log.log("topology changed to \(topology.online.sorted().map(String.init).joined(separator: ","), privacy: .public); rebuilding")
                let drawable = Self.drawableDisplayIDs(online: topology.online,
                                                       active: topology.active)
                if !self.restoreManagedDisplayIfHeadless(drawableDisplayIDs: drawable) {
                    self.refresh()
                }
            }
        }
        rebuildDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// A user can intentionally turn off the built-in panel while an external
    /// display remains. If that last active display is then unplugged, there
    /// is no UI left to reverse the choice, so restore one display that this
    /// process disabled and leave every unrelated display configuration alone.
    private func restoreManagedDisplayIfHeadless(drawableDisplayIDs: Set<CGDirectDisplayID>) -> Bool {
        stateLock.lock()
        let candidates = BrightnessSupport.headlessRecoveryCandidates(
            drawableDisplayIDs: drawableDisplayIDs,
            managedDisabledIDs: managedDisabledIDs,
            builtInDisabledIDs: Set(managedDisabledDisplays.values
                .filter(\.isBuiltIn).map(\.id)))
        stateLock.unlock()
        guard !candidates.isEmpty else { return false }

        pendingDisplayIDs.formUnion(candidates)
        // Already on the main thread, which is where the reconfiguration has
        // to run (see `configureDisplay`); the hop only lets the pending state
        // reach the panel before the transaction blocks it.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            var restored: CGDirectDisplayID?
            var failedID: CGDirectDisplayID?
            var failure: DisplayControlFailure = .closedLid
            for id in candidates {
                if self.discardReplacedDisplay(id) {
                    failure = .failed
                    failedID = id
                    continue
                }
                let result: BrightnessSupport.DisplayConfigurationResult = self.canRestoreDisplay(id)
                    ? Self.configureDisplay(id, enabled: true) : .failed
                self.deferredRestoration.recordHeadless(id, result: result)
                self.syncLidObserver()
                if result == .success {
                    self.displayControlFailure = nil
                    self.displayControlFailureDisplayID = nil
                }
                if result == .success {
                    restored = id
                    break
                }
                if result == .failed {
                    failure = .failed
                    failedID = id
                }
            }
            if let restored {
                self.deferredRestoration.cancelHeadless()
                self.syncLidObserver()
                self.stateLock.lock()
                self.managedDisabledIDs.remove(restored)
                self.managedDisabledDisplays.removeValue(forKey: restored)
                self.stateLock.unlock()
                Self.forgetDisplaySwitchedOff(restored)
                Self.log.log("restored display \(restored) after the active display set became empty")
            } else {
                Self.log.error("could not restore a display after the active display set became empty")
            }
            self.pendingDisplayIDs.subtract(candidates)
            self.displayControlFailure = restored == nil ? failure : nil
            self.displayControlFailureDisplayID = restored == nil ? failedID : nil
            self.refresh(force: true)
        }
        return true
    }

    // MARK: - Waking up

    /// Sleep takes the connection to every external monitor down with it, and
    /// the channel this app speaks to each one through is a new one once the
    /// connection returns. The channels held from before the sleep then lead
    /// nowhere: the sliders and the brightness keys go through the motions
    /// and the monitor never hears any of it, until opening the panel looks
    /// everything up again. Nothing else can catch this, because the list of
    /// displays is exactly the same on both sides of the sleep and the check
    /// above has nothing to compare. Waking is the signal.
    private func installWakeObservers() {
        guard wakeObservers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        wakeObservers = [NSWorkspace.didWakeNotification,
                         NSWorkspace.screensDidWakeNotification].map { name in
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.displaysWokeUp()
            }
        }
    }

    private func removeWakeObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        for observer in wakeObservers { workspace.removeObserver(observer) }
        wakeObservers = []
        wakeRebuild?.cancel()
        wakeRebuild = nil
    }

    /// One wake arrives as both notifications, and the screens usually wake a
    /// moment before the monitors have finished negotiating, so the two fold
    /// into a single pass that waits for the connections to settle.
    private func displaysWokeUp() {
        guard running || !deferredRestoration.ids.isEmpty else { return }
        wakeRebuild?.cancel()
        stateLock.lock()
        ddcRetry?.cancel()
        ddcRetry = nil
        serviceDiscoveryRetries.reset()
        stateLock.unlock()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.wakeRebuild = nil
            guard self.running || !self.deferredRestoration.ids.isEmpty else { return }
            self.restoreDeferredDisplays(retryFailures: true)
            guard self.running else { return }
            Self.log.log("woke from sleep; rebuilding display routes")
            self.refresh(force: true)
        }
        wakeRebuild = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wakeSettleDelay, execute: work)
    }

    private func scheduleDDCRetry(after delay: TimeInterval, generation: Int) {
        guard running, wakeRebuild == nil, delay.isFinite else { return }
        let clamped = max(0, delay)
        stateLock.lock()
        guard generation == rebuildGeneration else {
            stateLock.unlock()
            return
        }
        ddcRetry?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.running else { return }
            self.stateLock.lock()
            self.ddcRetry = nil
            self.stateLock.unlock()
            Self.log.log("retrying ddc service discovery")
            self.refresh(force: true)
        }
        ddcRetry = work
        stateLock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + clamped, execute: work)
    }

    // MARK: - Rebuild (work queue)

    private func rebuild(generation: Int, previousDisplays: [BrightnessDisplay],
                         screenNames: [CGDirectDisplayID: String]) {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &count)
        let onlineIDs = Array(ids.prefix(Int(count)))
        let fingerprints = Dictionary(uniqueKeysWithValues: onlineIDs.compactMap { id in
            Self.restorationDisplayFingerprint(id).map { (id, $0) }
        })

        let seenTopology = Set(onlineIDs)
        let activeTopology = Self.activeDisplayIDs()
        var built: [BrightnessDisplay] = []
        var newRoutes: [CGDirectDisplayID: Route] = [:]
        var externalDisplays: [(id: CGDirectDisplayID,
                                builtIndex: Int?,
                                isDDCCandidate: Bool,
                                identity: BrightnessSupport.DisplayIdentity)] = []
        var virtualIDs = Set<CGDirectDisplayID>()

        for id in onlineIDs {
            let info = Self.displayInfoDictionary(id)
            // Read before the mirroring guard below, so the snapshot the panel
            // decides from covers every online display, exactly like the live
            // reading it replaces.
            let isVirtual = info?["kCGDisplayIsVirtualDevice"] as? Bool ?? false
            if isVirtual { virtualIDs.insert(id) }
            let isAirPlay = info?["kCGDisplayIsAirPlay"] as? Bool ?? false
            let isBuiltIn = CGDisplayIsBuiltin(id) != 0
            // A mirroring display follows its source; the source's slider is
            // the real control, yet an external mirror still owns a DCP proxy.
            if CGDisplayMirrorsDisplay(id) != 0 {
                if !isBuiltIn, !isVirtual, !isAirPlay {
                    externalDisplays.append((id: id, builtIndex: nil, isDDCCandidate: false,
                                             identity: Self.displayIdentity(id, info: info)))
                }
                continue
            }
            if isVirtual || isAirPlay {
                continue
            }
            let name = Self.displayName(id, info: info, screenNames: screenNames)
            let isActive = activeTopology.contains(id)

            if !isActive {
                stateLock.lock()
                let level = rememberedLevel(for: id) ?? 1.0
                stateLock.unlock()
                let builtIndex = built.count
                built.append(BrightnessDisplay(id: id, name: name, isBuiltIn: isBuiltIn,
                                               method: nil, isActive: false,
                                               brightness: level, readable: false))
                if !isBuiltIn {
                    externalDisplays.append((id: id, builtIndex: builtIndex, isDDCCandidate: false,
                                             identity: Self.displayIdentity(id, info: info)))
                }
                continue
            }

            // A panel that is asleep answers a reading it cannot honour, and
            // it has been measured answering zero for a display sitting at a
            // third of its range. Taking that as the truth is what leaves a
            // later key press stepping up from nothing.
            let asleep = CGDisplayIsAsleep(id) != 0
            var level: Float = -1
            if let read = BrightnessBridge.getBrightness,
               read(id, &level) == 0, level >= 0, level <= 1 {
                // The system pipeline answers for this display (built-in
                // panel or an Apple external display). A reading taken while
                // the panel sleeps is kept out of the remembered level: it
                // has been measured answering zero for a display sitting at a
                // third of its range, and a later key press would step up
                // from that nothing.
                stateLock.lock()
                let remembered = rememberedLevel(for: id)
                stateLock.unlock()
                let trusted = asleep ? (remembered ?? Double(level)) : Double(level)
                let builtIndex = built.count
                built.append(BrightnessDisplay(id: id, name: name, isBuiltIn: isBuiltIn,
                                               method: .system, isActive: true,
                                               brightness: trusted, readable: !asleep,
                                               routeKind: .system))
                newRoutes[id] = Route(method: .system, service: nil, maximum: 100)
                if !isBuiltIn {
                    externalDisplays.append((id: id, builtIndex: builtIndex, isDDCCandidate: false,
                                             identity: Self.displayIdentity(id, info: info)))
                }
                if !asleep {
                    stateLock.lock()
                    levelKnownAt[id] = Date()
                    stateLock.unlock()
                }
                continue
            }
            guard !isBuiltIn else { continue }
            let builtIndex = built.count
            externalDisplays.append((id: id, builtIndex: builtIndex, isDDCCandidate: true,
                                     identity: Self.displayIdentity(id, info: info)))
            // Placeholder; the DDC pass below fills brightness and route.
            built.append(BrightnessDisplay(id: id, name: name, isBuiltIn: false,
                                           method: .ddc, isActive: true,
                                           brightness: 0.5, readable: false))
        }

        let ddcCandidates = externalDisplays.enumerated().compactMap { offset, item
            -> (externalIndex: Int, builtIndex: Int, identity: BrightnessSupport.DisplayIdentity)? in
            guard item.isDDCCandidate, let builtIndex = item.builtIndex else { return nil }
            return (offset, builtIndex, item.identity)
        }

        let drawableIDs = BrightnessSupport.drawableDisplayIDs(
            onlineDisplayIDs: seenTopology, activeDisplayIDs: activeTopology,
            virtualDisplayIDs: virtualIDs)

        stateLock.lock()
        let disabledSnapshots = managedDisabledDisplays
        // Still the previous rebuild's set at this point: what was not in it
        // just arrived, or returned from a connection gap.
        let previousTopology = knownTopology
        let topologyChanged = seenTopology != knownTopology
            || activeTopology != knownActiveTopology
        let discoveryIsCurrent = generation == rebuildGeneration
        let canPublishDiscovery = discoveryIsCurrent && topologyChanged
        if discoveryIsCurrent {
            // The power control only becomes safe when it sees the new active
            // set. Brightness routes remain untouched until probing finishes.
            recordDiscoveredTopology(online: seenTopology, active: activeTopology,
                                     fingerprints: fingerprints)
        }
        stateLock.unlock()
        for (id, display) in disabledSnapshots where !seenTopology.contains(id) {
            built.append(display)
        }

        if canPublishDiscovery {
            let previousByID = Dictionary(uniqueKeysWithValues: previousDisplays.map { ($0.id, $0) })
            let discovered = built.map { display -> BrightnessDisplay in
                guard display.isActive,
                      let previous = previousByID[display.id], previous.isActive else {
                    var pending = display
                    if pending.isActive { pending.method = nil }
                    return pending
                }
                return BrightnessDisplay(id: display.id, name: display.name,
                                         isBuiltIn: display.isBuiltIn,
                                         method: previous.method, isActive: true,
                                         brightness: previous.brightness,
                                         readable: previous.readable,
                                         canChooseDimming: previous.canChooseDimming,
                                         routeKind: previous.routeKind,
                                         writeOnlyVerdictCached: previous.writeOnlyVerdictCached,
                                         monitorLevel: previous.monitorLevel)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.running, generation == self.rebuildGeneration else { return }
                if self.displays != discovered { self.displays = discovered }
                if self.drawableDisplays != drawableIDs { self.drawableDisplays = drawableIDs }
            }
        }

        // DDC pass: walk the IORegistry once, score services against every
        // online external display (so system and inactive external displays
        // reserve their proxies), and read each matched DDC monitor.
        // Whatever ends up without a live DDC channel falls back to gamma
        // dimming, so every real display keeps a working slider.
        var softwareIndices = Set(ddcCandidates.map(\.builtIndex))
        var forcedSoftwareIDs = Set<CGDirectDisplayID>()
        var autoDegradedIDs = Set<CGDirectDisplayID>()
        var ambiguousDDCIDs = Set<CGDirectDisplayID>()
        var deferredHardwarePromotionIDs = Set<CGDirectDisplayID>()
        var softwarePathKeys: [CGDirectDisplayID: String] = [:]
        var unserved = Set<CGDirectDisplayID>()
        if !ddcCandidates.isEmpty, BrightnessBridge.ddcAvailable {
            let services = Self.externalServices()
            var pairs: [BrightnessSupport.DisplayServicePair] = []
            for (externalIndex, display) in externalDisplays.enumerated() {
                for service in services {
                    pairs.append(BrightnessSupport.DisplayServicePair(
                        displayIndex: externalIndex,
                        serviceOrdinal: service.identity.ordinal,
                        score: BrightnessSupport.matchScore(service: service.identity,
                                                            display: display.identity),
                        sameLocation: BrightnessSupport.sharesLocation(
                            service: service.identity, display: display.identity)))
                }
            }
            let match = BrightnessSupport.assignServices(pairs: pairs)
            for candidate in ddcCandidates {
                let id = built[candidate.builtIndex].id
                if let settled = match.matches[candidate.externalIndex] {
                    Self.log.log("ddc display \(id) matched service \(settled.serviceOrdinal) by \(String(describing: settled.basis), privacy: .public)")
                } else if match.ambiguousDisplayIndices.contains(candidate.externalIndex) {
                    ambiguousDDCIDs.insert(id)
                    if services.count < externalDisplays.count {
                        unserved.insert(id)
                    }
                } else {
                    unserved.insert(id)
                }
            }
            if !ambiguousDDCIDs.isEmpty {
                Self.log.log("ddc displays \(ambiguousDDCIDs.sorted().map(String.init).joined(separator: ","), privacy: .public) cannot be told apart; no service assigned, picture dimming instead")
            }
            // Path keys before the pass itself: the fingerprint fallback can
            // hand two identical monitors the same key, and a shared key must
            // not carry one monitor's choices onto both, so every per-key
            // decision below is limited to keys exactly one display owns.
            let pathKeys = ddcCandidates.reduce(into: [Int: String]()) { keys, candidate in
                guard let ordinal = match.matches[candidate.externalIndex]?.serviceOrdinal,
                      let matched = services.first(where: { $0.identity.ordinal == ordinal })
                else { return }
                let id = built[candidate.builtIndex].id
                let ioDisplayLocation = candidate.identity.ioDisplayLocation.flatMap {
                    $0.isEmpty ? nil : $0
                } ?? matched.identity.ioDisplayLocation
                keys[candidate.externalIndex] = BrightnessSupport.ddcPathKey(
                    displayFingerprint: Self.displayFingerprint(id),
                    ioDisplayLocation: ioDisplayLocation)
            }
            let unambiguousKeys = BrightnessSupport.unambiguousPathKeys(Array(pathKeys.values))
            let verdicts = writeOnlyDDCVerdicts()
            let nonApplyingVerdicts = nonApplyingDDCVerdicts()
            for candidate in ddcCandidates {
                guard let ordinal = match.matches[candidate.externalIndex]?.serviceOrdinal,
                      let matched = services.first(where: { $0.identity.ordinal == ordinal }) else {
                    continue
                }
                let id = built[candidate.builtIndex].id
                let pathKey = pathKeys[candidate.externalIndex]
                let keyIsUnambiguous = pathKey.map { unambiguousKeys.contains($0) } ?? false
                if let pathKey, keyIsUnambiguous, forcedSoftwarePaths().contains(pathKey) {
                    // Chosen by hand: leave the display in `softwareIndices`
                    // so it takes the gamma route below, and do not spend a
                    // probe on a channel whose answer was already rejected.
                    forcedSoftwareIDs.insert(id)
                    softwarePathKeys[id] = pathKey
                    // A profile is the exception: it carries a level for the
                    // monitor too, and only this pass holds its channel.
                    if let target = profileMonitorLevels.removeValue(forKey: pathKey) {
                        let maximum: UInt16?
                        switch ddcProbeLuminance(for: id, service: matched.service,
                                                 chip: matched.chipAddress,
                                                 classifyingChannel: true) {
                        case .replied(_, let ceiling):
                            maximum = BrightnessSupport.sanitizedMaximum(ceiling)
                        case .writeOnly: maximum = 100
                        case .dead: maximum = nil
                        }
                        if let maximum {
                            writeProfileMonitorLevel(target, to: id, key: pathKey,
                                                     service: matched.service,
                                                     chip: matched.chipAddress, maximum: maximum)
                        }
                    }
                    continue
                }
                // A channel that answers reads and never applies its writes
                // was handed to picture dimming by its own confirmations. The
                // verdict expires and the probe below proves the channel
                // again once it does.
                let nonApplying = !BrightnessSupport.shouldProbeDDC(
                    pathKey: pathKey,
                    verdictAge: BrightnessSupport.verdictAge(
                        for: pathKey, unambiguousKeys: unambiguousKeys,
                        verdicts: nonApplyingVerdicts),
                    ttl: BrightnessSupport.nonApplyingVerdictTTL)
                if nonApplying {
                    autoDegradedIDs.insert(id)
                    // The key is necessarily owned here: a shared fallback
                    // key reads no verdict at all, so it never gets this far.
                    if let pathKey { softwarePathKeys[id] = pathKey }
                    Self.log.log("ddc display \(id): channel still not applying writes; keeping picture dimming")
                    continue
                }
                let rememberedWriteOnly = !BrightnessSupport.shouldProbeDDC(
                    pathKey: pathKey,
                    verdictAge: BrightnessSupport.verdictAge(
                        for: pathKey, unambiguousKeys: unambiguousKeys, verdicts: verdicts))
                let probe: DDCProbe
                if rememberedWriteOnly {
                    probe = .writeOnly
                    Self.log.log("ddc cached display \(id): writeOnly")
                } else {
                    probe = ddcProbeLuminance(for: id, service: matched.service,
                                              chip: matched.chipAddress,
                                              classifyingChannel: true)
                    Self.log.log("ddc probe display \(id): \(String(describing: probe), privacy: .public)")
                }
                stateLock.lock()
                let previouslySoftware = routes[id]?.method == .software
                let pendingValue = pendingLevels[id]?.value
                stateLock.unlock()
                if probe != .dead,
                   BrightnessSupport.keepsSoftwareDimOnDiscovery(
                       previouslySoftware: previouslySoftware,
                       dimmed: dimmedDisplays.contains(id),
                       pending: pendingValue) {
                    if case .replied = probe {
                        forgetWriteOnlyDDCPath(pathKey)
                        forgetNonApplyingDDCPath(pathKey)
                    } else if case .writeOnly = probe, !rememberedWriteOnly {
                        rememberWriteOnlyDDCPath(keyIsUnambiguous ? pathKey : nil)
                    }
                    if keyIsUnambiguous, let pathKey {
                        softwarePathKeys[id] = pathKey
                    }
                    deferredHardwarePromotionIDs.insert(id)
                    Self.log.log("ddc display \(id): keeping active software dimming during discovery")
                    continue
                }
                switch probe {
                case .replied(let current, let maximum):
                    forgetWriteOnlyDDCPath(pathKey)
                    forgetNonApplyingDDCPath(pathKey)
                    let ceiling = BrightnessSupport.sanitizedMaximum(maximum)
                    let level = BrightnessSupport.normalized(current: current, maximum: ceiling)
                    let levelKey = keyIsUnambiguous ? pathKey : nil
                    built[candidate.builtIndex] = BrightnessDisplay(
                        id: id, name: built[candidate.builtIndex].name, isBuiltIn: false,
                        method: .ddc, isActive: true, brightness: level,
                        readable: true, canChooseDimming: keyIsUnambiguous,
                        routeKind: .ddcReadable)
                    newRoutes[id] = Route(method: .ddc, service: matched.service,
                                          chipAddress: matched.chipAddress,
                                          maximum: ceiling, ddcReadable: true,
                                          ddcPathKey: pathKey, levelKey: levelKey)
                    stateLock.lock()
                    levelKnownAt[id] = Date()
                    // A level still waiting to be written is newer than the read.
                    if let levelKey, pendingLevels[id] == nil {
                        savedLevels[levelKey, default: .init()].monitor = level
                    }
                    stateLock.unlock()
                    softwareIndices.remove(candidate.builtIndex)
                case .writeOnly:
                    // A shared fallback key must not carry the verdict either:
                    // the twin staying online would inherit it once the pair
                    // splits up, so only an owned key is stamped.
                    // Only a verdict this rebuild's probe just won is stamped:
                    // re-stamping one served from the cache would renew its
                    // date, and the TTL would never elapse.
                    if !rememberedWriteOnly {
                        rememberWriteOnlyDDCPath(keyIsUnambiguous ? pathKey : nil)
                    }
                    // Reads fail on some monitors whose writes still work:
                    // keep the slider, seeded from the last level the monitor
                    // was known to have.
                    let levelKey = keyIsUnambiguous ? pathKey : nil
                    stateLock.lock()
                    let seed = levelKey.flatMap { savedLevels[$0]?.monitor }
                        ?? rememberedLevel(for: id) ?? 0.5
                    stateLock.unlock()
                    built[candidate.builtIndex] = BrightnessDisplay(
                        id: id, name: built[candidate.builtIndex].name, isBuiltIn: false,
                        method: .ddc, isActive: true, brightness: seed,
                        readable: false, canChooseDimming: keyIsUnambiguous,
                        routeKind: .ddcWriteOnly, writeOnlyVerdictCached: rememberedWriteOnly)
                    newRoutes[id] = Route(method: .ddc, service: matched.service,
                                          chipAddress: matched.chipAddress,
                                          maximum: 100, ddcPathKey: pathKey,
                                          levelKey: levelKey)
                    softwareIndices.remove(candidate.builtIndex)
                case .dead:
                    forgetWriteOnlyDDCPath(pathKey)
                    // The channel rejects every write (typically an HDMI
                    // conversion in the path): dim in the video pipeline
                    // instead, which works on any connection.
                    break
                }
                if let pathKey, keyIsUnambiguous, let route = newRoutes[id],
                   let target = profileMonitorLevels.removeValue(forKey: pathKey),
                   writeProfileMonitorLevel(target, to: id, key: pathKey,
                                            service: matched.service,
                                            chip: matched.chipAddress, maximum: route.maximum) {
                    built[candidate.builtIndex].brightness = target
                }
            }
        }

        // Software route for everything left over: capture the display's
        // clean gamma curve and put back a dim this app applied itself
        // (reconfigurations and wake reset gamma behind our back).
        // A display that drops off for a moment, which is what a hub
        // renegotiating or a cable settling looks like, comes back needing
        // the same untouched curve it had before. Forgetting it here is what
        // would force a fresh reading from a screen that is still dimmed, so
        // curves are kept across the gap and only trimmed once far more have
        // piled up than any desk has monitors.
        if gammaBaselines.count > Self.rememberedGammaBaselines {
            gammaBaselines = gammaBaselines.filter { seenTopology.contains($0.key) }
        }
        for index in softwareIndices.sorted() {
            let id = built[index].id
            // Extra dimming has a picture level of its own to come back to;
            // the automatic routes only ever put back a dim from this session.
            let levelKey = forcedSoftwareIDs.contains(id) ? softwarePathKeys[id] : nil
            stateLock.lock()
            let saved = levelKey.flatMap { savedLevels[$0] }
            // Discovery can publish the display before DDC supplies its connection key.
            let reconnecting = !previousTopology.contains(id)
                || (levelKey != nil && routes[id]?.levelKey != levelKey)
            var value = levelKey != nil
                ? saved?.picture ?? 1
                : BrightnessSupport.softwareDimToRestore(
                    remembered: rememberedLevel(for: id),
                    appliedByApp: dimmedDisplays.contains(id))
            stateLock.unlock()
            captureGammaBaselineIfNeeded(id)
            guard gammaBaselines[id] != nil else { continue }
            // A display that was not here a moment ago may have been
            // replugged precisely to recover a black picture, so the saved
            // dim returns floored to a visible level. Extra dimming was asked
            // for, so it keeps the lower floor its own switch uses.
            if reconnecting {
                let floored = levelKey != nil
                    ? max(value, BrightnessSupport.reconnectedPictureFloor)
                    : BrightnessSupport.reconnectedDimLevel(value)
                if floored != value {
                    Self.log.log("display \(id) returned dimmed to \(value); raising to \(floored)")
                    value = floored
                    if let levelKey {
                        stateLock.lock()
                        savedLevels[levelKey]?.picture = floored
                        stateLock.unlock()
                    }
                }
            }
            built[index] = BrightnessDisplay(
                id: id, name: built[index].name, isBuiltIn: false,
                method: .software, isActive: true, brightness: value, readable: true,
                canChooseDimming: softwarePathKeys[id] != nil,
                routeKind: autoDegradedIDs.contains(id) ? .softwareAuto
                    : ambiguousDDCIDs.contains(id) ? .softwareAmbiguous : .software,
                monitorLevel: saved?.monitor)
            newRoutes[id] = Route(method: .software, service: nil, maximum: 100,
                                  ddcPathKey: softwarePathKeys[id], levelKey: levelKey,
                                  deferredHardwarePromotion: deferredHardwarePromotionIDs.contains(id))
            if value < 0.999 || dimmedDisplays.contains(id) {
                _ = applySoftwareDim(id, value: value)
            }
        }
        // A DDC or system route owns the picture again. A gamma curve left
        // from an earlier software route would otherwise keep it dark.
        for id in Array(dimmedDisplays) where newRoutes[id]?.method != .software {
            _ = applySoftwareDim(id, value: 1)
        }
        var resolved: [BrightnessDisplay] = []
        var supportsBrightnessOSD = false
        var retryDelay: TimeInterval?
        let stale: Bool
        stateLock.lock()
        stale = generation != rebuildGeneration
        if !stale {
            resolved = built.compactMap { display -> BrightnessDisplay? in
                if !display.isActive || newRoutes[display.id] != nil { return display }
                // Even without a brightness route, an active physical display is
                // useful in the generalized Displays surface when it can be
                // switched on or off.
                guard DisplayConfigurationBridge.configureEnabled != nil else { return nil }
                var display = display
                display.method = nil
                display.routeKind = .none
                return display
            }
            for index in resolved.indices {
                let id = resolved[index].id
                resolved[index].brightness = BrightnessSupport.brightnessAfterRebuild(
                    probed: resolved[index].brightness,
                    pending: pendingLevels[id].flatMap { $0.fromProfile ? nil : $0.value })
            }
            supportsBrightnessOSD = resolved.contains { display in
                guard display.isActive, newRoutes[display.id] != nil else { return false }
                switch display.method {
                case .system:
                    return BrightnessBridge.setBrightness != nil
                case .ddc, .software:
                    return true
                case nil:
                    return false
                }
            }
            routes = newRoutes
            recordDiscoveredTopology(online: seenTopology, active: activeTopology,
                                     fingerprints: fingerprints)
            rebuildingTopology = nil
            serviceDiscoveryRetries.retain(seenTopology)
            for id in seenTopology where !unserved.contains(id) {
                serviceDiscoveryRetries.found(id)
            }
            let now = Date()
            retryDelay = unserved.compactMap { id in
                serviceDiscoveryRetries.missing(id, now: now)
            }.min()
            for display in resolved where display.method != nil {
                lastApplied[display.id] = RememberedLevel(
                    value: display.brightness,
                    fingerprint: Self.displayFingerprint(display.id))
            }
        }
        stateLock.unlock()
        guard !stale else { return }
        // A level whose monitor did not answer this pass is dropped: it must
        // not land on its own whenever the monitor comes back.
        profileMonitorLevels = [:]
        if !unserved.isEmpty {
            Self.log.log("ddc displays \(unserved.sorted().map(String.init).joined(separator: ","), privacy: .public) have no service yet; retry delay \(retryDelay.map { String($0) } ?? "exhausted", privacy: .public)")
        }
        for display in resolved where display.isActive {
            let route = display.method.map { String(describing: $0) } ?? "none"
            Self.log.log("display \(display.id) [\(Self.displayFingerprint(display.id), privacy: .public)] route \(route, privacy: .public) level \(display.brightness)")
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.running, generation == self.rebuildGeneration else { return }
            if self.displays != resolved { self.displays = resolved }
            if self.extraDimmingPreferred != forcedSoftwareIDs {
                self.extraDimmingPreferred = forcedSoftwareIDs
            }
            if !self.dimmingSwitches.isEmpty {
                self.dimmingSwitches = self.dimmingSwitches.filter { $0.value > generation }
            }
            if self.dimmingSwitches.isEmpty, let queued = self.queuedProfile {
                self.apply(queued)
            } else {
                self.settleProfile()
            }
            self.scheduleLevelSave()
            if self.drawableDisplays != drawableIDs { self.drawableDisplays = drawableIDs }
            if self.brightnessOSDSupported != supportsBrightnessOSD {
                self.brightnessOSDSupported = supportsBrightnessOSD
            }
            if self.isRefreshing { self.isRefreshing = false }
            if let retryDelay, retryDelay.isFinite {
                self.scheduleDDCRetry(after: retryDelay, generation: generation)
            }
            self.refreshKeyboardLight()
            self.syncKeyTap()
        }
    }

    // MARK: - Writes (work queue)

    private func drainPendingLevels() {
        while true {
            stateLock.lock()
            guard let (id, pending) = pendingLevels.first else {
                drainScheduled = false
                stateLock.unlock()
                return
            }
            pendingLevels.removeValue(forKey: id)
            let value = pending.value
            let osdLevel = pending.showOSD ? value : nil
            let route = routes[id]
            let writeGeneration = rebuildGeneration
            if route?.method == .system { systemWritesInFlight.insert(id) }
            stateLock.unlock()
            guard let route else { continue }
            var writeSucceeded = false
            switch route.method {
            case .system:
                writeSucceeded = Self.writeSystemBrightness(value, to: id, smooth: pending.smooth)
            case .ddc:
                guard let service = route.service else { continue }
                let deviceValue = BrightnessSupport.deviceValue(for: value,
                                                                maximum: route.maximum)
                writeSucceeded = writeDDCLuminance(deviceValue, to: id,
                                                   route: route, service: service)
            case .software:
                writeSucceeded = applySoftwareDim(id, value: value)
                if writeSucceeded && BrightnessSupport.shouldPromoteDeferredHardwareRoute(
                    deferredHardwarePromotion: route.deferredHardwarePromotion,
                    appliedValue: value,
                    stillDimmed: dimmedDisplays.contains(id)
                ) {
                    stateLock.lock()
                    if routes[id]?.method == .software {
                        routes[id]?.deferredHardwarePromotion = false
                    }
                    stateLock.unlock()
                    DispatchQueue.main.async { [weak self] in
                        self?.refresh(force: true)
                    }
                }
            }
            Self.log.log("wrote display \(id) route \(String(describing: route.method), privacy: .public) level \(value) ok \(writeSucceeded)")
            if route.method == .ddc, writeSucceeded, route.ddcReadable,
               CGDisplayIsAsleep(id) == 0 {
                if pending.fromProfile {
                    let expected = BrightnessSupport.deviceValue(for: value, maximum: route.maximum)
                    pendingDDCConfirmations[id] = (route.ddcPathKey, expected)
                    writeSucceeded = runDDCConfirmation(for: id)
                } else {
                    scheduleDDCConfirmation(for: id, route: route, sliderValue: value)
                }
            }
            if pending.fromProfile, writeSucceeded {
                stateLock.lock()
                let current = writeGeneration == rebuildGeneration && pendingLevels[id] == nil
                if current { rememberBrightness(value, for: id) }
                stateLock.unlock()
                if current {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.running, writeGeneration == self.rebuildGeneration,
                              let index = self.displays.firstIndex(where: { $0.id == id }) else { return }
                        self.displays[index].brightness = value
                        self.scheduleLevelSave()
                    }
                }
            }
            if route.method == .ddc, !writeSucceeded, route.ddcReadable == false,
               let pathKey = route.ddcPathKey,
               !forcedSoftwarePaths().contains(pathKey) {
                stateLock.lock()
                let stillDDC = routes[id]?.method == .ddc && routes[id]?.ddcPathKey == pathKey
                stateLock.unlock()
                if stillDDC {
                    forgetWriteOnlyDDCPath(pathKey)
                    DispatchQueue.main.async { [weak self] in
                        self?.refresh(force: true)
                    }
                }
            }
            if route.method == .system {
                stateLock.lock()
                if pendingLevels[id] == nil { systemWritesInFlight.remove(id) }
                stateLock.unlock()
            }
            if writeSucceeded, let osdLevel {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.running,
                          UserDefaults.standard.bool(forKey: DefaultsKey.brightnessOSDEnabled) else { return }
                    self.stateLock.lock()
                    let current = self.rebuildGeneration
                    let latestWrite = self.writeSequence
                    self.stateLock.unlock()
                    guard current == writeGeneration,
                          latestWrite == pending.sequence else { return }
                    BrightnessOSD.show(displayID: id,
                                       brightness: osdLevel)
                }
            }
        }
    }

    // MARK: - Post-write confirmation (work queue)

    /// Queues the single confirming read a display is owed after a DDC write
    /// it accepted on a readable route. One read per display, not one per
    /// write: a drag folds into it, and the read compares against the newest
    /// written value when it runs. Write-only routes have nothing to read.
    private func scheduleDDCConfirmation(for id: CGDirectDisplayID,
                                         route: Route,
                                         sliderValue: Double) {
        let expected = BrightnessSupport.deviceValue(for: sliderValue, maximum: route.maximum)
        let newlyQueued = pendingDDCConfirmations[id] == nil
        pendingDDCConfirmations[id] = (route.ddcPathKey, expected)
        guard newlyQueued else { return }
        workQueue.async { [weak self] in
            self?.runDDCConfirmation(for: id)
        }
    }

    /// Reads the luminance back after a write and judges the channel: a
    /// readable monitor that keeps answering values other than the ones
    /// written accepts its commands without applying them, and enough
    /// consecutive divergences hand the display to picture dimming
    /// automatically.
    @discardableResult
    private func runDDCConfirmation(for id: CGDirectDisplayID) -> Bool {
        guard let pending = pendingDDCConfirmations.removeValue(forKey: id) else { return false }
        stateLock.lock()
        let route = routes[id]
        stateLock.unlock()
        guard let route, route.method == .ddc, route.ddcReadable,
              let service = route.service, route.ddcPathKey == pending.pathKey,
              !(route.ddcPathKey.map { forcedSoftwarePaths().contains($0) } ?? false),
              CGDisplayIsAsleep(id) == 0 else { return false }
        let confirmingRead: BrightnessSupport.ConfirmingRead
        switch ddcProbeLuminance(for: id, service: service, chip: route.chipAddress) {
        case .replied(let current, _): confirmingRead = .replied(current: current)
        case .writeOnly, .dead: confirmingRead = .failed
        }
        let previous = nonApplyingDivergenceStreaks[id].map { streak -> Int in
            streak.pathKey == pending.pathKey ? streak.count : 0
        } ?? 0
        let decision = BrightnessSupport.readbackVerdict(
            writeAccepted: true, confirmingRead: confirmingRead,
            written: pending.expected, consecutiveDivergences: previous)
        switch decision.verdict {
        case .confirmed:
            nonApplyingDivergenceStreaks.removeValue(forKey: id)
            if case .replied(let current) = confirmingRead {
                Self.log.log("ddc readback confirmed display \(id): read \(current) of written \(pending.expected)")
            }
        case .diverged:
            nonApplyingDivergenceStreaks[id] = (pending.pathKey, decision.divergences)
            if case .replied(let current) = confirmingRead {
                Self.log.log("ddc readback diverged display \(id): read \(current) vs written \(pending.expected) (\(decision.divergences) of \(BrightnessSupport.nonApplyingDivergenceThreshold))")
            }
        case .nonApplying:
            nonApplyingDivergenceStreaks.removeValue(forKey: id)
            stateLock.lock()
            let onlinePathKeys = routes.values.map(\.ddcPathKey)
            stateLock.unlock()
            // Same rule as the write-only verdict store: a fallback key two
            // identical monitors share carries no verdict, or the twin
            // staying online inherits this one's bad channel.
            let unambiguous = BrightnessSupport.unambiguousPathKeys(onlinePathKeys)
            if let key = route.ddcPathKey, unambiguous.contains(key) {
                rememberNonApplyingDDCPath(key)
            }
            Self.log.log("ddc channel for display \(id) accepts writes without applying them; degrading to picture dimming")
            DispatchQueue.main.async { [weak self] in
                self?.refresh(force: true)
            }
        case .inconclusive:
            Self.log.log("ddc readback for display \(id) settled nothing: no reply")
        }
        return decision.verdict == .confirmed
    }

    /// A key step reaches a system display the way the system's own keys do:
    /// the level moves at once and the backlight eases after it, instead of
    /// jumping. The easing call takes a change, measured from
    /// the level the system reports, which is already the end of any ramp
    /// still running. A display that is asleep, refuses the change or does
    /// not land on the level gets the level directly.
    private static func writeSystemBrightness(_ value: Double, to id: CGDirectDisplayID,
                                              smooth: Bool) -> Bool {
        var current: Float = -1
        if smooth, CGDisplayIsAsleep(id) == 0,
           let ease = BrightnessBridge.setBrightnessSmooth, let read = BrightnessBridge.getBrightness,
           read(id, &current) == 0,
           let change = BrightnessSupport.easedBrightnessChange(to: value, from: current),
           ease(id, change) == 0, read(id, &current) == 0,
           BrightnessSupport.easedBrightnessLanded(on: value, reported: current) {
            return true
        }
        return BrightnessBridge.setBrightness?(id, Float(value)) == 0
    }

    // MARK: - Software dimming (work queue)

    /// Remembers the display's untouched curve, once. While a dim is applied
    /// the live table is a scaled copy of it, and after a reconnection there
    /// is no way to tell a scaled copy from the real thing.
    private func captureGammaBaselineIfNeeded(_ id: CGDirectDisplayID) {
        let fingerprint = Self.displayFingerprint(id)
        // A curve is only read while the screen is still showing its own. Once
        // a dim is applied the live curve is a scaled copy, and reading that
        // back would take the dim as the new normal and darken the screen
        // again on every reconnection until it is black. A display this app is
        // not dimming is read again, so a colour profile the user changes, or
        // a warm evening tint, becomes what everything else scales from.
        if gammaBaselines[id]?.fingerprint == fingerprint, dimmedDisplays.contains(id) { return }
        let capacity = 256
        var red = [CGGammaValue](repeating: 0, count: capacity)
        var green = [CGGammaValue](repeating: 0, count: capacity)
        var blue = [CGGammaValue](repeating: 0, count: capacity)
        var sampleCount: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, UInt32(capacity), &red, &green, &blue,
                                          &sampleCount) == .success,
              sampleCount > 0 else { return }
        let count = Int(min(sampleCount, UInt32(capacity)))
        gammaBaselines[id] = GammaTable(red: Array(red.prefix(count)),
                                        green: Array(green.prefix(count)),
                                        blue: Array(blue.prefix(count)),
                                        count: UInt32(count),
                                        fingerprint: fingerprint)
        Self.log.log("captured gamma baseline for display \(id) [\(fingerprint, privacy: .public)], peak \(red[count - 1])")
    }

    @discardableResult
    private func applySoftwareDim(_ id: CGDirectDisplayID, value: Double) -> Bool {
        guard let baseline = gammaBaselines[id],
              baseline.fingerprint == Self.displayFingerprint(id) else { return false }
        if value >= 0.999 {
            let restored = CGSetDisplayTransferByTable(id, baseline.count, baseline.red,
                                                       baseline.green, baseline.blue) == .success
            if restored { dimmedDisplays.remove(id) }
            return restored
        }
        let factor = BrightnessSupport.softwareDimFactor(for: value)
        let red = BrightnessSupport.scaledGammaTable(baseline.red, factor: factor)
        let green = BrightnessSupport.scaledGammaTable(baseline.green, factor: factor)
        let blue = BrightnessSupport.scaledGammaTable(baseline.blue, factor: factor)
        let applied = CGSetDisplayTransferByTable(id, baseline.count, red, green, blue) == .success
        if applied { dimmedDisplays.insert(id) }
        return applied
    }

    // MARK: - DDC transactions (work queue)

    /// Holds the standard's 50ms gap between whole commands to one display.
    /// The pauses inside a command are not enough on their own: without this
    /// gap a slider drag chains commands at the write pause, and monitors
    /// exist that answer a stream that fast by dropping their signal until
    /// they are power cycled.
    private func paceDDCCommand(for id: CGDirectDisplayID) {
        let now = DispatchTime.now().uptimeNanoseconds / 1_000
        let delay = BrightnessSupport.ddcCommandDelay(
            nowMicroseconds: now,
            lastCommandEndMicroseconds: ddcCommandEnds[id])
        if delay > 0 { usleep(delay) }
    }

    private func recordDDCCommandEnd(for id: CGDirectDisplayID) {
        ddcCommandEnds[id] = DispatchTime.now().uptimeNanoseconds / 1_000
    }

    private func writeDDCLuminance(_ value: UInt16,
                                   to id: CGDirectDisplayID,
                                   route: Route,
                                   service: CFTypeRef) -> Bool {
        let packet = BrightnessSupport.writePacket(
            code: BrightnessSupport.luminanceCode,
            value: value)
        return ddcSend(to: id, service: service, chip: route.chipAddress, packet: packet) {
            self.stateLock.lock()
            let stillDDC = self.routes[id]?.method == .ddc
                && self.routes[id]?.ddcPathKey == route.ddcPathKey
            self.stateLock.unlock()
            guard stillDDC else { return false }
            if let path = route.ddcPathKey, self.forcedSoftwarePaths().contains(path) {
                return false
            }
            return true
        }
    }

    private func ddcSend(to id: CGDirectDisplayID,
                         service: CFTypeRef,
                         chip: UInt32 = BrightnessSupport.chipAddress,
                         packet: [UInt8],
                         whileCurrent: () -> Bool = { true }) -> Bool {
        guard whileCurrent() else { return false }
        if let override = Self.ddcSendOverride { return override(id, packet) }
        guard let write = BrightnessBridge.writeI2C else { return false }
        paceDDCCommand(for: id)
        defer { recordDDCCommandEnd(for: id) }
        var bytes = packet
        var success = false
        for attempt in 0...BrightnessSupport.retryAttempts {
            for _ in 0..<BrightnessSupport.writeCycles {
                guard whileCurrent() else { return false }
                usleep(BrightnessSupport.writePauseMicroseconds)
                guard whileCurrent() else { return false }
                let accepted = write(service, chip,
                                     BrightnessSupport.dataAddress,
                                     &bytes, UInt32(bytes.count)) == KERN_SUCCESS
                success = accepted || success
            }
            if success { return true }
            if attempt < BrightnessSupport.retryAttempts {
                usleep(BrightnessSupport.retryPauseMicroseconds)
            }
        }
        return success
    }

    private enum DDCProbe: Equatable {
        case replied(current: UInt16, maximum: UInt16)
        case writeOnly
        case dead
    }

    private func forcedSoftwarePaths() -> Set<String> {
        Set(UserDefaults.standard.stringArray(
            forKey: DefaultsKey.brightnessForcedSoftwarePaths
        ) ?? [])
    }

    /// Turns extra dimming on or off for one display. While it is on the
    /// monitor keeps the backlight level it had and the slider scales the
    /// picture; turning it off gives the picture back and returns the slider
    /// to the monitor's own level. Each side keeps its own saved level, so
    /// switching never costs the other one.
    ///
    /// The switch lands on the work queue behind any write already queued: a
    /// drag released right before the click still reaches the monitor. The
    /// slider is held until the rebuild publishes the new route, because a
    /// value chosen for one side means nothing on the other.
    ///
    /// A profile also passes the levels to land on. The monitor's is written
    /// by the rebuild this queues, which is the one place that holds the
    /// channel in both directions of the switch.
    func setExtraDimming(_ enabled: Bool, for id: CGDirectDisplayID,
                         monitor: Double? = nil, picture: Double? = nil) {
        stateLock.lock()
        let levelKey = routes[id]?.levelKey
        stateLock.unlock()
        guard running, let levelKey, dimmingSwitches[id] == nil else { return }
        dimmingSwitches[id] = .max
        ddcPendingSteps.removeValue(forKey: id)
        workQueue.async { [weak self] in
            guard let self else { return }
            // The scaled curve belongs to this app. It goes back before the
            // rebuild, so the probe reads a display showing its own picture.
            if !enabled { self.applySoftwareDim(id, value: 1) }
            self.stateLock.lock()
            self.lastApplied[id] = nil
            self.levelKnownAt[id] = nil
            if let picture { self.savedLevels[levelKey, default: .init()].picture = picture }
            if enabled, let picture = self.savedLevels[levelKey]?.picture {
                self.savedLevels[levelKey]?.picture = BrightnessSupport.restoredPictureLevel(picture)
            }
            self.stateLock.unlock()
            self.profileMonitorLevels[levelKey] = monitor
            let defaults = UserDefaults.standard
            let stored = defaults.stringArray(forKey: DefaultsKey.brightnessForcedSoftwarePaths) ?? []
            let updated = BrightnessSupport.updatedWriteOnlyDDCPaths(
                stored, path: levelKey, isWriteOnly: enabled)
            if updated != stored {
                defaults.set(updated, forKey: DefaultsKey.brightnessForcedSoftwarePaths)
            }
            // Turning the choice back off has to let the channel be probed
            // again rather than reuse an older write-only verdict.
            self.forgetWriteOnlyDDCPath(levelKey)
            Self.log.log("display \(id) extra dimming \(enabled)")
            DispatchQueue.main.async { [weak self] in
                guard let self, self.running else { return }
                self.refresh(force: true)
                self.stateLock.lock()
                let generation = self.rebuildGeneration
                self.stateLock.unlock()
                self.dimmingSwitches[id] = generation
            }
        }
    }

    // MARK: - Profiles

    /// Writes a profile's level to the monitor from inside a rebuild (work
    /// queue), before the new routes are published.
    @discardableResult
    private func writeProfileMonitorLevel(_ level: Double, to id: CGDirectDisplayID, key: String,
                                          service: CFTypeRef, chip: UInt32, maximum: UInt16) -> Bool {
        let packet = BrightnessSupport.writePacket(
            code: BrightnessSupport.luminanceCode,
            value: BrightnessSupport.deviceValue(for: level, maximum: maximum))
        let written = ddcSend(to: id, service: service, chip: chip, packet: packet)
        if written {
            stateLock.lock()
            savedLevels[key, default: .init()].monitor = level
            levelKnownAt[id] = Date()
            stateLock.unlock()
        }
        Self.log.log("display \(id) profile monitor level \(level) ok \(written)")
        return written
    }

    /// How each adjustable display is named in a profile. The physical
    /// monitor alone is enough, so a profile survives a change of port; two
    /// identical monitors, or one that does not identify itself, go by their
    /// connection, and are left out when even that is shared. Main thread only.
    private func profileKeys(for profile: DisplayProfile? = nil) -> [CGDirectDisplayID: String] {
        let ids = displays.filter { $0.isActive && $0.method != nil }.map(\.id)
        let fingerprints = Dictionary(uniqueKeysWithValues: ids.compactMap { id in
            Self.restorationDisplayFingerprint(id).map { (id, $0) }
        })
        stateLock.lock()
        let paths = routes.compactMapValues(\.levelKey)
        stateLock.unlock()
        return ids.reduce(into: [:]) { keys, id in
            let fingerprint = fingerprints[id]
            let isUnique = fingerprint != nil
                && fingerprints.values.filter { $0 == fingerprint }.count == 1
            // A generic serial does not become unique when its twin is unplugged.
            let path = paths[id]
            if let path, profile?.displays[path] != nil || CGDisplaySerialNumber(id) == 0 {
                keys[id] = path
            } else {
                keys[id] = isUnique ? fingerprint : path
            }
        }
    }

    /// What every adjustable display shows now, ready to be saved.
    func currentProfileLevels(for profile: DisplayProfile? = nil) -> [String: DisplayProfile.Level] {
        let keys = profileKeys(for: profile)
        stateLock.lock()
        defer { stateLock.unlock() }
        return displays.reduce(into: [:]) { levels, display in
            guard let key = keys[display.id] else { return }
            let saved = routes[display.id]?.levelKey.flatMap { savedLevels[$0] }
            levels[key] = DisplayProfileSupport.level(
                of: display, extraDimming: extraDimmingPreferred.contains(display.id), saved: saved)
        }
    }

    /// Takes each display in the profile to its saved level. Displays that
    /// are away, off or not in the profile are left as they are.
    func apply(_ profile: DisplayProfile) {
        guard running else { return }
        guard dimmingSwitches.isEmpty else {
            queuedProfile = profile
            applyingProfileSlot = profile.slot
            return
        }
        queuedProfile = nil
        applyingProfileSlot = nil
        let keys = profileKeys(for: profile)
        for display in displays where !pendingDisplayIDs.contains(display.id) {
            guard let key = keys[display.id], let target = profile.displays[key] else { continue }
            let extra = extraDimmingPreferred.contains(display.id)
            if display.method == .ddc, !target.extraDimming, let picture = target.picture {
                stateLock.lock()
                if let path = routes[display.id]?.levelKey {
                    savedLevels[path, default: .init()].picture = BrightnessSupport.restoredPictureLevel(picture)
                }
                stateLock.unlock()
                scheduleLevelSave()
            }
            guard let step = DisplayProfileSupport.step(
                to: target, from: display, extraDimming: extra) else { continue }
            switch step {
            case .level(let level):
                setBrightness(level, for: display.id, fromProfile: true)
            case .extraDimming(let enabled, let monitor, let picture):
                setExtraDimming(enabled, for: display.id, monitor: monitor, picture: picture)
            }
        }
        // Only now: the levels above go through the same door that stays
        // shut to everyone else until they land.
        applyingProfileSlot = profile.slot
        settleProfile()
    }

    /// Frees the controls once the profile's last write is done. Extra
    /// dimming ends in a rebuild, which calls this again when it publishes.
    private func settleProfile() {
        guard applyingProfileSlot != nil, dimmingSwitches.isEmpty else { return }
        profileRun += 1
        let run = profileRun
        workQueue.async { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.profileRun == run, self.dimmingSwitches.isEmpty else { return }
                self.applyingProfileSlot = nil
            }
        }
    }

    /// Whether every connected display the profile names already shows its
    /// saved level.
    func isShowing(_ profile: DisplayProfile) -> Bool {
        let connected = profileKeys(for: profile).values.filter { profile.displays[$0] != nil }
        let current = currentProfileLevels(for: profile)
        return !connected.isEmpty && connected.allSatisfy { key in
            guard let target = profile.displays[key], let level = current[key] else { return false }
            return DisplayProfileSupport.matches(target, level)
        }
    }

    // MARK: - Saved levels

    /// Folds a drag into one write to the preferences, half a second after
    /// the last change. Main thread only.
    private func scheduleLevelSave() {
        levelSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveLevels() }
        levelSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func saveLevels() {
        levelSaveWork?.cancel()
        levelSaveWork = nil
        stateLock.lock()
        let levels = savedLevels
        stateLock.unlock()
        let defaults = UserDefaults.standard
        guard levels != BrightnessSupport.displayLevels(
            from: defaults.dictionary(forKey: DefaultsKey.brightnessDisplayLevels)) else { return }
        defaults.set(BrightnessSupport.storedDisplayLevels(levels),
                     forKey: DefaultsKey.brightnessDisplayLevels)
    }

    /// Write-only verdicts with the date each was recorded, one entry per
    /// path key. The undated list the older schema left behind stays on disk,
    /// untouched and unwritten: a path that exists only there has no age,
    /// reads as already expired, and is probed again on the first rebuild,
    /// which is what the field report needs.
    private func writeOnlyDDCVerdicts() -> [String: Date] {
        BrightnessSupport.writeOnlyVerdictDates(
            UserDefaults.standard.dictionary(forKey: DefaultsKey.brightnessDDCWriteOnlyVerdicts))
    }

    private func rememberWriteOnlyDDCPath(_ path: String?) {
        guard let path else { return }
        let defaults = UserDefaults.standard
        let stored = writeOnlyDDCVerdicts()
        let updated = BrightnessSupport.updatedWriteOnlyDDCVerdicts(
            stored, path: path, now: Date(), isWriteOnly: true)
        if updated != stored {
            defaults.set(updated, forKey: DefaultsKey.brightnessDDCWriteOnlyVerdicts)
        }
    }

    private func forgetWriteOnlyDDCPath(_ path: String?) {
        guard let path else { return }
        let defaults = UserDefaults.standard
        let stored = writeOnlyDDCVerdicts()
        let updated = BrightnessSupport.updatedWriteOnlyDDCVerdicts(
            stored, path: path, now: Date(), isWriteOnly: false)
        if updated != stored {
            defaults.set(updated, forKey: DefaultsKey.brightnessDDCWriteOnlyVerdicts)
        }
    }

    /// Non-applying verdicts with the date each was recorded, one entry per
    /// path key, in the same dated format as the write-only store: a channel
    /// that answers reads and accepts writes without applying them. This is
    /// a verdict about the channel, never a person's dimming choice, so it
    /// lives in its own store and stays out of the user's extra dimming
    /// preference.
    private static let nonApplyingVerdictsKey = "brightnessDDCNonApplyingVerdicts"

    private func nonApplyingDDCVerdicts() -> [String: Date] {
        BrightnessSupport.writeOnlyVerdictDates(
            UserDefaults.standard.dictionary(forKey: Self.nonApplyingVerdictsKey))
    }

    private func rememberNonApplyingDDCPath(_ path: String?) {
        guard let path else { return }
        let defaults = UserDefaults.standard
        let stored = nonApplyingDDCVerdicts()
        let updated = BrightnessSupport.updatedWriteOnlyDDCVerdicts(
            stored, path: path, now: Date(), isWriteOnly: true)
        if updated != stored {
            defaults.set(updated, forKey: Self.nonApplyingVerdictsKey)
        }
    }

    private func forgetNonApplyingDDCPath(_ path: String?) {
        guard let path else { return }
        let defaults = UserDefaults.standard
        let stored = nonApplyingDDCVerdicts()
        let updated = BrightnessSupport.updatedWriteOnlyDDCVerdicts(
            stored, path: path, now: Date(), isWriteOnly: false)
        if updated != stored {
            defaults.set(updated, forKey: Self.nonApplyingVerdictsKey)
        }
    }

    /// Drops the cached write-only and non-applying verdicts for one
    /// display's connection and classifies the channel again right away.
    /// The verdicts also expire on their own, but a person watching a dead
    /// slider should not have to wait for that. Explicit choices stay put:
    /// extra dimming is the user's, not the cache's.
    func retryDDCClassification(for id: CGDirectDisplayID) {
        stateLock.lock()
        let pathKey = routes[id]?.ddcPathKey
        stateLock.unlock()
        guard let pathKey else { return }
        forgetWriteOnlyDDCPath(pathKey)
        forgetNonApplyingDDCPath(pathKey)
        // The fresh judgement starts from zero, so the runtime state the old
        // one was building on goes with the verdicts: a divergence streak or
        // a queued confirmation left standing would re-reach the threshold on
        // the first diverging readback after the probe. Both
        // belong to the work queue, and this lands there before the rebuild
        // refresh queues below.
        workQueue.async { [weak self] in
            self?.pendingDDCConfirmations.removeValue(forKey: id)
            self?.nonApplyingDivergenceStreaks.removeValue(forKey: id)
        }
        Self.log.log("retrying ddc classification for display \(id)")
        refresh(force: true)
    }

    /// Reads the monitor's luminance while also judging the channel itself:
    /// the request write's own return value is the only reliable signal of a
    /// path that cannot carry DDC at all (HDMI conversions reject every
    /// write, while their reads "succeed" with cached EDID bytes).
    private func ddcProbeLuminance(for id: CGDirectDisplayID,
                                   service: CFTypeRef,
                                   chip: UInt32 = BrightnessSupport.chipAddress,
                                   classifyingChannel: Bool = false) -> DDCProbe {
        guard let write = BrightnessBridge.writeI2C,
              let read = BrightnessBridge.readI2C else { return .dead }
        paceDDCCommand(for: id)
        defer { recordDDCCommandEnd(for: id) }
        var request = BrightnessSupport.readRequestPacket(code: BrightnessSupport.luminanceCode)
        var writeAccepted = false
        let attempts = BrightnessSupport.ddcProbeAttempts()
        for attempt in 0..<attempts {
            let writeCycles = BrightnessSupport.ddcProbeWriteCycles(
                classifyingChannel: classifyingChannel,
                isFinalAttempt: attempt + 1 == attempts)
            for _ in 0..<writeCycles {
                usleep(BrightnessSupport.writePauseMicroseconds)
                if write(service, chip,
                         BrightnessSupport.dataAddress,
                         &request, UInt32(request.count)) == KERN_SUCCESS {
                    writeAccepted = true
                }
            }
            usleep(BrightnessSupport.readPauseMicroseconds)
            var reply = [UInt8](repeating: 0, count: BrightnessSupport.replyLength)
            if read(service, chip, 0,
                    &reply, UInt32(reply.count)) == KERN_SUCCESS,
               let parsed = BrightnessSupport.parseReply(reply) {
                return .replied(current: parsed.current, maximum: parsed.maximum)
            }
            if attempt + 1 < attempts {
                usleep(BrightnessSupport.retryPauseMicroseconds)
            }
        }
        switch BrightnessSupport.channelOutcome(writeAccepted: writeAccepted, replyParsed: false) {
        case .writeOnly: return .writeOnly
        case .live, .dead: return .dead
        }
    }

    // MARK: - Display identity

    private static func displayInfoDictionary(_ id: CGDirectDisplayID) -> NSDictionary? {
        guard let create = BrightnessBridge.createInfoDictionary else { return nil }
        return create(id)?.takeRetainedValue() as NSDictionary?
    }

    private static func displayName(_ id: CGDirectDisplayID, info: NSDictionary?,
                                    screenNames: [CGDirectDisplayID: String]) -> String {
        if let name = screenNames[id] { return name }
        if let names = info?["DisplayProductName"] as? [String: String],
           let name = names["en_US"] ?? names.first?.value {
            return name
        }
        return "Display"
    }

    private static func displayIdentity(_ id: CGDirectDisplayID,
                                        info: NSDictionary?) -> BrightnessSupport.DisplayIdentity {
        var identity = BrightnessSupport.DisplayIdentity()
        guard let info else { return identity }
        identity.vendorID = (info[kDisplayVendorID] as? NSNumber)?.int64Value
        identity.productID = (info[kDisplayProductID] as? NSNumber)?.int64Value
        identity.weekOfManufacture = (info[kDisplayWeekOfManufacture] as? NSNumber)?.int64Value
        identity.yearOfManufacture = (info[kDisplayYearOfManufacture] as? NSNumber)?.int64Value
        identity.horizontalImageSize = (info[kDisplayHorizontalImageSize] as? NSNumber)?.int64Value
        identity.verticalImageSize = (info[kDisplayVerticalImageSize] as? NSNumber)?.int64Value
        identity.ioDisplayLocation = info[kIODisplayLocationKey] as? String
        if let names = info["DisplayProductName"] as? [String: String] {
            identity.productName = names["en_US"] ?? names.first?.value
        }
        identity.serialNumber = (info[kDisplaySerialNumber] as? NSNumber)?.int64Value
        return identity
    }

    // MARK: - IORegistry walk

    private struct ExternalService {
        var identity: BrightnessSupport.ServiceIdentity
        var service: CFTypeRef
        var chipAddress: UInt32 = BrightnessSupport.chipAddress
    }

    /// External displays hang off the IORegistry as a framebuffer entry
    /// (identity: EDID UUID, product attributes) followed by its AV service
    /// proxy (the I2C endpoint, tagged with its location). Only proxies
    /// marked External accept DDC; the built-in panel's proxy is Embedded.
    private static func externalServices() -> [ExternalService] {
        guard let createWithService = BrightnessBridge.createWithService else { return [] }
        var results: [ExternalService] = []
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        defer { IOObjectRelease(root) }
        var iterator = io_iterator_t()
        guard IORegistryEntryCreateIterator(root, kIOServicePlane,
                                            IOOptionBits(kIORegistryIterateRecursively),
                                            &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var pending = BrightnessSupport.ServiceIdentity()
        var ordinal = 0
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(entry) }
            var nameBuffer = [CChar](repeating: 0, count: 128)
            guard IORegistryEntryGetName(entry, &nameBuffer) == KERN_SUCCESS else { continue }
            let name = String(cString: nameBuffer)

            if name.contains("AppleCLCD2") || name.contains("IOMobileFramebufferShim") {
                ordinal += 1
                pending = BrightnessSupport.ServiceIdentity()
                pending.ordinal = ordinal
                if let uuid = Self.property(entry, "EDID UUID") as? String {
                    pending.edidUUID = uuid
                }
                var path = [CChar](repeating: 0, count: 512)
                if IORegistryEntryGetPath(entry, kIOServicePlane, &path) == KERN_SUCCESS {
                    pending.ioDisplayLocation = String(cString: path)
                }
                if let attributes = Self.property(entry, "DisplayAttributes") as? NSDictionary,
                   let product = attributes["ProductAttributes"] as? NSDictionary {
                    pending.productName = product["ProductName"] as? String ?? ""
                    pending.serialNumber = (product["SerialNumber"] as? NSNumber)?.int64Value ?? 0
                }
            } else if name == "DCPAVServiceProxy" {
                guard let location = Self.property(entry, "Location") as? String,
                      location == "External",
                      let service = createWithService(kCFAllocatorDefault, entry)?.takeRetainedValue()
                else { continue }
                let epicProviderClass = Self.ancestorProperty(entry, "EPICProviderClass") as? String
                let chipAddress = BrightnessSupport.ddcChipAddress(epicProviderClass: epicProviderClass)
                if chipAddress != BrightnessSupport.chipAddress {
                    Self.log.log("ddc service \(pending.ordinal) using chip address 0x\(String(chipAddress, radix: 16), privacy: .public) for \(epicProviderClass ?? "default", privacy: .public)")
                }
                results.append(ExternalService(identity: pending,
                                               service: service,
                                               chipAddress: chipAddress))
            }
        }
        return results
    }

    private static func property(_ entry: io_service_t, _ key: String) -> AnyObject? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault,
                                        IOOptionBits(kIORegistryIterateRecursively))?
            .takeRetainedValue()
    }

    private static func ancestorProperty(_ entry: io_service_t, _ key: String) -> AnyObject? {
        IORegistryEntrySearchCFProperty(
            entry,
            kIOServicePlane,
            key as CFString,
            kCFAllocatorDefault,
            IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        )
    }
}

// MARK: - Private symbol bridge

/// The brightness pipelines have no public API. Every symbol resolves once
/// through dlopen/dlsym and the feature degrades gracefully wherever one is
/// missing: no system brightness symbol means no built-in slider, no I2C
/// symbols mean no external sliders, never a crash.
/// Also used by `LidDisplayDimmer` to write the built-in panel directly by
/// ID while the lid is closed, when it is off `CGGetOnlineDisplayList`'s
/// active subset and this class's own display rows do not cover it.
enum BrightnessBridge {
    typealias GetBrightnessFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    typealias SetBrightnessFn = @convention(c) (UInt32, Float) -> Int32
    typealias CreateInfoDictionaryFn = @convention(c) (UInt32) -> Unmanaged<CFDictionary>?
    typealias CreateWithServiceFn = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    typealias WriteI2CFn = @convention(c)
        (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    typealias ReadI2CFn = @convention(c)
        (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static let displayServicesHandle = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let coreDisplayHandle = dlopen(
        "/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY)

    static let getBrightness: GetBrightnessFn? =
        symbol(displayServicesHandle, "DisplayServicesGetBrightness")
    static let setBrightness: SetBrightnessFn? =
        symbol(displayServicesHandle, "DisplayServicesSetBrightness")
    /// What the system's own brightness keys call. It takes a change, not a
    /// level: the reported level moves by that much at once and the
    /// backlight eases after it.
    static let setBrightnessSmooth: SetBrightnessFn? =
        symbol(displayServicesHandle, "DisplayServicesSetBrightnessSmooth")
    static let createInfoDictionary: CreateInfoDictionaryFn? =
        symbol(coreDisplayHandle, "CoreDisplay_DisplayCreateInfoDictionary")
    static let createWithService: CreateWithServiceFn? =
        symbol(coreDisplayHandle, "IOAVServiceCreateWithService")
    static let writeI2C: WriteI2CFn? =
        symbol(coreDisplayHandle, "IOAVServiceWriteI2C")
    static let readI2C: ReadI2CFn? =
        symbol(coreDisplayHandle, "IOAVServiceReadI2C")

    static var ddcAvailable: Bool {
        createWithService != nil && writeI2C != nil && readI2C != nil
    }

    private static func symbol<T>(_ handle: UnsafeMutableRawPointer?, _ name: String) -> T? {
        guard let handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }
}

/// The keyboard backlight as the brightness service uses it. Tests substitute
/// a fake; production uses `KeyboardLightBridge`.
protocol KeyboardLightPort: AnyObject {
    func brightness() -> Float
    func setBrightness(_ value: Float) -> Bool
}

/// Keyboard backlighting has no public setter. Resolve the system client and
/// its methods at runtime so unsupported hardware or a future removal simply
/// hides the control instead of affecting launch.
private final class KeyboardLightBridge: KeyboardLightPort {
    private typealias CopyIDsFn = @convention(c) (NSObject, Selector) -> Unmanaged<AnyObject>?
    private typealias IsBuiltInFn = @convention(c) (NSObject, Selector, UInt64) -> ObjCBool
    private typealias GetBrightnessFn = @convention(c) (NSObject, Selector, UInt64) -> Float
    private typealias SetBrightnessFn = @convention(c)
        (NSObject, Selector, Float, Int32, Bool, UInt64) -> ObjCBool
    private typealias SuspendIdleDimmingFn = @convention(c)
        (NSObject, Selector, Bool, UInt64) -> ObjCBool

    private let client: NSObject
    private let keyboardID: UInt64
    private let getBrightness: GetBrightnessFn
    private let setBrightnessValue: SetBrightnessFn
    private let suspendIdleDimming: SuspendIdleDimmingFn
    private let getSelector = NSSelectorFromString("brightnessForKeyboard:")
    private let setSelector = NSSelectorFromString(
        "setBrightness:fadeSpeed:commit:forKeyboard:")
    private let suspendSelector = NSSelectorFromString("suspendIdleDimming:forKeyboard:")

    init?() {
        guard let framework = Bundle(
            path: "/System/Library/PrivateFrameworks/CoreBrightness.framework"),
              framework.load(),
              let clientClass = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type
        else { return nil }

        let client = clientClass.init()
        let copySelector = NSSelectorFromString("copyKeyboardBacklightIDs")
        let builtInSelector = NSSelectorFromString("isKeyboardBuiltIn:")
        guard let copyIDs: CopyIDsFn = Self.implementation(
            client, selector: copySelector, as: CopyIDsFn.self),
              let isBuiltIn: IsBuiltInFn = Self.implementation(
                client, selector: builtInSelector, as: IsBuiltInFn.self),
              let getBrightness: GetBrightnessFn = Self.implementation(
                client, selector: getSelector, as: GetBrightnessFn.self),
              let setBrightness: SetBrightnessFn = Self.implementation(
                client, selector: setSelector, as: SetBrightnessFn.self),
              let suspendIdleDimming: SuspendIdleDimmingFn = Self.implementation(
                client, selector: suspendSelector, as: SuspendIdleDimmingFn.self),
              let rawIDs = copyIDs(client, copySelector)?.takeRetainedValue() as? [NSNumber],
              !rawIDs.isEmpty,
              let keyboardID = rawIDs.map(\.uint64Value).first(where: {
                  isBuiltIn(client, builtInSelector, $0).boolValue
              })
        else { return nil }

        self.client = client
        self.keyboardID = keyboardID
        self.getBrightness = getBrightness
        self.setBrightnessValue = setBrightness
        self.suspendIdleDimming = suspendIdleDimming
    }

    func brightness() -> Float {
        getBrightness(client, getSelector, keyboardID)
    }

    func setBrightness(_ value: Float) -> Bool {
        _ = suspendIdleDimming(client, suspendSelector, true, keyboardID)
        defer { _ = suspendIdleDimming(client, suspendSelector, false, keyboardID) }
        return setBrightnessValue(client, setSelector, min(max(value, 0), 1), 350,
                                  true, keyboardID).boolValue
    }

    private static func implementation<Function>(
        _ object: NSObject,
        selector: Selector,
        as type: Function.Type
    ) -> Function? {
        guard let cls = object_getClass(object),
              let method = class_getInstanceMethod(cls, selector) else { return nil }
        return unsafeBitCast(method_getImplementation(method), to: type)
    }
}

/// CoreGraphics exposes display reconfiguration publicly but keeps the one
/// operation that marks a connected display enabled or disabled private. The
/// symbol is resolved dynamically so an OS that removes it simply disables
/// the button instead of preventing the app from launching.
private enum DisplayConfigurationBridge {
    typealias ConfigureEnabledFn = @convention(c) (CGDisplayConfigRef, UInt32, Bool) -> Int32

    private static let coreGraphicsHandle = dlopen(
        "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)

    static let configureEnabled: ConfigureEnabledFn? = {
        guard let coreGraphicsHandle,
              let pointer = dlsym(coreGraphicsHandle, "CGSConfigureDisplayEnabled") else { return nil }
        return unsafeBitCast(pointer, to: ConfigureEnabledFn.self)
    }()
}
