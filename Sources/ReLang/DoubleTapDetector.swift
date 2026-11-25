import Foundation

/// Pure state machine that detects two Caps Lock taps within a threshold,
/// with a post-trigger cooldown to prevent a third tap from re-triggering.
struct DoubleTapDetector: Sendable {
    let threshold: TimeInterval
    let cooldown: TimeInterval

    private var lastTapTime: TimeInterval?
    private var cooldownUntil: TimeInterval = -.infinity
    private(set) var lastDelta: TimeInterval?

    init(threshold: TimeInterval = 0.25, cooldown: TimeInterval = 0.0) {
        self.threshold = threshold
        self.cooldown = cooldown
    }

    /// Records a tap at `timestamp` (in seconds, e.g. monotonic uptime).
    /// Returns `true` when a double-tap is detected.
    mutating func recordTap(at timestamp: TimeInterval) -> Bool {
        if cooldown > 0, timestamp < cooldownUntil {
            return false
        }

        if let previous = lastTapTime {
            let delta = timestamp - previous
            lastDelta = delta
            if delta >= 0 && delta <= threshold {
                lastTapTime = nil
                if cooldown > 0 {
                    cooldownUntil = timestamp + cooldown
                }
                return true
            }
        } else {
            lastDelta = nil
        }

        lastTapTime = timestamp
        return false
    }

    mutating func reset() {
        lastTapTime = nil
        cooldownUntil = -.infinity
        lastDelta = nil
    }
}

/// Filters Caps Lock events so a tap is emitted ONLY on physical key release (key-up),
/// never on key press (key-down). Supports both `.flagsChanged` (`NX_ALPHASHIFT_STATELESS_MASK`)
/// and `NX_SYSDEFINED` (`NX_KEYTYPE_CAPS_LOCK`) with deduplication when macOS emits both.
struct CapsLockTapFilter: Sendable {
    static let statelessMask: UInt64 = 0x0100_0000 // NX_ALPHASHIFT_STATELESS_MASK
    private static let dedupeWindow: TimeInterval = 0.030

    private(set) var isStatelessDown: Bool = false
    private(set) var isSysDefinedDown: Bool = false
    private var lastReleaseTime: TimeInterval = -.infinity

    var isPhysicallyDown: Bool { isStatelessDown || isSysDefinedDown }

    /// Processes `.flagsChanged` for `kVK_CapsLock`.
    /// Returns `true` iff this event is a physical key release (`statelessDown`: `true -> false`).
    mutating func registerFlagsChanged(rawFlags: UInt64, at timestamp: TimeInterval) -> Bool {
        let statelessDown = (rawFlags & Self.statelessMask) != 0
        guard statelessDown != isStatelessDown else {
            return false
        }
        isStatelessDown = statelessDown
        if statelessDown {
            return false
        }
        return recordReleaseIfUnique(at: timestamp)
    }

    /// Processes `NX_SYSDEFINED` (`NX_SUBTYPE_AUX_CONTROL_BUTTONS`, `NX_KEYTYPE_CAPS_LOCK`).
    /// Returns `true` iff this event is a physical key release (`isKeyDown`: `true -> false`).
    mutating func registerSystemDefined(isKeyDown: Bool, at timestamp: TimeInterval) -> Bool {
        guard isKeyDown != isSysDefinedDown else {
            return false
        }
        isSysDefinedDown = isKeyDown
        if isKeyDown {
            return false
        }
        return recordReleaseIfUnique(at: timestamp)
    }

    private mutating func recordReleaseIfUnique(at timestamp: TimeInterval) -> Bool {
        if timestamp - lastReleaseTime < Self.dedupeWindow {
            return false
        }
        lastReleaseTime = timestamp
        return true
    }

    mutating func reset() {
        isStatelessDown = false
        isSysDefinedDown = false
        lastReleaseTime = -.infinity
    }
}
