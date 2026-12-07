// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import AppKit
import ApplicationServices

/// Pure geometry of the clock's click area, kept apart from the machinery so
/// it can be reasoned about without a menu bar.
enum MenuBarClockGeometry {
    /// macOS highlights and accepts clicks a little beyond the clock's
    /// Accessibility frame and ignores them while a restriction is held, so
    /// every click test uses this wider area. The clock is the last item
    /// before the screen edge, so the whole strip to the edge is its own.
    static let clickPaddingTowardNeighbour: CGFloat = 6
    static let clickPaddingTowardScreenEdge: CGFloat = 24

    /// The clock is the last item before the screen edge: on the right in a
    /// left-to-right layout, on the left in a right-to-left one.
    static func isOnClock(_ point: CGPoint, frame: CGRect, isLeftToRight: Bool) -> Bool {
        let left = isLeftToRight ? clickPaddingTowardNeighbour : clickPaddingTowardScreenEdge
        let right = isLeftToRight ? clickPaddingTowardScreenEdge : clickPaddingTowardNeighbour
        return point.x >= frame.minX - left && point.x <= frame.maxX + right
            && point.y >= frame.minY && point.y < frame.maxY
    }

    /// The replayed click lands on the pointer when it is already on the
    /// clock, so the pointer stays put; otherwise on the clock's centre.
    static func replayPoint(pointer: CGPoint?, clockFrame: CGRect, isLeftToRight: Bool) -> CGPoint {
        if let pointer, isOnClock(pointer, frame: clockFrame, isLeftToRight: isLeftToRight) {
            return pointer
        }
        return CGPoint(x: clockFrame.midX, y: clockFrame.midY)
    }
}

/// The menu bar clock through public Accessibility API: MenuBarAgent's menu
/// extra `com.apple.menuextra.clock`. Locations are global display
/// coordinates with a top-left origin, as CGEvent and Accessibility use.
///
/// While any app holds a macOS 27 menu bar visibility restriction,
/// MenuBarAgent ignores the clock, mouse clicks and AXPress alike: the
/// restriction is assessment (exam) mode, which keeps notifications out of
/// reach. AXPress cannot substitute the click either, because on macOS 27.2
/// it opens the panel and immediately closes it again. The only press that
/// works is a replayed mouse click with the restriction lifted.
enum MenuBarClock {
    private static let ownerBundleIdentifier = "com.apple.MenuBarAgent"
    private static let clockIdentifier = "com.apple.menuextra.clock"
    static let notificationCenterBundleIdentifier = "com.apple.notificationcenterui"
    /// Well above how long MenuBarAgent takes to answer right after a lift.
    private static let messagingTimeout: Float = 0.5

    /// The frames of every clock extra on screen, one per display.
    static func clockFrames() -> [CGRect] {
        guard let agent = NSRunningApplication.runningApplications(
            withBundleIdentifier: ownerBundleIdentifier).first else { return [] }
        let app = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        var barValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &barValue) == .success,
              let barValue, CFGetTypeID(barValue) == AXUIElementGetTypeID() else { return [] }
        let bar = barValue as! AXUIElement
        AXUIElementSetMessagingTimeout(bar, messagingTimeout)
        var frames: [CGRect] = []
        // Each item sits in a hosting group: bar > group > menu extra.
        for group in children(of: bar) {
            for item in [group] + children(of: group)
            where identifier(of: item) == clockIdentifier {
                if let frame = MenuBarHidingInventory.frame(of: item) {
                    frames.append(frame)
                }
            }
        }
        return frames
    }

    /// The frame of the clock a click at `point` lands on, if any.
    static func clockFrame(containing point: CGPoint, isLeftToRight: Bool) -> CGRect? {
        clockFrames().first { MenuBarClockGeometry.isOnClock(point, frame: $0, isLeftToRight: isLeftToRight) }
    }

    /// One left click posted to the HID stream at `point`. Both events are
    /// built before either is posted, so allocation failure cannot leave a
    /// mouse-down without its matching mouse-up. Modifiers are not inherited.
    static func postClick(at point: CGPoint) -> Bool {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown,
                                 mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp,
                               mouseCursorPosition: point, mouseButton: .left) else { return false }
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
        }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    /// NSScreen answers on the main thread only, so the panel height budget
    /// is read there and handed to every check.
    static var minimumPanelHeight: CGFloat {
        (NSScreen.screens.map(\.frame.height).min() ?? 0) / 2
    }

    /// Whether Notification Center's panel is open. A notification on screen
    /// keeps a window up that the window list cannot tell from the panel:
    /// same owner, layer and screen-tall bounds. Only the panel shows Edit
    /// Widgets, so its controls decide; an unreadable window tree stands for
    /// the panel because this module only runs restricted with Accessibility.
    static func isNotificationCenterOpen(minimumHeight: CGFloat) -> Bool {
        let owners = Set(NSRunningApplication.runningApplications(
            withBundleIdentifier: notificationCenterBundleIdentifier).map(\.processIdentifier))
        guard !owners.isEmpty,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let windowUp = windows.contains { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, owners.contains(pid),
                  let layer = window[kCGWindowLayer as String] as? Int, layer >= 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
            return frame.height >= minimumHeight
        }
        guard windowUp else { return false }
        guard let identifiers = axIdentifiers(in: owners) else { return true }
        return identifiers.contains("widget-editor-button")
    }

    /// The menu bar strip in global top-left coordinates, the space CGEvent
    /// locations arrive in. Keeps the Accessibility lookups to clicks in a
    /// menu bar.
    static func isInMenuBarStrip(_ location: CGPoint) -> Bool {
        guard let primaryHeight = NSScreen.screens.first?.frame.maxY else { return false }
        return NSScreen.screens.contains { screen in
            let top = primaryHeight - screen.frame.maxY
            let height = max(screen.frame.maxY - screen.visibleFrame.maxY,
                             screen.safeAreaInsets.top, NSStatusBar.system.thickness)
            return location.x >= screen.frame.minX && location.x <= screen.frame.maxX
                && location.y >= top && location.y <= top + height
        }
    }

    /// The AXIdentifiers inside Notification Center's windows, nil when
    /// Accessibility cannot read them. The panel's controls sit a few levels
    /// below the window; deeper levels hold notification text.
    private static func axIdentifiers(in owners: Set<pid_t>) -> [String]? {
        var found: [String] = []
        for pid in owners {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, messagingTimeout)
            var windowsValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsValue) == .success,
                  let windows = windowsValue as? [AXUIElement] else { return nil }
            for window in windows {
                collectIdentifiers(of: window, depth: 0, into: &found)
            }
        }
        return found
    }

    private static func collectIdentifiers(of element: AXUIElement, depth: Int, into found: inout [String]) {
        if let identifier = identifier(of: element) {
            found.append(identifier)
        }
        guard depth < 5 else { return }
        for child in children(of: element) {
            collectIdentifiers(of: child, depth: depth + 1, into: &found)
        }
    }

    private static func identifier(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXIdentifier" as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }
}

/// One press of the menu bar clock with the visibility restriction already
/// lifted, on a background queue because the Accessibility read can block.
/// The outcome arrives once, on the main queue.
enum MenuBarClockPress {
    enum Outcome {
        case panelShown
        case noPanel
        case noClock
    }

    /// MenuBarAgent ignores a press that reaches it before it has applied a
    /// lifted restriction, and answers Accessibility only once it has
    /// (40-90 ms on macOS 27). Looking the clock up after this pause holds
    /// the press back until then.
    private static let liftDelay: TimeInterval = 0.03
    /// The panel can take about 600 ms to show on macOS 27.2. A press that
    /// opened nothing by the last check is reported as such.
    private static let panelChecks: [TimeInterval] = [0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.4, 0.5, 0.6, 0.7]

    static func perform(at location: CGPoint,
                        isLeftToRight: Bool,
                        finished: @escaping (Outcome) -> Void) {
        // Read on the calling thread, which is the main one: NSScreen must
        // not answer on the queue the press runs on.
        let minimumPanelHeight = MenuBarClock.minimumPanelHeight
        let queue = DispatchQueue.global(qos: .userInteractive)
        // Touched only on the main queue: the first answer wins.
        var answered = false
        let finishOnMain = { (outcome: Outcome) in
            DispatchQueue.main.async {
                guard !answered else { return }
                answered = true
                finished(outcome)
            }
        }
        queue.asyncAfter(deadline: .now() + liftDelay) {
            guard let frame = MenuBarClock.clockFrame(containing: location, isLeftToRight: isLeftToRight) else {
                return finishOnMain(.noClock)
            }
            // A panel that opened late from the original click must not be
            // closed again by the replay.
            if MenuBarClock.isNotificationCenterOpen(minimumHeight: minimumPanelHeight) {
                return finishOnMain(.panelShown)
            }
            let pointer = CGEvent(source: nil)?.location
            let point = MenuBarClockGeometry.replayPoint(pointer: pointer, clockFrame: frame,
                                                         isLeftToRight: isLeftToRight)
            guard MenuBarClock.postClick(at: point) else {
                return finishOnMain(.noClock)
            }
            for check in panelChecks {
                queue.asyncAfter(deadline: .now() + check) {
                    if MenuBarClock.isNotificationCenterOpen(minimumHeight: minimumPanelHeight) {
                        finishOnMain(.panelShown)
                    } else if check == panelChecks.last {
                        finishOnMain(.noPanel)
                    }
                }
            }
        }
    }
}

/// Reports once that Notification Center's panel closed. Event-driven: an
/// Accessibility observer on the Notification Center process, which reports
/// the panel's elements destroyed as it closes (measured on macOS 27.2, for
/// a click on the clock and a click outside the panel alike). A notification
/// banner going away reports the same, so each burst is confirmed against
/// the panel itself before it counts.
@MainActor
final class NotificationCenterCloseWatch {
    private let onClose: () -> Void
    private var observer: AXObserver?
    private var application: AXUIElement?
    private var checkScheduled = false

    private init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    /// Nil when Notification Center is not running or cannot be observed.
    static func start(onClose: @escaping () -> Void) -> NotificationCenterCloseWatch? {
        let watch = NotificationCenterCloseWatch(onClose: onClose)
        guard watch.register() else { return nil }
        return watch
    }

    private func register() -> Bool {
        guard let pid = NSRunningApplication.runningApplications(
            withBundleIdentifier: MenuBarClock.notificationCenterBundleIdentifier).first?.processIdentifier
        else { return false }
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let watch = Unmanaged<NotificationCenterCloseWatch>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { watch.elementDestroyed() }
        }
        var created: AXObserver?
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return false }
        let application = AXUIElementCreateApplication(pid)
        // Unretained: `invalidate` removes the observer before the watch goes.
        guard AXObserverAddNotification(created, application, kAXUIElementDestroyedNotification as CFString,
                                        Unmanaged.passUnretained(self).toOpaque()) == .success
        else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        observer = created
        self.application = application
        return true
    }

    func invalidate() {
        guard let observer else { return }
        if let application {
            AXObserverRemoveNotification(observer, application, kAXUIElementDestroyedNotification as CFString)
        }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        self.observer = nil
        application = nil
    }

    /// The whole burst of one close is checked once.
    private func elementDestroyed() {
        guard observer != nil, !checkScheduled else { return }
        checkScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.checkScheduled = false
            self.confirmClosed()
        }
    }

    /// Also called right after the watch starts, for a panel that closed
    /// before the observer was in place.
    func confirmClosed() {
        guard observer != nil,
              !MenuBarClock.isNotificationCenterOpen(minimumHeight: MenuBarClock.minimumPanelHeight)
        else { return }
        invalidate()
        onClose()
    }
}
