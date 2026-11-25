import Carbon
import Foundation

/// Converts recorded physical keystrokes and macOS input source IDs into readable labels.
struct KeyCodeLabel {
    static func label(for keystroke: RecordedKeystroke) -> String {
        if keystroke.isSpace {
            return "␣"
        }

        let code = Int(keystroke.keyCode)
        if let letter = letterMap[code] {
            return keystroke.isShifted ? "⇧\(letter.uppercased())" : letter
        }

        if let symbol = nonLetterMap[code] {
            return keystroke.isShifted ? "⇧\(symbol)" : symbol
        }

        return keystroke.isShifted ? "⇧#\(keystroke.keyCode)" : "#\(keystroke.keyCode)"
    }

    static func shortSourceName(_ id: String?) -> String {
        guard let id, !id.isEmpty else {
            return "—"
        }
        return id.split(separator: ".").last.map(String.init) ?? id
    }

    private static let letterMap: [Int: String] = [
        kVK_ANSI_A: "a", kVK_ANSI_B: "b", kVK_ANSI_C: "c", kVK_ANSI_D: "d",
        kVK_ANSI_E: "e", kVK_ANSI_F: "f", kVK_ANSI_G: "g", kVK_ANSI_H: "h",
        kVK_ANSI_I: "i", kVK_ANSI_J: "j", kVK_ANSI_K: "k", kVK_ANSI_L: "l",
        kVK_ANSI_M: "m", kVK_ANSI_N: "n", kVK_ANSI_O: "o", kVK_ANSI_P: "p",
        kVK_ANSI_Q: "q", kVK_ANSI_R: "r", kVK_ANSI_S: "s", kVK_ANSI_T: "t",
        kVK_ANSI_U: "u", kVK_ANSI_V: "v", kVK_ANSI_W: "w", kVK_ANSI_X: "x",
        kVK_ANSI_Y: "y", kVK_ANSI_Z: "z",
    ]

    private static let nonLetterMap: [Int: String] = [
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
        kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Grave: "`", kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=",
        kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]", kVK_ANSI_Backslash: "\\",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'",
        kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/",
        kVK_ISO_Section: "§",
        kVK_ANSI_Keypad0: "KP0", kVK_ANSI_Keypad1: "KP1", kVK_ANSI_Keypad2: "KP2",
        kVK_ANSI_Keypad3: "KP3", kVK_ANSI_Keypad4: "KP4", kVK_ANSI_Keypad5: "KP5",
        kVK_ANSI_Keypad6: "KP6", kVK_ANSI_Keypad7: "KP7", kVK_ANSI_Keypad8: "KP8",
        kVK_ANSI_Keypad9: "KP9", kVK_ANSI_KeypadDecimal: "KP.",
        kVK_ANSI_KeypadMultiply: "KP*", kVK_ANSI_KeypadPlus: "KP+",
        kVK_ANSI_KeypadDivide: "KP/", kVK_ANSI_KeypadMinus: "KP-",
        kVK_ANSI_KeypadEquals: "KP=",
    ]
}
