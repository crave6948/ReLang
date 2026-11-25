@preconcurrency import Carbon
import CoreGraphics
import Foundation

/// Wraps Carbon TIS APIs to inspect, switch, and translate macOS keyboard input sources.
/// Must be called on the main thread (Carbon TIS is main-thread-only).
@MainActor
struct InputSourceSwitcher {
    struct KeyboardSource {
        let id: String
        let languages: [String]
        let source: TISInputSource

        var isThai: Bool {
            languages.contains { $0.lowercased().hasPrefix("th") }
                || id.localizedCaseInsensitiveContains("thai")
        }

        var isEnglish: Bool {
            languages.contains { $0.lowercased().hasPrefix("en") }
                || id.localizedCaseInsensitiveContains("abc")
                || id.localizedCaseInsensitiveContains(".us")
        }
    }

    func currentInputSourceID() -> String? {
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return nil
        }
        return Self.stringProperty(current, key: kTISPropertyInputSourceID)
    }

    /// Detects the active input source ID from the actual character produced by an incoming CGEvent,
    /// falling back to `currentInputSourceID()`.
    func detectInputSourceID(from event: CGEvent) -> String? {
        var chars = [UniChar](repeating: 0, count: 4)
        var length: Int = 0
        event.keyboardGetUnicodeString(
            maxStringLength: chars.count,
            actualStringLength: &length,
            unicodeString: &chars
        )

        if length > 0 {
            let sources = enabledKeyboardSources()
            for i in 0..<length {
                let u = chars[i]
                if (0x0E00...0x0E7F).contains(u), let thai = sources.first(where: \.isThai) {
                    return thai.id
                }
                if (0x0041...0x005A).contains(u) || (0x0061...0x007A).contains(u),
                   let eng = sources.first(where: \.isEnglish)
                {
                    return eng.id
                }
            }
        }
        return currentInputSourceID()
    }

    /// Unconditionally selects the input source with `id` via Carbon TIS.
    /// Returns the resolved target input source ID.
    @discardableResult
    func selectInputSource(id: String?) -> String? {
        let currentID = currentInputSourceID()
        guard let id else { return currentID }
        let sources = enabledKeyboardSources()
        if let match = sources.first(where: { $0.id == id }) {
            TISSelectInputSource(match.source)
            return match.id
        }
        return currentID
    }

    /// Resolves the target input source ID when switching from `originSourceID`
    /// without changing the active macOS input source.
    func targetInputSourceID(from originSourceID: String? = nil) -> String? {
        let sources = enabledKeyboardSources()
        guard !sources.isEmpty else { return nil }
        return resolveTargetSource(from: originSourceID, in: sources)?.id ?? currentInputSourceID()
    }

    /// Unconditionally switches between English and Thai relative to `originSourceID`
    /// (or the current source) via `TISSelectInputSource`.
    @discardableResult
    func switchLanguage(from originSourceID: String? = nil) -> String? {
        let sources = enabledKeyboardSources()
        guard !sources.isEmpty else { return nil }

        let currentID = currentInputSourceID()
        guard let destination = resolveTargetSource(from: originSourceID, in: sources) else {
            return currentID
        }

        TISSelectInputSource(destination.source)
        return destination.id
    }

    /// Translates a sequence of keystrokes into a preview string using the specified input source layout.
    func translateString(_ keystrokes: [RecordedKeystroke], forSourceID sourceID: String?) -> String {
        keystrokes.map { keystroke in
            if keystroke.isSpace {
                return " "
            }
            if let units = translate(keystroke, forSourceID: sourceID), !units.isEmpty {
                return String(utf16CodeUnits: units, count: units.count)
            }
            return KeyCodeLabel.label(for: keystroke)
        }.joined()
    }

    private func resolveTargetSource(from originSourceID: String?, in sources: [KeyboardSource]) -> KeyboardSource? {
        let currentID = currentInputSourceID()
        let referenceID = originSourceID ?? currentID
        let referenceSource = sources.first { $0.id == referenceID }

        let target: KeyboardSource?
        if let ref = referenceSource {
            if ref.isThai {
                target = sources.first { $0.isEnglish }
            } else if ref.isEnglish {
                target = sources.first { $0.isThai }
            } else {
                target = nextSource(after: ref.id, in: sources)
            }
        } else {
            target = nextSource(after: referenceID, in: sources)
        }

        return target ?? nextSource(after: referenceID, in: sources)
    }

    /// Translates a physical `(keyCode, isShifted)` directly using the system `TISInputSource`'s
    /// `kTISPropertyUnicodeKeyLayoutData` via `UCKeyTranslate`.
    func translate(_ keystroke: RecordedKeystroke, forSourceID sourceID: String?) -> [UniChar]? {
        guard let sourceID, let source = findInputSource(id: sourceID) else { return nil }
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue()
        guard let bytePtr = CFDataGetBytePtr(data) else { return nil }
        let layoutPtr = UnsafeRawPointer(bytePtr).assumingMemoryBound(to: UCKeyboardLayout.self)

        let modifierKeyState: UInt32 = keystroke.isShifted ? UInt32((shiftKey >> 8) & 0xFF) : 0
        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var actualLength: Int = 0

        let status = UCKeyTranslate(
            layoutPtr,
            keystroke.keyCode,
            UInt16(kUCKeyActionDown),
            modifierKeyState,
            UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysBit),
            &deadKeyState,
            chars.count,
            &actualLength,
            &chars
        )
        guard status == noErr, actualLength > 0 else { return nil }
        return Array(chars.prefix(actualLength))
    }

    private func findInputSource(id: String) -> TISInputSource? {
        if let enabled = enabledKeyboardSources().first(where: { $0.id == id }) {
            return enabled.source
        }
        let filter: CFDictionary = [
            kTISPropertyInputSourceID as String: id,
        ] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] else {
            return nil
        }
        return list.first
    }

    private func nextSource(after id: String?, in sources: [KeyboardSource]) -> KeyboardSource? {
        guard !sources.isEmpty else { return nil }
        guard let id, let index = sources.firstIndex(where: { $0.id == id }) else {
            return sources.first
        }
        return sources[(index + 1) % sources.count]
    }

    private func enabledKeyboardSources() -> [KeyboardSource] {
        let filter: CFDictionary = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
            kTISPropertyInputSourceIsSelectCapable as String: kCFBooleanTrue as Any,
            kTISPropertyInputSourceIsEnabled as String: kCFBooleanTrue as Any,
        ] as CFDictionary

        guard let rawList = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }

        return rawList.compactMap { source in
            guard let id = Self.stringProperty(source, key: kTISPropertyInputSourceID) else {
                return nil
            }
            let languages = Self.languagesProperty(source)
            return KeyboardSource(id: id, languages: languages, source: source)
        }
    }

    private static func stringProperty(_ source: TISInputSource, key: CFString) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }

    private static func languagesProperty(_ source: TISInputSource) -> [String] {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else {
            return []
        }
        return Unmanaged<CFArray>.fromOpaque(ptr).takeUnretainedValue() as? [String] ?? []
    }
}
