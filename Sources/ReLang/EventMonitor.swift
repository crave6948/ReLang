import AppKit
@preconcurrency import ApplicationServices
@preconcurrency import Carbon
@preconcurrency import CoreGraphics
import Foundation

/// Monitors global keyboard and mouse events via CGEventTap, records printable
/// keystrokes into TypingBuffer, and triggers replay on Caps Lock double-tap.
@MainActor
final class EventMonitor {
    private static let systemDefinedEventType = CGEventType(rawValue: 14)! // NX_SYSDEFINED
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var buffer = TypingBuffer()
    private var doubleTapDetector = DoubleTapDetector()
    private var capsLockFilter = CapsLockTapFilter()
    private let switcher = InputSourceSwitcher()
    private let replayer = KeystrokeReplayer()
    private var isReplaying = false
    private(set) var isHUDActive = false
    private var inputSourceObserver: NSObjectProtocol?

    var shouldIgnoreMouseClickAtScreenPoint: ((NSPoint) -> Bool)?
    var onStateChange: ((String?) -> Void)?
    var onHUDRequested: (([HUDWordItem], Set<Int>) -> Void)?
    var onHUDConfirmKey: (() -> Void)?
    var onHUDDismissRequested: (() -> Void)?

    var currentBuffer: TypingBuffer { buffer }
    var currentlyReplaying: Bool { isReplaying }
    var isCapsLockPhysicallyDown: Bool { capsLockFilter.isPhysicallyDown }
    var lastCapsLockDelta: TimeInterval? { doubleTapDetector.lastDelta }

    func activeInputSourceID() -> String? {
        switcher.currentInputSourceID()
    }

    var isEnabled: Bool = true {
        didSet {
            if !isEnabled {
                clearBuffer(reason: "Paused")
            } else {
                onStateChange?("Resumed")
            }
        }
    }

    var isRunning: Bool {
        eventTap != nil
    }

    static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    @discardableResult
    func start() -> Bool {
        if eventTap != nil {
            return true
        }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
            | (1 << Self.systemDefinedEventType.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { proxy, type, event, refcon in
            guard let refcon else {
                return Unmanaged.passUnretained(event)
            }
            let monitor = Unmanaged<EventMonitor>.fromOpaque(refcon).takeUnretainedValue()
            return MainActor.assumeIsolated {
                monitor.handleEvent(proxy: proxy, type: type, event: event)
            }
        }

        let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: userInfo
        ) ?? CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: userInfo
        )

        guard let tap else {
            return false
        }

        capsLockFilter = CapsLockTapFilter()

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source

        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isReplaying else { return }
                self.onStateChange?(nil)
            }
        }

        return true
    }

    func stop() {
        if let observer = inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            inputSourceObserver = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        clearBuffer()
    }

    func clearBuffer(reason: String? = nil) {
        if isHUDActive {
            isHUDActive = false
            onHUDDismissRequested?()
        }
        let wasEmpty = buffer.isEmpty
        buffer.clear()
        doubleTapDetector.reset()
        let eventMessage: String? = (!wasEmpty || reason != nil)
            ? (reason.map { "Buffer cleared (\($0))" } ?? "Buffer cleared")
            : nil
        onStateChange?(eventMessage)
    }

    func confirmHUDSelection(_ selectedIndices: Set<Int>) {
        isHUDActive = false
        guard let plan = buffer.conversionPlan(forSelectedGroupIndices: selectedIndices) else {
            onStateChange?("HUD confirm ignored (no selection)")
            return
        }
        onStateChange?("HUD confirm → Replay (⌫\(plan.backspaceCount))")
        triggerReplay(plan: plan)
    }

    func cancelHUDSelection() {
        guard isHUDActive else { return }
        isHUDActive = false
        onStateChange?("HUD cancelled")
    }

    private func handleEvent(
        proxy: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        // Ignore synthetic events injected by KeystrokeReplayer.
        if event.getIntegerValueField(.eventSourceUserData) == KeystrokeReplayer.syntheticEventTag {
            return Unmanaged.passUnretained(event)
        }

        // Always update Caps Lock physical key state (even during replay) so key-up is never missed.
        if type == .flagsChanged {
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if keyCode == UInt16(kVK_CapsLock) {
                let now = ProcessInfo.processInfo.systemUptime
                let wasDown = capsLockFilter.isPhysicallyDown
                let didRelease = capsLockFilter.registerFlagsChanged(rawFlags: event.flags.rawValue, at: now)
                if didRelease, isEnabled, !isReplaying {
                    handleCapsLockRelease(at: now)
                } else if capsLockFilter.isPhysicallyDown != wasDown {
                    onStateChange?(nil)
                }
            }
            return Unmanaged.passUnretained(event)
        }

        if type == Self.systemDefinedEventType {
            if let nsEvent = NSEvent(cgEvent: event),
               nsEvent.type == .systemDefined,
               nsEvent.subtype.rawValue == 8 // NX_SUBTYPE_AUX_CONTROL_BUTTONS
            {
                let keyType = (nsEvent.data1 & 0xFFFF_0000) >> 16
                let keyFlags = (nsEvent.data1 & 0x0000_FF00) >> 8
                if keyType == 4 { // NX_KEYTYPE_CAPS_LOCK
                    let now = ProcessInfo.processInfo.systemUptime
                    let wasDown = capsLockFilter.isPhysicallyDown
                    let didRelease: Bool
                    if keyFlags == 0x0A { // NX_KEYDOWN
                        didRelease = capsLockFilter.registerSystemDefined(isKeyDown: true, at: now)
                    } else if keyFlags == 0x0B { // NX_KEYUP
                        didRelease = capsLockFilter.registerSystemDefined(isKeyDown: false, at: now)
                    } else {
                        didRelease = false
                    }
                    if didRelease, isEnabled, !isReplaying {
                        handleCapsLockRelease(at: now)
                    } else if capsLockFilter.isPhysicallyDown != wasDown {
                        onStateChange?(nil)
                    }
                }
            }
            return Unmanaged.passUnretained(event)
        }

        guard isEnabled, !isReplaying else {
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .leftMouseDown, .rightMouseDown:
            if shouldIgnoreMouseClickAtScreenPoint?(NSEvent.mouseLocation) == true {
                return Unmanaged.passUnretained(event)
            }
            clearBuffer(reason: "Mouse click")

        case .keyDown:
            let flags = event.flags
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))

            if isHUDActive {
                if keyCode == UInt16(kVK_Return) || keyCode == UInt16(kVK_ANSI_KeypadEnter) {
                    onHUDConfirmKey?()
                    return nil
                }
                if keyCode == UInt16(kVK_Escape) {
                    isHUDActive = false
                    onHUDDismissRequested?()
                    onStateChange?("HUD cancelled (Esc)")
                    return nil
                }
                // User resumed typing: dismiss HUD and handle the keystroke normally.
                isHUDActive = false
                onHUDDismissRequested?()
            }

            // Ignore and invalidate buffer when non-Shift modifiers (Cmd/Ctrl/Opt/Fn/Help) are held.
            if flags.contains(.maskCommand)
                || flags.contains(.maskControl)
                || flags.contains(.maskAlternate)
                || flags.contains(.maskSecondaryFn)
                || flags.contains(.maskHelp)
            {
                clearBuffer(reason: "Modifier shortcut")
                return Unmanaged.passUnretained(event)
            }

            if keyCode == UInt16(kVK_Delete) {
                buffer.backspace()
                onStateChange?(nil)
            } else if Self.printableKeyCodes.contains(keyCode) {
                let isShifted = flags.contains(.maskShift)
                let keystroke = RecordedKeystroke(keyCode: keyCode, isShifted: isShifted)
                let sourceID = switcher.detectInputSourceID(from: event)
                buffer.append(keystroke, inputSourceID: sourceID)
                onStateChange?(nil)
            } else {
                clearBuffer(reason: "Navigation/non-printable key (#\(keyCode))")
            }

        default:
            break
        }

        return Unmanaged.passUnretained(event)
    }

    private func handleCapsLockRelease(at timestamp: TimeInterval) {
        let triggered = doubleTapDetector.recordTap(at: timestamp)
        let deltaLabel = doubleTapDetector.lastDelta.map { " (Δ \(Int(($0 * 1000.0).rounded()))ms)" } ?? ""

        if triggered {
            if isHUDActive {
                isHUDActive = false
                onHUDDismissRequested?()
                onStateChange?("CapsLock UP\(deltaLabel) → HUD dismissed")
            } else if let items = buildHUDItems() {
                let defaultSelected = buffer.defaultHUDSelectedGroupIndices()
                isHUDActive = true
                onStateChange?("CapsLock UP\(deltaLabel) → Open HUD (\(items.count) groups)")
                onHUDRequested?(items, defaultSelected)
            } else {
                onStateChange?("CapsLock UP\(deltaLabel)")
            }
        } else {
            onStateChange?("CapsLock UP\(deltaLabel)")
        }
    }

    private func buildHUDItems() -> [HUDWordItem]? {
        guard buffer.groups.contains(where: { !$0.keystrokes.isEmpty }) else {
            return nil
        }
        return buffer.groups.enumerated().map { idx, group in
            let sourceID = group.inputSourceID
            let targetID = switcher.targetInputSourceID(from: sourceID)
            let originalText = switcher.translateString(group.keystrokes, forSourceID: sourceID)
            let convertedText = switcher.translateString(group.keystrokes, forSourceID: targetID)
            return HUDWordItem(
                groupIndex: idx,
                originalText: originalText,
                convertedText: convertedText,
                sourceName: KeyCodeLabel.shortSourceName(sourceID),
                targetSourceName: KeyCodeLabel.shortSourceName(targetID),
                trailingSpaceCount: group.trailingSpaces.count,
                isSelectable: !group.keystrokes.isEmpty
            )
        }
    }

    private func triggerReplay(plan: ConversionPlan) {
        isReplaying = true
        onStateChange?(nil)
        replayer.replay(
            plan: plan,
            prepareSegment: { [weak self] segment in
                guard let self else {
                    return (nil, Array(repeating: nil, count: segment.keystrokes.count))
                }
                let targetID = segment.shouldSwitch
                    ? self.switcher.switchLanguage(from: segment.sourceID)
                    : self.switcher.selectInputSource(id: segment.sourceID)
                let unicodePerKey = segment.keystrokes.map { self.switcher.translate($0, forSourceID: targetID) }
                return (targetID, unicodePerKey)
            },
            finalizeLanguage: { [weak self] finalID in
                _ = self?.switcher.selectInputSource(id: finalID)
            },
            completion: { [weak self] resolvedSourceIDs in
                guard let self else { return }
                self.buffer.applyConversion(plan, resolvedSourceIDs: resolvedSourceIDs)
                self.isReplaying = false
                let targets = resolvedSourceIDs.map { KeyCodeLabel.shortSourceName($0) }.joined(separator: ",")
                self.onStateChange?("Replay complete → \(targets)")
            }
        )
    }

    private static let printableKeyCodes: Set<UInt16> = [
        // Letters
        UInt16(kVK_ANSI_A), UInt16(kVK_ANSI_B), UInt16(kVK_ANSI_C), UInt16(kVK_ANSI_D),
        UInt16(kVK_ANSI_E), UInt16(kVK_ANSI_F), UInt16(kVK_ANSI_G), UInt16(kVK_ANSI_H),
        UInt16(kVK_ANSI_I), UInt16(kVK_ANSI_J), UInt16(kVK_ANSI_K), UInt16(kVK_ANSI_L),
        UInt16(kVK_ANSI_M), UInt16(kVK_ANSI_N), UInt16(kVK_ANSI_O), UInt16(kVK_ANSI_P),
        UInt16(kVK_ANSI_Q), UInt16(kVK_ANSI_R), UInt16(kVK_ANSI_S), UInt16(kVK_ANSI_T),
        UInt16(kVK_ANSI_U), UInt16(kVK_ANSI_V), UInt16(kVK_ANSI_W), UInt16(kVK_ANSI_X),
        UInt16(kVK_ANSI_Y), UInt16(kVK_ANSI_Z),
        // Numbers
        UInt16(kVK_ANSI_0), UInt16(kVK_ANSI_1), UInt16(kVK_ANSI_2), UInt16(kVK_ANSI_3),
        UInt16(kVK_ANSI_4), UInt16(kVK_ANSI_5), UInt16(kVK_ANSI_6), UInt16(kVK_ANSI_7),
        UInt16(kVK_ANSI_8), UInt16(kVK_ANSI_9),
        // Punctuation & symbols
        UInt16(kVK_ANSI_Grave), UInt16(kVK_ANSI_Minus), UInt16(kVK_ANSI_Equal),
        UInt16(kVK_ANSI_LeftBracket), UInt16(kVK_ANSI_RightBracket), UInt16(kVK_ANSI_Backslash),
        UInt16(kVK_ANSI_Semicolon), UInt16(kVK_ANSI_Quote),
        UInt16(kVK_ANSI_Comma), UInt16(kVK_ANSI_Period), UInt16(kVK_ANSI_Slash),
        UInt16(kVK_ISO_Section),
        // Space
        UInt16(kVK_Space),
        // Keypad
        UInt16(kVK_ANSI_Keypad0), UInt16(kVK_ANSI_Keypad1), UInt16(kVK_ANSI_Keypad2),
        UInt16(kVK_ANSI_Keypad3), UInt16(kVK_ANSI_Keypad4), UInt16(kVK_ANSI_Keypad5),
        UInt16(kVK_ANSI_Keypad6), UInt16(kVK_ANSI_Keypad7), UInt16(kVK_ANSI_Keypad8),
        UInt16(kVK_ANSI_Keypad9), UInt16(kVK_ANSI_KeypadDecimal), UInt16(kVK_ANSI_KeypadMultiply),
        UInt16(kVK_ANSI_KeypadPlus), UInt16(kVK_ANSI_KeypadDivide), UInt16(kVK_ANSI_KeypadMinus),
        UInt16(kVK_ANSI_KeypadEquals),
    ]
}
