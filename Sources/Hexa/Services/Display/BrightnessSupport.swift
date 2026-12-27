// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import AppKit
import Foundation

/// Pure DDC/CI helpers for the display brightness feature: packet building,
/// reply parsing, value scaling and the display-to-service match score. No
/// IOKit here so the unit tests cover every byte.
enum BrightnessSupport {
    struct DisplayTopology: Equatable {
        let online: Set<UInt32>
        let active: Set<UInt32>
    }

    /// Opening the panel while a display scan is already running should use
    /// that scan instead of queuing the same slow DDC work again. A changed
    /// topology and the wake path still require a fresh rebuild.
    static func shouldQueueRebuild(topology: DisplayTopology,
                                   pending: DisplayTopology?,
                                   force: Bool = false) -> Bool {
        force || pending != topology
    }

    static func brightnessAfterRebuild(probed: Double, pending: Double?) -> Double {
        pending ?? probed
    }

    /// VCP code for luminance in the DDC/CI standard.
    static let luminanceCode: UInt8 = 0x10
    /// 7-bit I2C address DDC displays listen on.
    static let chipAddress: UInt32 = 0x37
    /// 7-bit I2C target address used behind Apple Silicon built-in HDMI
    /// converters (MCDP29XX).
    static let hdmiConverterChipAddress: UInt32 = 0xB7
    static let hdmiConverterProviderClass = "AppleDCPMCDP29XX"
    /// Sub-address DDC hosts write through.
    static let dataAddress: UInt32 = 0x51
    /// Get VCP Feature Reply opcode in the DDC/CI protocol.
    static let getVCPReplyOpcode: UInt8 = 0x02

    static func ddcChipAddress(epicProviderClass: String?) -> UInt32 {
        epicProviderClass == hdmiConverterProviderClass ? hdmiConverterChipAddress : chipAddress
    }

    static let ddcRetryDelays: [TimeInterval] = [2, 5, 10]

    /// Bounded retry schedule for active external displays whose DCP AV service
    /// has not appeared in the IORegistry yet. Advances through `delays`,
    /// clamps to the active deadline when queried early or after a backward
    /// clock shift, stops with `nil` when exhausted, and resets on discovery or
    /// topology changes.
    struct ServiceDiscoveryRetries {
        private struct State {
            var attempt: Int
            var deadline: Date
        }

        let delays: [TimeInterval]
        private var states: [UInt32: State] = [:]

        init(delays: [TimeInterval] = BrightnessSupport.ddcRetryDelays) {
            self.delays = delays
        }

        mutating func found(_ displayID: UInt32) {
            states.removeValue(forKey: displayID)
        }

        mutating func retain(_ displayIDs: Set<UInt32>) {
            states = states.filter { displayIDs.contains($0.key) }
        }

        mutating func reset() {
            states.removeAll()
        }

        mutating func missing(_ displayID: UInt32, now: Date = Date()) -> TimeInterval? {
            guard !delays.isEmpty else { return nil }
            if var state = states[displayID] {
                if state.attempt >= delays.count {
                    return nil
                }
                if now < state.deadline {
                    let scheduled = delays[state.attempt]
                    let remaining = state.deadline.timeIntervalSince(now)
                    if remaining > scheduled {
                        state.deadline = now.addingTimeInterval(scheduled)
                        states[displayID] = state
                        return scheduled
                    }
                    return remaining
                }
                let nextAttempt = state.attempt + 1
                guard nextAttempt < delays.count else {
                    state.attempt = delays.count
                    states[displayID] = state
                    return nil
                }
                let delay = delays[nextAttempt]
                guard delay > 0 else { return nil }
                state.attempt = nextAttempt
                state.deadline = now.addingTimeInterval(delay)
                states[displayID] = state
                return delay
            }
            let delay = delays[0]
            guard delay > 0 else { return nil }
            states[displayID] = State(attempt: 0, deadline: now.addingTimeInterval(delay))
            return delay
        }
    }

    /// Keeps an active software-dimmed monitor on its gamma dim across a
    /// non-dead discovery probe so it does not flash to its hardware backlight
    /// mid-discovery, while still switching back to hardware once undimmed.
    static func keepsSoftwareDimOnDiscovery(previouslySoftware: Bool,
                                            dimmed: Bool,
                                            pending: Double?) -> Bool {
        guard previouslySoftware, dimmed else { return false }
        guard let pending else { return true }
        return pending < 0.999
    }

    /// Promotes a display that kept software dimming across discovery back to
    /// its hardware DDC route once software dimming reaches 100% and clears
    /// `dimmedDisplays`.
    static func shouldPromoteDeferredHardwareRoute(deferredHardwarePromotion: Bool,
                                                   appliedValue: Double,
                                                   stillDimmed: Bool) -> Bool {
        deferredHardwarePromotion && appliedValue >= 0.999 && !stillDimmed
    }

    // Field-proven pacing: displays lose I2C transactions that arrive back to
    // back, so every write waits first, reads settle longer, and failures
    // retry after a pause instead of hammering the bus.
    static let writePauseMicroseconds: UInt32 = 10_000
    static let readPauseMicroseconds: UInt32 = 50_000
    static let retryPauseMicroseconds: UInt32 = 20_000
    static let writeCycles = 2
    static let retryAttempts = 4
    static let replyLength = 11

    /// Discovery keeps the normal number of reply chances. Every attempt but
    /// the last sends one request before its read, so the read and retry
    /// pauses keep those requests more than 50ms apart instead of pairing
    /// them 10ms apart.
    static func ddcProbeAttempts() -> Int {
        retryAttempts + 1
    }

    /// Some monitors answer NULL until a second request arrives a few
    /// milliseconds behind the first, which is why field implementations pair
    /// theirs. The last discovery attempt pairs them too, before a channel
    /// that never answered is written off and cached as write-only.
    static func ddcProbeWriteCycles(classifyingChannel: Bool,
                                    isFinalAttempt: Bool = false) -> Int {
        classifyingChannel && !isFinalAttempt ? 1 : writeCycles
    }

    static let defaultKeyboardLightLevel: Float = 0.5
    static let keyboardLightStep: Float = 1.0 / 16.0

    static func keyboardLightOnLevel(lastNonzero: Float?) -> Float {
        guard let lastNonzero, lastNonzero > 0 else { return defaultKeyboardLightLevel }
        return min(lastNonzero, 1)
    }

    /// A slider hands over whatever the drag produced. Nothing but a finite
    /// value inside the supported range reaches the private setter.
    static func sliderKeyboardLightLevel(_ level: Float) -> Float? {
        guard level.isFinite else { return nil }
        return min(max(level, 0), 1)
    }

    static func steppedKeyboardLightLevel(current: Float, direction: Int) -> Float {
        guard current.isFinite else { return 0 }
        let step = direction < 0 ? -keyboardLightStep : keyboardLightStep
        return min(max(current + step, 0), 1)
    }

    /// The DDC/CI standard also spaces whole commands apart: a host waits at
    /// least 50ms after one command before starting the next. The pauses
    /// above pace the steps inside a command; without this one, a slider
    /// drag or a held brightness key chains commands at the write pause,
    /// five times faster than monitors are promised, and some react to the
    /// stream by dropping their signal until they are power cycled.
    static let commandIntervalMicroseconds: UInt64 = 50_000

    /// How long the next command must still wait, given when the previous
    /// one to the same display finished. A first command, or a clock that
    /// moved backwards, waits nothing.
    static func ddcCommandDelay(nowMicroseconds: UInt64,
                                lastCommandEndMicroseconds: UInt64?) -> UInt32 {
        guard let last = lastCommandEndMicroseconds, last <= nowMicroseconds else { return 0 }
        let elapsed = nowMicroseconds - last
        guard elapsed < commandIntervalMicroseconds else { return 0 }
        return UInt32(commandIntervalMicroseconds - elapsed)
    }

    /// Wraps a DDC payload: length-tagged header, payload, XOR checksum. The
    /// checksum seed covers both the destination address and the sub-address
    /// for every transaction, including single-byte read requests.
    static func packet(payload: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = [UInt8(0x80 | (payload.count + 1)), UInt8(payload.count)]
        bytes.append(contentsOf: payload)
        let seed = UInt8(chipAddress << 1) ^ UInt8(dataAddress)
        bytes.append(bytes.reduce(seed) { $0 ^ $1 })
        return bytes
    }

    /// Set VCP Feature packet (opcode 0x03 carried in the length header).
    static func writePacket(code: UInt8, value: UInt16) -> [UInt8] {
        packet(payload: [code, UInt8(value >> 8), UInt8(value & 0xFF)])
    }

    /// Get VCP Feature request packet.
    static func readRequestPacket(code: UInt8) -> [UInt8] {
        packet(payload: [code])
    }

    /// Parses a Get VCP Feature reply: checksum first (seeded with the host
    /// address the display answers to), then the reply opcode (0x02), zero
    /// result code, matching VCP code, and the big-endian maximum and current
    /// values. Anything malformed reads as no reply.
    static func parseReply(_ reply: [UInt8],
                           code: UInt8 = luminanceCode) -> (current: UInt16, maximum: UInt16)? {
        guard reply.count >= replyLength else { return nil }
        let checksum = reply[0..<(reply.count - 1)].reduce(UInt8(0x50)) { $0 ^ $1 }
        guard checksum == reply[reply.count - 1],
              reply[2] == getVCPReplyOpcode,
              reply[3] == 0,
              reply[4] == code else { return nil }
        let maximum = UInt16(reply[6]) << 8 | UInt16(reply[7])
        let current = UInt16(reply[8]) << 8 | UInt16(reply[9])
        return (current, maximum)
    }

    /// A display that reports no range still accepts writes; treat it as the
    /// conventional 0-100 scale.
    static func sanitizedMaximum(_ maximum: UInt16) -> UInt16 {
        maximum > 0 ? maximum : 100
    }

    /// What probing a monitor's DDC channel concluded. Signal converters in
    /// the path (USB-C to HDMI adapters, and the low end Macs whose HDMI port
    /// is such a converter internally) reject every I2C write outright, which
    /// tells a dead channel apart from a monitor that just answers poorly:
    /// field hardware showed reads "succeeding" with cached EDID bytes there,
    /// so only the write result is trustworthy.
    enum DDCChannelOutcome: Equatable {
        /// The monitor answered a luminance read.
        case live
        /// Writes are accepted but replies never come; the slider still
        /// works, it just cannot show the monitor's own value.
        case writeOnly
        /// Every write was rejected: no DDC reaches this display.
        case dead
    }

    static func channelOutcome(writeAccepted: Bool, replyParsed: Bool) -> DDCChannelOutcome {
        if replyParsed { return .live }
        return writeAccepted ? .writeOnly : .dead
    }

    /// Identifies one physical monitor on one connection path. A monitor may
    /// answer DDC directly but become write-only behind a particular hub, so
    /// neither the display fingerprint nor the port is sufficient alone.
    /// Some connections carry no IORegistry location at all; those keep a key
    /// from the fingerprint alone, in a form without the separator so it can
    /// never be mistaken for a combined key.
    static func ddcPathKey(displayFingerprint: String,
                           ioDisplayLocation: String) -> String? {
        guard !displayFingerprint.isEmpty else { return nil }
        if ioDisplayLocation.isEmpty { return "\(displayFingerprint) (no location)" }
        return "\(displayFingerprint)|\(ioDisplayLocation)"
    }

    /// Which of the online displays' path keys are safe to attach per-monitor
    /// choices to. The fingerprint fallback can hand the same key to two
    /// identical monitors, and applying one monitor's choice to both is worse
    /// than offering the choice to neither, so a shared key is left out
    /// entirely.
    static func unambiguousPathKeys(_ candidates: [String?]) -> Set<String> {
        var counts: [String: Int] = [:]
        for case let key? in candidates where !key.isEmpty {
            counts[key, default: 0] += 1
        }
        return Set(counts.filter { $0.value == 1 }.keys)
    }

    /// Keeps recent write-only paths unique and bounded. Re-adding a path
    /// moves it to the end, while a successful reply or rejected write removes
    /// it so a changed connection can be classified again.
    static func updatedWriteOnlyDDCPaths(_ stored: [String],
                                         path: String,
                                         isWriteOnly: Bool,
                                         limit: Int = 16) -> [String] {
        guard !path.isEmpty, limit > 0 else { return [] }
        var updated = stored.filter { !$0.isEmpty && $0 != path }
        if isWriteOnly { updated.append(path) }
        return Array(updated.suffix(limit))
    }

    /// How long a write-only verdict stays trusted. The verdict is a snapshot
    /// of one bad moment, like a monitor answering poorly right after a wake,
    /// not a property of the hardware, so it expires and the next rebuild
    /// probes the channel again instead of writing it off forever.
    /// A day recovers a stale verdict through the wake and panel
    /// openings that already trigger rebuilds, without making a genuinely
    /// write-only monitor pay for a probe more often than that.
    static let writeOnlyVerdictTTL: TimeInterval = 24 * 60 * 60

    /// Whether a display's DDC channel deserves a probe this rebuild. A nil
    /// age means no verdict exists, or only the legacy undated list does:
    /// those paths carry no stamp, read as already expired, and get their
    /// first probe back on the spot. A negative age means the clock moved
    /// back past the stamp, which says nothing about the channel, so the
    /// probe decides again rather than trusting it.
    static func shouldProbeDDC(pathKey: String?,
                               verdictAge: TimeInterval?,
                               ttl: TimeInterval = writeOnlyVerdictTTL) -> Bool {
        guard pathKey != nil, let verdictAge else { return true }
        return verdictAge < 0 || verdictAge >= ttl
    }

    /// The dated verdict store is a property-list dictionary, which is also
    /// how an edited or foreign value can arrive in it: keep the dates and
    /// drop the rest rather than refuse the whole read.
    static func writeOnlyVerdictDates(_ stored: [String: Any]?) -> [String: Date] {
        stored?.compactMapValues { $0 as? Date } ?? [:]
    }

    /// The verdict age that may gate one display's probe. A verdict only
    /// speaks for a key exactly one online display owns: the fingerprint
    /// fallback shared by identical monitors would let one monitor's bad
    /// moment suppress its twin's probe on the next rebuild, so a shared key
    /// reads as no verdict at all and both twins get probed.
    static func verdictAge(for pathKey: String?,
                           unambiguousKeys: Set<String>,
                           verdicts: [String: Date],
                           now: Date = Date()) -> TimeInterval? {
        guard let pathKey, unambiguousKeys.contains(pathKey),
              let stamped = verdicts[pathKey] else { return nil }
        return now.timeIntervalSince(stamped)
    }

    /// Same role as `updatedWriteOnlyDDCPaths`, for the dated verdicts:
    /// recording a path stamps it, a disproven verdict removes it, and the
    /// newest verdicts survive the bound.
    static func updatedWriteOnlyDDCVerdicts(_ stored: [String: Date],
                                            path: String,
                                            now: Date,
                                            isWriteOnly: Bool,
                                            limit: Int = 16) -> [String: Date] {
        guard !path.isEmpty, limit > 0 else { return [:] }
        var updated = stored.filter { !$0.key.isEmpty && $0.key != path }
        if isWriteOnly { updated[path] = now }
        return Dictionary(uniqueKeysWithValues:
            updated.sorted { $0.value < $1.value }.suffix(limit).map { ($0.key, $0.value) })
    }

    /// How long a non-applying verdict stays trusted, matching the write-only
    /// one: like that verdict, it is a snapshot of one bad stretch and not a
    /// property of the hardware, so it expires and the next rebuild probes
    /// the channel again instead of holding the display on picture dimming
    /// forever.
    static let nonApplyingVerdictTTL: TimeInterval = writeOnlyVerdictTTL

    /// How many consecutive diverging confirmations call a channel
    /// non-applying. A working monitor can still read back one stale value
    /// while it catches up with the write, so a single divergence proves
    /// nothing; three confirmations in a row, each after a fresh write, is a
    /// channel that accepts writes and drops them.
    static let nonApplyingDivergenceThreshold = 3

    /// How far a confirming read may sit from the written value and still
    /// count as applied. Monitors answer DDC writes at their own pace and
    /// round them to their hardware step, so the readback is judged on the
    /// monitor's own scale and one unit of it still confirms.
    static let readbackTolerance: UInt16 = 1

    /// What the read back after one accepted DDC write answered.
    enum ConfirmingRead: Equatable {
        /// The monitor replied with its luminance value.
        case replied(current: UInt16)
        /// The read never answered.
        case failed
    }

    /// What one confirming read settled.
    enum ReadbackVerdict: Equatable {
        /// The read agrees with the write: the channel applies what it
        /// accepts, and the divergence streak resets.
        case confirmed
        /// The read answered a different value: the streak grows.
        case diverged(streak: Int)
        /// The streak reached the threshold: the channel accepts writes
        /// without applying them.
        case nonApplying
        /// The read settled nothing. A readable monitor can still drop a
        /// single reply, so a failed read neither counts toward the verdict
        /// nor resets a streak already running.
        case inconclusive
    }

    /// Verdict for one post-write confirming read, with the divergence
    /// streak it leaves behind. An unaccepted write has no confirmation to
    /// judge and leaves the streak untouched: the bus-level failure path
    /// owns that case.
    static func readbackVerdict(writeAccepted: Bool,
                                confirmingRead: ConfirmingRead,
                                written: UInt16,
                                consecutiveDivergences: Int,
                                threshold: Int = nonApplyingDivergenceThreshold)
        -> (verdict: ReadbackVerdict, divergences: Int) {
        guard writeAccepted else { return (.inconclusive, consecutiveDivergences) }
        switch confirmingRead {
        case .replied(let current):
            let difference = current > written ? current - written : written - current
            guard difference > readbackTolerance else { return (.confirmed, 0) }
            let streak = consecutiveDivergences + 1
            return (streak >= threshold ? .nonApplying : .diverged(streak: streak), streak)
        case .failed:
            return (.inconclusive, consecutiveDivergences)
        }
    }

    // MARK: - Display switching

    enum DisplayConfigurationResult: Equatable {
        case success, closedLid, failed
    }

    /// An enable the closed lid denied waits here until the lid opens. Failed
    /// restore-all requests also wait for a later wake. A request a person
    /// tapped for, or one a restore-all owes, is kept when a headless recovery
    /// brings another display back instead.
    struct DeferredDisplayRestoration {
        private(set) var ids = Set<UInt32>()
        private var headlessIDs = Set<UInt32>()
        private var keptIDs = Set<UInt32>()
        private var lastLidClosed: Bool? = true

        mutating func record(_ id: UInt32, result: DisplayConfigurationResult) {
            if result == .closedLid {
                ids.insert(id)
                lastLidClosed = true
            }
            if result == .failed, keptIDs.contains(id) {
                ids.insert(id)
            }
            if result == .success {
                ids.remove(id)
                headlessIDs.remove(id)
                keptIDs.remove(id)
            }
        }

        mutating func keep(_ id: UInt32) {
            keptIDs.insert(id)
        }

        mutating func recordHeadless(_ id: UInt32,
                                     result: DisplayConfigurationResult) {
            record(id, result: result)
            if result == .closedLid && !keptIDs.contains(id) {
                headlessIDs.insert(id)
            }
        }

        mutating func cancelHeadless() {
            ids.subtract(headlessIDs.subtracting(keptIDs))
            headlessIDs.removeAll()
        }

        mutating func candidates(lidClosed: Bool?, retryFailures: Bool = false) -> Set<UInt32> {
            let opened = lidClosed == false && lastLidClosed != false
            if let lidClosed { lastLidClosed = lidClosed }
            return opened || retryFailures ? ids : []
        }
    }

    static func canConfigureDisplay(enabled: Bool, isBuiltIn: Bool, lidClosed: Bool?) -> Bool {
        !(enabled && isBuiltIn && lidClosed == true)
    }

    /// Turning off the final drawable display would leave no UI path to turn
    /// it back on. The target must be active and another active display must
    /// remain after the transaction.
    static func canDisableDisplay(drawableDisplayIDs: Set<UInt32>, target: UInt32) -> Bool {
        drawableDisplayIDs.contains(target) && drawableDisplayIDs.count > 1
    }

    /// Active display lists can include virtual devices with no picture a
    /// person can use. Keep only online, active, non-virtual displays when
    /// deciding whether the Mac has been left without a visible screen.
    static func drawableDisplayIDs(onlineDisplayIDs: Set<UInt32>,
                                   activeDisplayIDs: Set<UInt32>,
                                   virtualDisplayIDs: Set<UInt32>) -> Set<UInt32> {
        onlineDisplayIDs.intersection(activeDisplayIDs).subtracting(virtualDisplayIDs)
    }

    /// If a cable removal leaves the Mac with no drawable display, bring back
    /// one display this app switched off. Prefer the built-in panel so the
    /// portable Mac recovers without changing any other disabled display.
    static func headlessRecoveryCandidates(drawableDisplayIDs: Set<UInt32>,
                                           managedDisabledIDs: Set<UInt32>,
                                           builtInDisabledIDs: Set<UInt32>) -> [UInt32] {
        guard drawableDisplayIDs.isEmpty else { return [] }
        let builtIn = managedDisabledIDs.intersection(builtInDisabledIDs)
        return builtIn.sorted() + managedDisabledIDs.subtracting(builtIn).sorted()
    }

    // MARK: - Software dimming (gamma curve)

    /// Displays with no DDC channel are dimmed in the video pipeline instead:
    /// the display's gamma curve is scaled down, which darkens the picture
    /// exactly like lowering the backlight would, per display and fully
    /// reversible. The scale is linear all the way down and zero really is
    /// black (owner's call): the slider and the brightness keys can always
    /// bring it back.
    static func softwareDimFactor(for value: Double) -> Float {
        Float(min(max(value, 0), 1))
    }

    /// A gamma table scaled toward black. Factor one returns the input
    /// untouched so restoring is bit-exact.
    static func scaledGammaTable(_ table: [Float], factor: Float) -> [Float] {
        guard factor < 1 else { return table }
        return table.map { $0 * factor }
    }

    /// The gamma scale to put back on a software-dimmed display when the
    /// routes are rebuilt. Only a dim this app applied itself is ours to
    /// restore: the session's remembered level is also filled in from a
    /// monitor's own DDC or system reading, and that is its backlight, not a
    /// gamma scale. Replaying such a level here darkened a screen that was
    /// already at exactly that brightness, every time the routes were rebuilt.
    static func softwareDimToRestore(remembered: Double?, appliedByApp: Bool) -> Double {
        appliedByApp ? (remembered ?? 1.0) : 1.0
    }

    /// The dim level put back on a display that just returned from a
    /// connection gap. The saved level is honoured, but never so dark that
    /// the screen reads as dead: replugging the cable is the one gesture
    /// left to someone facing a black picture, and it has to land on
    /// something visible. Live control is untouched and still
    /// reaches true black.
    static let reconnectionDimFloor = 0.25

    static func reconnectedDimLevel(_ saved: Double) -> Double {
        max(min(saved, 1), reconnectionDimFloor)
    }

    // MARK: - Saved levels

    /// The two levels one monitor connection keeps: the backlight its own
    /// slider sets, and the picture scale extra dimming puts on top of it.
    struct DisplayLevels: Equatable {
        var monitor: Double?
        var picture: Double?
    }

    /// Property-list input can hold anything, so only levels inside the
    /// slider's range are kept.
    static func displayLevels(from stored: [String: Any]?) -> [String: DisplayLevels] {
        func level(_ raw: Any?) -> Double? {
            guard let value = raw as? Double, value >= 0, value <= 1 else { return nil }
            return value
        }
        return (stored ?? [:]).compactMapValues { raw in
            guard let entry = raw as? [String: Any] else { return nil }
            let levels = DisplayLevels(monitor: level(entry["monitor"]),
                                       picture: level(entry["picture"]))
            return levels == DisplayLevels() ? nil : levels
        }
    }

    static func storedDisplayLevels(_ levels: [String: DisplayLevels]) -> [String: [String: Double]] {
        levels.mapValues { entry in
            var stored: [String: Double] = [:]
            stored["monitor"] = entry.monitor
            stored["picture"] = entry.picture
            return stored
        }
    }

    /// Extra dimming comes back at its last level, whether it is turned on
    /// again or its display returns, but never as a black picture.
    static let restoredPictureFloor = 0.1
    static let reconnectedPictureFloor = 0.2

    static func restoredPictureLevel(_ saved: Double) -> Double {
        max(min(saved, 1), restoredPictureFloor)
    }

    // MARK: - Brightness keys

    /// The keyboard brightness keys arrive as system-defined events, not key
    /// downs: subtype 8 (auxiliary control buttons) with the key code and
    /// press state packed into data1. Codes 2 and 3 are brightness up and
    /// down; sixteen steps span the whole range, matching the system's own
    /// increments.
    static let brightnessKeyStep = 1.0 / 16.0

    /// How far one press of the brightness keys or the display brightness
    /// shortcuts moves a display. Standard is the system's sixteenth; half
    /// and quarter divide it, and quarter is the step the system itself
    /// takes for Option-Shift.
    enum KeyStep: String, CaseIterable {
        case standard, half, quarter

        static func sanitized(_ raw: String?) -> KeyStep {
            KeyStep(rawValue: raw ?? "") ?? .standard
        }

        var fraction: Double {
            switch self {
            case .standard: return brightnessKeyStep
            case .half: return brightnessKeyStep / 2
            case .quarter: return brightnessKeyStep / 4
            }
        }

        /// A press never moves further than the chosen step. A step that is
        /// already finer, like the system's Option-Shift quarter, stays as is.
        func limited(_ delta: Double) -> Double {
            guard abs(delta) > fraction else { return delta }
            return delta < 0 ? -fraction : fraction
        }

        /// How many of the system's own Option-Shift quarter steps make one
        /// press. Nil when the system's plain step already is the choice.
        var systemQuarterSteps: Int? {
            switch self {
            case .standard: return nil
            case .half: return 2
            case .quarter: return 1
            }
        }
    }

    /// A press this app leaves to the system is sent on as the system's own
    /// quarter steps when a finer step is chosen, so the system still moves
    /// the display and shows its own feedback. A press held with Command,
    /// Control or Option means something else to the system (another
    /// display, Displays settings, its own quarter step) and stays untouched.
    static func systemQuarterSteps(for step: KeyStep, command: Bool, control: Bool,
                                   option: Bool) -> Int? {
        guard !command, !control, !option else { return nil }
        return step.systemQuarterSteps
    }

    /// The two halves of one Option-Shift brightness press, laid out the way
    /// the keyboard sends them: key code and press state in data1, the
    /// state repeated under the Option and Shift flags.
    static func systemQuarterStepHalves(increase: Bool) -> [(data1: Int, flags: UInt)] {
        let keyCode = increase ? 2 : 3
        let optionShift: UInt = 0x80000 | 0x20000
        return [0x0A, 0x0B].map { state in
            ((keyCode << 16) | (state << 8), UInt(state << 8) | optionShift)
        }
    }

    /// Marks the Option-Shift presses this app sends on to the system, so its
    /// own tap lets them through.
    static let systemQuarterStepMarker: Int64 = 0x564F4252 // "VOBR"

    /// One brightness key press sent on as `count` of the system's own
    /// Option-Shift quarter steps, each a press and a release carrying the
    /// marker. Posting is left to the caller.
    static func systemQuarterStepEvents(increase: Bool, count: Int) -> [CGEvent] {
        let halves = systemQuarterStepHalves(increase: increase)
        return (0..<max(0, count)).flatMap { _ in
            halves.compactMap { half -> CGEvent? in
                guard let event = NSEvent.otherEvent(
                    with: .systemDefined, location: .zero,
                    modifierFlags: NSEvent.ModifierFlags(rawValue: half.flags),
                    timestamp: 0, windowNumber: 0, context: nil,
                    subtype: 8, data1: half.data1, data2: -1)?.cgEvent
                else { return nil }
                event.setIntegerValueField(.eventSourceUserData, value: systemQuarterStepMarker)
                return event
            }
        }
    }

    struct BrightnessKeyEvent: Equatable {
        let delta: Double
        let isKeyDown: Bool
        let isRepeat: Bool
    }

    enum BrightnessKeyOwner: Equatable {
        case system
        case app(delta: Double)
    }

    struct BrightnessKeyOwnership {
        private var owners = [Bool: BrightnessKeyOwner]()

        mutating func owner(of press: BrightnessKeyEvent, option: Bool, shift: Bool,
                            commandOrControl: Bool) -> BrightnessKeyOwner {
            let increases = press.delta > 0
            guard press.isKeyDown else { return owners.removeValue(forKey: increases) ?? .system }
            if !press.isRepeat {
                if commandOrControl || (option && !shift) {
                    owners[increases] = .system
                } else {
                    owners[increases] = .app(delta: option ? press.delta / 4 : press.delta)
                }
            }
            return owners[increases] ?? .system
        }
    }

    static func brightnessKeyEvent(subtype: Int, data1: Int) -> BrightnessKeyEvent? {
        guard subtype == 8 else { return nil }
        let raw = UInt32(truncatingIfNeeded: data1)
        let state = Int((raw >> 8) & 0xFF)
        guard state == 10 || state == 11 else { return nil }
        let delta: Double
        switch (raw >> 16) & 0xFFFF {
        case 2: delta = brightnessKeyStep
        case 3: delta = -brightnessKeyStep
        default: return nil
        }
        return BrightnessKeyEvent(delta: delta, isKeyDown: state == 10, isRepeat: (raw & 0x1) != 0)
    }

    static func isKeyboardLightPress(subtype: Int, data1: Int) -> Bool {
        guard subtype == 8 else { return false }
        let raw = UInt32(truncatingIfNeeded: data1)
        // Native illumination up, down and toggle. Key-up is always left alone.
        return (21...23).contains((raw >> 16) & 0xFFFF) && ((raw >> 8) & 0xFF) == 10
    }

    /// Keyboards other than the built-in one do not send brightness as a
    /// media key at all. They send an ordinary key press: either one of the
    /// two dedicated brightness codes, or F14 and F15, which the system
    /// offers as brightness keys in its own keyboard shortcuts whenever an
    /// external keyboard is attached. Measured against the display server:
    /// all four move brightness by the same sixteenth of the range as the
    /// built-in keys.
    enum BrightnessKeyCode {
        static let increase = 144
        static let decrease = 145
        static let functionIncrease = 113
        static let functionDecrease = 107
    }

    /// Cheap enough for the hot path: every keystroke in the session passes
    /// through the tap, and only these four may cost anything more.
    static func isBrightnessKeyCode(_ keyCode: Int) -> Bool {
        keyCode == BrightnessKeyCode.increase || keyCode == BrightnessKeyCode.decrease
            || keyCode == BrightnessKeyCode.functionIncrease
            || keyCode == BrightnessKeyCode.functionDecrease
    }

    static func brightnessFunctionKeyEvent(keyCode: Int,
                                           isKeyDown: Bool,
                                           isRepeat: Bool,
                                           hasModifiers: Bool,
                                           functionKeysAdjustBrightness: Bool) -> BrightnessKeyEvent? {
        // A modified press means something else: the system opens its own
        // display settings, and finer steps are its business too.
        guard !hasModifiers else { return nil }
        let delta: Double
        switch keyCode {
        case BrightnessKeyCode.increase: delta = brightnessKeyStep
        case BrightnessKeyCode.decrease: delta = -brightnessKeyStep
        case BrightnessKeyCode.functionIncrease where functionKeysAdjustBrightness:
            delta = brightnessKeyStep
        case BrightnessKeyCode.functionDecrease where functionKeysAdjustBrightness:
            delta = -brightnessKeyStep
        default: return nil
        }
        return BrightnessKeyEvent(delta: delta, isKeyDown: isKeyDown, isRepeat: isRepeat)
    }

    /// Whether F14 and F15 still mean brightness. The system ships them
    /// switched on, so an absent entry means yes; a user who turned them off
    /// in the system's keyboard shortcuts gets them left alone.
    static func functionKeysAdjustBrightness(symbolicHotKeys: [String: Any]?) -> Bool {
        guard let symbolicHotKeys else { return true }
        for identifier in ["53", "54"] {
            guard let entry = symbolicHotKeys[identifier] as? [String: Any] else { continue }
            if let enabled = entry["enabled"] as? Bool, !enabled { return false }
            if let enabled = entry["enabled"] as? NSNumber, !enabled.boolValue { return false }
        }
        return true
    }

    /// Plain brightness key presses reach the system unless this app answers
    /// them: to follow the pointer, to show its own overlay or the island in
    /// place of the system's, or to take a finer step. Only then is their
    /// keystroke tap worth it.
    static func answersPlainBrightnessKeys(followsPointer: Bool, overlayReplacesNative: Bool,
                                           finerSteps: Bool) -> Bool {
        followsPointer || overlayReplacesNative || finerSteps
    }

    /// The display a plain brightness key moves: the one under the pointer
    /// when the pointer decides, otherwise the one the system's keys move.
    static func plainKeyTarget(followsPointer: Bool, pointerDisplay: UInt32?, systemTarget: UInt32?) -> UInt32? {
        followsPointer ? pointerDisplay : systemTarget
    }

    static func shortcutDisplay(followsPointer: Bool, pointerDisplay: UInt32?,
                                primaryDisplay: UInt32, eligible: Set<UInt32>) -> UInt32? {
        let target = followsPointer ? pointerDisplay : primaryDisplay
        guard let target, eligible.contains(target) else { return nil }
        return target
    }

    static func steppedBrightness(_ current: Double, delta: Double) -> Double {
        min(max(current + delta, 0), 1)
    }

    /// The change the system's easing call needs to bring a display from the
    /// level it reports to `target`: that call moves the level by an amount,
    /// not to one. Nil when the reported level is not a real one or the
    /// display is already there, and the level is written directly instead.
    static func easedBrightnessChange(to target: Double, from reported: Float) -> Float? {
        guard target.isFinite, reported.isFinite, reported >= 0, reported <= 1 else { return nil }
        let change = Float(min(max(target, 0), 1)) - reported
        return change == 0 ? nil : change
    }

    /// Whether an eased step left the display at the level it asked for. The
    /// system reports the new level as soon as it accepts the change, so a
    /// display that ignored it still reports the old one.
    static func easedBrightnessLanded(on target: Double, reported: Float) -> Bool {
        reported.isFinite && abs(Double(reported) - target) < 0.001
    }

    /// Whether a brightness key press aimed at a system-routed display is
    /// stepped by the app instead of left to the system. The
    /// system's own key handling only ever moves its native target, so a
    /// press the pointer routes to any other display (an Apple pipeline
    /// external monitor, or any display in clamshell mode) has to be stepped
    /// here or it lands on the wrong screen. The built-in panel keeps the
    /// native handling and its animation unless the overlay replaces it.
    static func stepsSystemRoutedDisplay(followsPointer: Bool,
                                         displayIsBuiltIn: Bool,
                                         overlayReplacesNative: Bool) -> Bool {
        if followsPointer, !displayIsBuiltIn { return true }
        return overlayReplacesNative
    }

    /// Whether this app shows a brightness change in place of the system:
    /// with its overlay when that option is on, or in the island while the
    /// island shows notices. An island hidden until hover or away in full
    /// screen shows none, so the key keeps the system's own feedback rather
    /// than bringing back the overlay its option turned off.
    static func overlayReplacesNative(overlayEnabled: Bool, islandRoutes: Bool,
                                      islandShowsNotices: Bool) -> Bool {
        overlayEnabled || (islandRoutes && islandShowsNotices)
    }

    /// Sixteen segments match the system brightness steps. A non-zero value
    /// keeps at least one segment visible while exact zero stays empty.
    static func filledBrightnessSegments(_ brightness: Double) -> Int {
        let clamped = min(max(brightness, 0), 1)
        guard clamped > 0 else { return 0 }
        return min(Int((clamped * 16).rounded(.up)), 16)
    }

    /// Whole percentage used by the brightness overlay.
    static func wholePercent(_ brightness: Double) -> Int {
        guard brightness.isFinite else { return 0 }
        return Int((min(max(brightness, 0), 1) * 100).rounded())
    }

    /// DDC value to the 0...1 slider scale.
    /// Whether a remembered brightness can still be stepped from, or the
    /// monitor has to be asked first. A value the app itself just wrote is
    /// true; one that has been sitting around is only a guess, because the
    /// monitor has buttons of its own.
    static func trustsRememberedLevel(lastKnownAt: Date?,
                                      now: Date,
                                      window: TimeInterval) -> Bool {
        guard let lastKnownAt else { return false }
        let age = now.timeIntervalSince(lastKnownAt)
        return age >= 0 && age < window
    }

    static func normalized(current: UInt16, maximum: UInt16) -> Double {
        let ceiling = sanitizedMaximum(maximum)
        return min(max(Double(current) / Double(ceiling), 0), 1)
    }

    /// Slider value to the display's own scale, rounded to the nearest step.
    static func deviceValue(for normalized: Double, maximum: UInt16) -> UInt16 {
        let ceiling = sanitizedMaximum(maximum)
        let clamped = min(max(normalized, 0), 1)
        return UInt16((clamped * Double(ceiling)).rounded())
    }

    // MARK: - Display to service matching

    /// What CoreGraphics knows about a display, for scoring against an
    /// IORegistry service candidate.
    struct DisplayIdentity {
        var vendorID: Int64?
        var productID: Int64?
        var weekOfManufacture: Int64?
        var yearOfManufacture: Int64?
        var horizontalImageSize: Int64?
        var verticalImageSize: Int64?
        var ioDisplayLocation: String?
        var productName: String?
        var serialNumber: Int64?
    }

    /// What the IORegistry walk collected for one external service.
    struct ServiceIdentity {
        var edidUUID = ""
        var ioDisplayLocation = ""
        var productName = ""
        var serialNumber: Int64 = 0
        var ordinal = 0
    }

    /// The EDID UUID embeds identity fields at fixed positions; each one that
    /// matches the display scores a point, and the IORegistry path match is
    /// decisive on its own. Zero means the pair is unrelated.
    static func matchScore(service: ServiceIdentity, display: DisplayIdentity) -> Int {
        var score = 0
        func uuidChunk(at location: Int) -> String {
            String(service.edidUUID.prefix(location + 4).suffix(4))
        }
        if let vendor = display.vendorID, vendor > 0 {
            let key = String(format: "%04X", UInt16(clamping: vendor))
            if key != "0000", key == uuidChunk(at: 0) { score += 1 }
        }
        if let product = display.productID, product > 0 {
            let value = UInt16(clamping: product)
            let key = String(format: "%02X%02X", UInt8(value & 0xFF), UInt8(value >> 8))
            if key != "0000", key == uuidChunk(at: 4) { score += 1 }
        }
        if let week = display.weekOfManufacture, let year = display.yearOfManufacture, year >= 1990 {
            let key = String(format: "%02X%02X",
                             UInt8(clamping: week),
                             UInt8(clamping: year - 1990))
            if key != "0000", key == uuidChunk(at: 19) { score += 1 }
        }
        if let horizontal = display.horizontalImageSize, let vertical = display.verticalImageSize {
            let key = String(format: "%02X%02X",
                             UInt8(clamping: horizontal / 10),
                             UInt8(clamping: vertical / 10))
            if key != "0000", key == uuidChunk(at: 30) { score += 1 }
        }
        if !service.ioDisplayLocation.isEmpty, service.ioDisplayLocation == display.ioDisplayLocation {
            score += 10
        }
        if !service.productName.isEmpty,
           service.productName.lowercased() == display.productName?.lowercased() {
            score += 1
        }
        if service.serialNumber != 0, service.serialNumber == display.serialNumber {
            score += 1
        }
        return score
    }

    /// Whether a service and a display carry the same non-empty IORegistry
    /// location. The location names the connection itself, the one thing
    /// two identical monitors cannot share; an empty location on either
    /// side says nothing.
    static func sharesLocation(service: ServiceIdentity, display: DisplayIdentity) -> Bool {
        !service.ioDisplayLocation.isEmpty
            && service.ioDisplayLocation == (display.ioDisplayLocation ?? "")
    }

    /// One display-service candidate pair with everything the phased
    /// matcher needs: the combined score, and whether both sides name the
    /// same connection.
    struct DisplayServicePair: Equatable {
        let displayIndex: Int
        let serviceOrdinal: Int
        let score: Int
        let sameLocation: Bool
    }

    /// How one settled pairing was decided, so the rebuild can narrate it.
    enum ServiceMatchBasis: Equatable {
        /// Exact IORegistry location on both sides.
        case location
        /// Strictly dominant score among the participants still free.
        case score
        /// The only display and the only service left without a match.
        case exclusion
    }

    /// One settled display-service pairing.
    struct ServiceMatch: Equatable {
        let displayIndex: Int
        let serviceOrdinal: Int
        let basis: ServiceMatchBasis
    }

    /// The phased matcher's whole result: the pairings, keyed by display
    /// index, and the displays the matcher refused to guess for.
    struct ServiceAssignment: Equatable {
        let matches: [Int: ServiceMatch]
        let ambiguousDisplayIndices: Set<Int>
    }

    /// Display-to-service matching in phases, so identical monitors never
    /// receive each other's service by the order of a sort.
    ///
    /// Location first: a pair whose sides carry the same non-empty
    /// IORegistry location settles before anything else, because the
    /// location names the connection. The residual settles by score, and a
    /// pair settles only while it strictly dominates every still-free
    /// alternative involving the same display or the same service; a
    /// material tie leaves the displays it reaches without a service
    /// rather than guessing which twin is which. Last, one display and one
    /// service left over can only belong to each other, which also keeps
    /// the classic single display and single service working when EDID
    /// data is too sparse to score at all.
    ///
    /// Each display and each service is used at most once, and zero-score
    /// pairs never match outside that final exclusion.
    static func assignServices(pairs: [DisplayServicePair]) -> ServiceAssignment {
        var matches: [Int: ServiceMatch] = [:]
        var takenServices = Set<Int>()
        var tiedDisplays = Set<Int>()

        func isFree(_ pair: DisplayServicePair) -> Bool {
            matches[pair.displayIndex] == nil && !takenServices.contains(pair.serviceOrdinal)
        }

        /// What the still-free alternatives involving the same display or
        /// the same service say about this pair: a strictly better one
        /// makes it wait for its turn, an equal one is the material tie no
        /// order of sort may resolve.
        func freeAlternatives(_ pair: DisplayServicePair) -> (better: Bool, tied: Bool) {
            var better = false
            var tied = false
            for other in pairs
            where other.displayIndex == pair.displayIndex
                || other.serviceOrdinal == pair.serviceOrdinal {
                guard other != pair, isFree(other) else { continue }
                if other.score > pair.score { better = true }
                if other.score == pair.score { tied = true }
            }
            return (better, tied)
        }

        func settle(_ pair: DisplayServicePair, basis: ServiceMatchBasis) {
            guard pair.score > 0, isFree(pair) else { return }
            let alternatives = freeAlternatives(pair)
            guard !alternatives.better else { return }
            guard !alternatives.tied else {
                // The pair sits in a tie cycle: mark every display the
                // cycle reaches, so the ones still unmatched at the end
                // surface as ambiguous instead of taking a blind match.
                tiedDisplays.insert(pair.displayIndex)
                for other in pairs
                where other.score == pair.score
                    && (other.displayIndex == pair.displayIndex
                        || other.serviceOrdinal == pair.serviceOrdinal) {
                    tiedDisplays.insert(other.displayIndex)
                }
                return
            }
            matches[pair.displayIndex] = ServiceMatch(displayIndex: pair.displayIndex,
                                                      serviceOrdinal: pair.serviceOrdinal,
                                                      basis: basis)
            takenServices.insert(pair.serviceOrdinal)
            tiedDisplays.remove(pair.displayIndex)
        }

        // A total order, so an unstable sort cannot change the outcome.
        let ranked = pairs
            .filter { $0.score > 0 }
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                if $0.displayIndex != $1.displayIndex { return $0.displayIndex < $1.displayIndex }
                return $0.serviceOrdinal < $1.serviceOrdinal
            }

        for pair in ranked where pair.sameLocation {
            settle(pair, basis: .location)
        }
        while true {
            let matchedBefore = matches.count
            for pair in ranked {
                settle(pair, basis: .score)
            }
            if matches.count == matchedBefore { break }
        }

        // Exclusion: with one display and one service left free there is
        // no alternative left to cross with, and the leftover service can
        // only belong to the leftover display. This also carries the
        // sparse-EDID singletons the old one-to-one fallback covered.
        let freeDisplays = Set(pairs.map(\.displayIndex)).filter { matches[$0] == nil }
        let freeServices = Set(pairs.map(\.serviceOrdinal)).subtracting(takenServices)
        if freeDisplays.count == 1, let displayIndex = freeDisplays.first,
           freeServices.count == 1, let serviceOrdinal = freeServices.first,
           pairs.contains(where: { $0.displayIndex == displayIndex
                                   && $0.serviceOrdinal == serviceOrdinal }) {
            matches[displayIndex] = ServiceMatch(displayIndex: displayIndex,
                                                 serviceOrdinal: serviceOrdinal,
                                                 basis: .exclusion)
            takenServices.insert(serviceOrdinal)
        }

        return ServiceAssignment(matches: matches,
                                 ambiguousDisplayIndices:
                                     Set(tiedDisplays.filter { matches[$0] == nil }))
    }
}
