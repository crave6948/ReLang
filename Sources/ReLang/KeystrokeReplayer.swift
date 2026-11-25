import Carbon
import CoreGraphics
import Foundation

/// Sends synthetic Backspaces, switches the keyboard input source via Carbon TIS,
/// and replays recorded physical keystrokes with translated Unicode characters.
final class KeystrokeReplayer: @unchecked Sendable {
    /// Magic userData tag attached to every CGEvent emitted by ReLang ("RELANG").
    static let syntheticEventTag: Int64 = 0x5245_4C41_4E47

    private let queue = DispatchQueue(label: "com.relang.replayer", qos: .userInteractive)

    /// Executes a `ConversionPlan`: deletes `plan.backspaceCount` characters,
    /// switches input source per segment, and replays each keystroke with its
    /// system-translated Unicode characters.
    func replay(
        plan: ConversionPlan,
        prepareSegment: @escaping @MainActor (ConversionPlan.Segment) -> (targetSourceID: String?, unicodePerKey: [[UniChar]?]),
        finalizeLanguage: @escaping @MainActor (String?) -> Void,
        completion: @escaping @MainActor ([String?]) -> Void
    ) {
        guard plan.backspaceCount > 0, !plan.segments.isEmpty else {
            DispatchQueue.main.async { completion([]) }
            return
        }

        queue.async {
            // Wait 60ms so macOS's native Caps Lock Tap 2 language toggle settles completely first.
            Thread.sleep(forTimeInterval: 0.060)

            // 1. Delete characters from the cursor back to the start of the target word.
            let deleteKeyCode = CGKeyCode(kVK_Delete)
            for _ in 0..<plan.backspaceCount {
                Self.postKey(keyCode: deleteKeyCode, flags: [], unicodeChars: nil)
                Thread.sleep(forTimeInterval: 0.002)
            }

            // 2. Switch language and replay each segment using translated Unicode characters.
            var activeSourceID: String?
            var resolvedIDs: [String?] = []
            resolvedIDs.reserveCapacity(plan.segments.count)

            for (index, segment) in plan.segments.enumerated() {
                let prepared = DispatchQueue.main.sync {
                    prepareSegment(segment)
                }
                resolvedIDs.append(prepared.targetSourceID)

                if index == 0 || prepared.targetSourceID != activeSourceID {
                    Thread.sleep(forTimeInterval: 0.045)
                    activeSourceID = prepared.targetSourceID
                }

                for (keystroke, unicodeChars) in zip(segment.keystrokes, prepared.unicodePerKey) {
                    let flags: CGEventFlags = keystroke.isShifted ? .maskShift : []
                    Self.postKey(
                        keyCode: CGKeyCode(keystroke.keyCode),
                        flags: flags,
                        unicodeChars: unicodeChars
                    )
                    Thread.sleep(forTimeInterval: 0.003)
                }
            }

            if let finalID = resolvedIDs.last ?? nil {
                Thread.sleep(forTimeInterval: 0.020)
                DispatchQueue.main.sync {
                    finalizeLanguage(finalID)
                }
            }

            DispatchQueue.main.async {
                completion(resolvedIDs)
            }
        }
    }

    private static func postKey(
        keyCode: CGKeyCode,
        flags: CGEventFlags,
        unicodeChars: [UniChar]?
    ) {
        guard
            let keyDown = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true),
            let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false)
        else {
            return
        }

        if var chars = unicodeChars, !chars.isEmpty {
            keyDown.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
            keyUp.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
        }

        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
        keyUp.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
