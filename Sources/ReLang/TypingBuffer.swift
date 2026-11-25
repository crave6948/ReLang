import Foundation

/// A single physical keystroke recorded for replay.
struct RecordedKeystroke: Equatable, Sendable {
    static let spaceKeyCode: UInt16 = 49 // kVK_Space

    let keyCode: UInt16
    let isShifted: Bool

    var isSpace: Bool { keyCode == Self.spaceKeyCode }
}

/// A contiguous word (non-space keystrokes) plus any trailing space keystrokes.
struct WordGroup: Equatable, Sendable {
    var keystrokes: [RecordedKeystroke]
    var trailingSpaces: [RecordedKeystroke] = []
    var inputSourceID: String?
    var isConverted: Bool = false

    var allKeystrokes: [RecordedKeystroke] { keystrokes + trailingSpaces }
    var totalCount: Int { keystrokes.count + trailingSpaces.count }
}

/// Describes what KeystrokeReplayer should delete and replay on a trigger.
struct ConversionPlan: Equatable, Sendable {
    struct Segment: Equatable, Sendable {
        let groupIndex: Int
        let keystrokes: [RecordedKeystroke]
        let sourceID: String?
        let shouldSwitch: Bool
    }

    let backspaceCount: Int
    let segments: [Segment]
    let resetsConvertedState: Bool
}

/// Pure buffer storing recently typed physical keystrokes grouped by word (split on Space),
/// supporting sequential right-to-left word conversion on repeated triggers.
struct TypingBuffer: Equatable, Sendable {
    static let defaultMaxLength = 256

    let maxLength: Int
    private(set) var groups: [WordGroup] = []

    init(maxLength: Int = Self.defaultMaxLength) {
        self.maxLength = max(1, maxLength)
    }

    var keystrokes: [RecordedKeystroke] {
        groups.flatMap(\.allKeystrokes)
    }

    var isEmpty: Bool { groups.isEmpty }

    var count: Int {
        groups.reduce(0) { $0 + $1.totalCount }
    }

    var inputSourceID: String? {
        groups.last?.inputSourceID
    }

    mutating func append(_ keystroke: RecordedKeystroke, inputSourceID: String? = nil) {
        if keystroke.isSpace {
            if groups.isEmpty {
                groups.append(WordGroup(keystrokes: [], trailingSpaces: [keystroke], inputSourceID: inputSourceID))
            } else {
                groups[groups.count - 1].trailingSpaces.append(keystroke)
            }
        } else {
            if let last = groups.last,
               last.trailingSpaces.isEmpty,
               !last.keystrokes.isEmpty,
               (inputSourceID == nil || last.inputSourceID == nil || last.inputSourceID == inputSourceID) {
                groups[groups.count - 1].keystrokes.append(keystroke)
            } else {
                groups.append(WordGroup(keystrokes: [keystroke], inputSourceID: inputSourceID))
            }
        }
        trimToMaxLength()
    }

    mutating func backspace() {
        guard !groups.isEmpty else { return }
        let lastIndex = groups.count - 1
        if !groups[lastIndex].trailingSpaces.isEmpty {
            groups[lastIndex].trailingSpaces.removeLast()
        } else if !groups[lastIndex].keystrokes.isEmpty {
            groups[lastIndex].keystrokes.removeLast()
        }
        if groups[lastIndex].totalCount == 0 {
            groups.removeLast()
        }
    }

    /// Computes the next sequential conversion plan:
    /// - Trigger 1 converts the latest unconverted word group.
    /// - Trigger 2 converts the previous unconverted word group (replaying already-converted words after it in their converted language).
    /// - If all word groups are already converted, toggles all of them back.
    func nextConversionPlan() -> ConversionPlan? {
        guard !groups.isEmpty else { return nil }

        // Find the rightmost word group with actual characters that hasn't been converted yet.
        if let targetIndex = groups.lastIndex(where: { !$0.isConverted && !$0.keystrokes.isEmpty }) {
            let affected = groups[targetIndex...]
            let backspaceCount = affected.reduce(0) { $0 + $1.totalCount }
            let segments = affected.enumerated().map { offset, group in
                let idx = targetIndex + offset
                return ConversionPlan.Segment(
                    groupIndex: idx,
                    keystrokes: group.allKeystrokes,
                    sourceID: group.inputSourceID,
                    shouldSwitch: idx == targetIndex
                )
            }
            return ConversionPlan(
                backspaceCount: backspaceCount,
                segments: segments,
                resetsConvertedState: false
            )
        }

        // All word groups are already converted — toggle everything back as undo.
        guard let firstWordIndex = groups.firstIndex(where: { !$0.keystrokes.isEmpty }) else {
            return nil
        }
        let affected = groups[firstWordIndex...]
        let backspaceCount = affected.reduce(0) { $0 + $1.totalCount }
        let segments = affected.enumerated().map { offset, group in
            let idx = firstWordIndex + offset
            return ConversionPlan.Segment(
                groupIndex: idx,
                keystrokes: group.allKeystrokes,
                sourceID: group.inputSourceID,
                shouldSwitch: true
            )
        }
        return ConversionPlan(
            backspaceCount: backspaceCount,
            segments: segments,
            resetsConvertedState: true
        )
    }

    /// Applies the resulting input source IDs after `plan` finishes replaying.
    mutating func applyConversion(_ plan: ConversionPlan, resolvedSourceIDs: [String?]) {
        guard resolvedSourceIDs.count == plan.segments.count else { return }
        for (segment, newSourceID) in zip(plan.segments, resolvedSourceIDs) {
            guard groups.indices.contains(segment.groupIndex) else { continue }
            groups[segment.groupIndex].inputSourceID = newSourceID
            groups[segment.groupIndex].isConverted = !plan.resetsConvertedState
        }
    }

    mutating func clear() {
        groups.removeAll(keepingCapacity: true)
    }

    private mutating func trimToMaxLength() {
        var excess = count - maxLength
        while excess > 0, !groups.isEmpty {
            if !groups[0].keystrokes.isEmpty {
                let dropCount = min(excess, groups[0].keystrokes.count)
                groups[0].keystrokes.removeFirst(dropCount)
                excess -= dropCount
            } else if !groups[0].trailingSpaces.isEmpty {
                let dropCount = min(excess, groups[0].trailingSpaces.count)
                groups[0].trailingSpaces.removeFirst(dropCount)
                excess -= dropCount
            }
            if groups[0].totalCount == 0 {
                groups.removeFirst()
            }
        }
    }
}
