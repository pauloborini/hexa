// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Paulo Borini

import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Swallows every key, click and gesture behind black windows while the Mac
/// is being wiped down.
///
/// Everything here fails open. The tap is confirmed before anything goes
/// black, it runs on the main run loop so a hung app loses it instead of
/// holding the keyboard, and a deadline that needs no input ends the session.
/// The tap, the windows and the timers exist only during a session the user
/// started. Main thread only.
final class CleaningModeService: ObservableObject {
    static let shared = CleaningModeService()

    enum Failure { case accessibility, secureInput, tap }

    static let holdSeconds = 3
    static let limitMinutes = 3

    /// When the running session ends on its own; nil while none is running.
    @Published private(set) var endsAt: Date?
    @Published private(set) var isHolding = false
    @Published private(set) var failure: Failure?

    /// Held together to leave. They sit at opposite ends of the keyboard, so
    /// a cloth does not rest on both.
    private static let exitKeys: Set<Int64> = [Int64(kVK_Escape), Int64(kVK_Return)]

    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var exitKeysDown: Set<Int64> = []
    private var holdWork: DispatchWorkItem?
    private var deadlineWork: DispatchWorkItem?
    private var windows: [NSWindow] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private let permissionDemand = UUID()
    private var previousApp: NSRunningApplication?
    private var pointerIsHeld = false

    private init() {
        SessionActivity.shared.onChange { [weak self] isActive in
            if !isActive { self?.end() }
        }
    }

    /// Runs when the feature or its permission changes: a session never
    /// outlives either.
    func syncWithPreferences() {
        guard AppFeature.cleaningMode.isAvailable, AXIsProcessTrusted() else {
            end()
            return
        }
        if failure == .accessibility { failure = nil }
    }

    func start() {
        guard AppFeature.cleaningMode.isAvailable, endsAt == nil,
              SessionActivity.shared.isActive else { return }
        guard AXIsProcessTrusted() else {
            failure = .accessibility
            Permissions.shared.requestAccessibility()
            return
        }
        // A protected password field keeps keys away from every tap: the
        // keyboard would stay live, and the way out would not work.
        guard !IsSecureEventInputEnabled() else {
            failure = .secureInput
            return
        }
        removeTap()
        guard installTap() else {
            failure = .tap
            return
        }
        failure = nil

        let limit = TimeInterval(Self.limitMinutes * 60)
        let deadline = DispatchWorkItem { [weak self] in self?.end() }
        deadlineWork = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + limit, execute: deadline)
        endsAt = Date().addingTimeInterval(limit)

        observeInterruptions()
        Permissions.shared.setActivePermissionSurface(permissionDemand, visible: true)
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front == .current ? nil : front
        NSApp.activate(ignoringOtherApps: true)
        showWindows()
        holdPointer(true)
    }

    func end() {
        guard endsAt != nil else { return }
        endsAt = nil
        Permissions.shared.setActivePermissionSurface(permissionDemand, visible: false)
        cancelHold()
        deadlineWork?.cancel()
        deadlineWork = nil
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        holdPointer(false)
        closeWindows()
        previousApp?.activate()
        previousApp = nil
        if exitKeysDown.isEmpty {
            removeTap()
        } else {
            // The keys that ended the session are still down and repeating:
            // they must not reach the app that is back in front.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self, self.endsAt == nil else { return }
                self.removeTap()
            }
        }
    }

    // MARK: - Input

    private func installTap() -> Bool {
        // Every event type, because the trackpad's system gestures have none
        // of their own in the public list.
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask.max,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<CleaningModeService>.fromOpaque(userInfo).takeUnretainedValue()
                return service.swallows(type, event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        tapSource = source
        guard CGEvent.tapIsEnabled(tap: tap) else {
            removeTap()
            return false
        }
        return true
    }

    private func removeTap() {
        exitKeysDown = []
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        tapSource = nil
    }

    private func swallows(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let isRunning = endsAt != nil
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if isRunning, let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                if !CGEvent.tapIsEnabled(tap: tap) {
                    DispatchQueue.main.async { [weak self] in self?.end() }
                }
            }
            return false
        case .keyDown, .keyUp:
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            guard Self.exitKeys.contains(key) else {
                // Another key in the mix is a hand or a cloth, not a wish to
                // leave: the hold starts over.
                if isRunning, type == .keyDown { cancelHold() }
                return isRunning
            }
            if type == .keyDown { exitKeysDown.insert(key) } else { exitKeysDown.remove(key) }
            if isRunning {
                updateHold()
            } else if exitKeysDown.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.endsAt == nil else { return }
                    self.removeTap()
                }
            }
            return true
        default:
            return isRunning
        }
    }

    private func updateHold() {
        guard exitKeysDown == Self.exitKeys else {
            cancelHold()
            return
        }
        guard holdWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.end() }
        holdWork = work
        isHolding = true
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(Self.holdSeconds), execute: work)
    }

    private func cancelHold() {
        holdWork?.cancel()
        holdWork = nil
        if isHolding { isHolding = false }
    }

    /// Swallowing its events does not stop the pointer itself.
    private func holdPointer(_ held: Bool) {
        guard pointerIsHeld != held else { return }
        pointerIsHeld = held
        CGAssociateMouseAndMouseCursorPosition(held ? 0 : 1)
        if held { NSCursor.hide() } else { NSCursor.unhide() }
    }

    // MARK: - Interruptions and windows

    /// Sleep and the lock screen both end the session: the next thing typed
    /// there is a password.
    private func observeInterruptions() {
        let workspace = NSWorkspace.shared.notificationCenter
        let ending: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.screensDidSleepNotification),
            (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")),
        ]
        observers = ending.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.end()
            })
        }
        let center = NotificationCenter.default
        observers.append((center, center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
                guard let self, self.endsAt != nil else { return }
                self.showWindows()
            }))
    }

    private func showWindows() {
        let previous = windows
        windows = NSScreen.screens.map { screen in
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.backgroundColor = .black
            window.appearance = NSAppearance(named: .darkAqua)
            window.hasShadow = false
            window.animationBehavior = .none
            // Above the island, which can sit one step over the shield.
            window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 2)
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.contentView = NSHostingView(rootView: CleaningModeOverlay())
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            return window
        }
        previous.forEach { $0.orderOut(nil) }
    }

    private func closeWindows() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }
}
