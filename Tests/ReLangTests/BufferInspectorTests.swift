import Carbon
import Foundation
import Testing
@testable import ReLang

@Suite("BufferInspector")
struct BufferInspectorTests {
    private let thai = "com.apple.keylayout.Thai"
    private let abc = "com.apple.keylayout.ABC"

    @Test func keyCodeLabelFormatsKeysAndSources() {
        #expect(KeyCodeLabel.label(for: RecordedKeystroke(keyCode: UInt16(kVK_ANSI_A), isShifted: false)) == "a")
        #expect(KeyCodeLabel.label(for: RecordedKeystroke(keyCode: UInt16(kVK_ANSI_V), isShifted: true)) == "⇧V")
        #expect(KeyCodeLabel.label(for: RecordedKeystroke(keyCode: UInt16(kVK_Space), isShifted: false)) == "␣")
        #expect(KeyCodeLabel.label(for: RecordedKeystroke(keyCode: UInt16(kVK_ANSI_1), isShifted: false)) == "1")
        #expect(KeyCodeLabel.label(for: RecordedKeystroke(keyCode: UInt16(kVK_ANSI_1), isShifted: true)) == "⇧1")

        #expect(KeyCodeLabel.shortSourceName(thai) == "Thai")
        #expect(KeyCodeLabel.shortSourceName(abc) == "ABC")
        #expect(KeyCodeLabel.shortSourceName(nil) == "—")
    }

    @Test func snapshotBuildsAndRoundTripsJSON() throws {
        var buffer = TypingBuffer()
        // "อรกำน" + space + "เำหะ"
        for code: UInt16 in [9, 34, 2, 14, 31] {
            buffer.append(RecordedKeystroke(keyCode: code, isShifted: false), inputSourceID: thai)
        }
        buffer.append(RecordedKeystroke(keyCode: UInt16(kVK_Space), isShifted: false), inputSourceID: thai)
        for code: UInt16 in [17, 14, 1, 17] {
            buffer.append(RecordedKeystroke(keyCode: code, isShifted: false), inputSourceID: thai)
        }

        let snapshot = BufferSnapshot.build(
            buffer: buffer,
            isEnabled: true,
            isReplaying: false,
            isCapsLockDown: false,
            currentInputSourceID: thai,
            lastReleaseDelta: 0.142,
            recentEvents: ["CapsLock UP (Δ 142ms)"]
        )

        #expect(snapshot.count == 10)
        #expect(snapshot.maxLength == 256)
        #expect(snapshot.currentInputSource == "Thai")
        #expect(snapshot.nextTargetGroupIndex == 1)
        #expect(snapshot.nextBackspaceCount == 4)
        #expect(snapshot.lastReleaseDeltaMs == 142)
        #expect(snapshot.groups.count == 2)
        #expect(snapshot.groups[0].isNextTarget == false)
        #expect(snapshot.groups[0].keys == ["v", "i", "d", "e", "o", "␣"])
        #expect(snapshot.groups[1].isNextTarget == true)
        #expect(snapshot.groups[1].keys == ["t", "e", "s", "t"])

        let encoded = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(BufferSnapshot.self, from: encoded)
        #expect(decoded == snapshot)
    }

    @MainActor
    @Test func systemInputSourceTranslatesKeystrokesDirectFromLayout() {
        let switcher = InputSourceSwitcher()
        let videoKeys: [UInt16] = [9, 34, 2, 14, 31] // v, i, d, e, o

        let enChars = videoKeys.compactMap { code -> String? in
            guard let u = switcher.translate(RecordedKeystroke(keyCode: code, isShifted: false), forSourceID: abc) else {
                return nil
            }
            return String(utf16CodeUnits: u, count: u.count)
        }.joined()
        #expect(enChars == "video")

        let enShifted = videoKeys.compactMap { code -> String? in
            guard let u = switcher.translate(RecordedKeystroke(keyCode: code, isShifted: true), forSourceID: abc) else {
                return nil
            }
            return String(utf16CodeUnits: u, count: u.count)
        }.joined()
        #expect(enShifted == "VIDEO")

        let thChars = videoKeys.compactMap { code -> String? in
            guard let u = switcher.translate(RecordedKeystroke(keyCode: code, isShifted: false), forSourceID: thai) else {
                return nil
            }
            return String(utf16CodeUnits: u, count: u.count)
        }.joined()
        #expect(thChars == "อรกำน")
    }
}
