import Testing
@testable import ReLang

@Suite("TypingBuffer")
struct TypingBufferTests {
    private let thai = "com.apple.keylayout.Thai"
    private let abc = "com.apple.keylayout.ABC"
    private let space = RecordedKeystroke(keyCode: RecordedKeystroke.spaceKeyCode, isShifted: false)

    @Test func appendAndCount() {
        var buffer = TypingBuffer()
        #expect(buffer.isEmpty)

        buffer.append(RecordedKeystroke(keyCode: 9, isShifted: false), inputSourceID: thai)
        buffer.append(RecordedKeystroke(keyCode: 34, isShifted: true), inputSourceID: thai)

        #expect(buffer.count == 2)
        #expect(buffer.groups.count == 1)
        #expect(buffer.inputSourceID == thai)
        #expect(buffer.keystrokes == [
            RecordedKeystroke(keyCode: 9, isShifted: false),
            RecordedKeystroke(keyCode: 34, isShifted: true),
        ])

        buffer.append(RecordedKeystroke(keyCode: 2, isShifted: false), inputSourceID: abc)
        #expect(buffer.groups.count == 2)
        #expect(buffer.inputSourceID == abc)
    }

    @Test func backspacePopsAcrossWordsAndSpaces() {
        var buffer = TypingBuffer()
        buffer.append(RecordedKeystroke(keyCode: 9, isShifted: false), inputSourceID: thai)
        buffer.append(space, inputSourceID: thai)
        buffer.append(RecordedKeystroke(keyCode: 17, isShifted: false), inputSourceID: thai)

        #expect(buffer.groups.count == 2)
        #expect(buffer.count == 3)

        buffer.backspace() // removes second word
        #expect(buffer.groups.count == 1)
        #expect(buffer.count == 2)

        buffer.backspace() // removes space
        #expect(buffer.count == 1)

        buffer.backspace() // removes first word
        #expect(buffer.isEmpty)
        #expect(buffer.inputSourceID == nil)

        // Backspace on empty buffer is a safe no-op
        buffer.backspace()
        #expect(buffer.isEmpty)
    }

    @Test func clearResetsKeystrokesAndSource() {
        var buffer = TypingBuffer()
        buffer.append(RecordedKeystroke(keyCode: 9, isShifted: false), inputSourceID: abc)
        buffer.clear()

        #expect(buffer.isEmpty)
        #expect(buffer.inputSourceID == nil)
    }

    @Test func enforcesMaxLengthByDroppingOldest() {
        var buffer = TypingBuffer(maxLength: 3)
        for code: UInt16 in 1...5 {
            buffer.append(RecordedKeystroke(keyCode: code, isShifted: code.isMultiple(of: 2)), inputSourceID: thai)
        }

        #expect(buffer.count == 3)
        #expect(buffer.keystrokes == [
            RecordedKeystroke(keyCode: 3, isShifted: false),
            RecordedKeystroke(keyCode: 4, isShifted: true),
            RecordedKeystroke(keyCode: 5, isShifted: false),
        ])
    }

    @Test func singleWordSelectionTogglesBackAndForth() throws {
        var buffer = TypingBuffer()
        buffer.append(RecordedKeystroke(keyCode: 9, isShifted: false), inputSourceID: thai)

        let plan1 = try #require(buffer.conversionPlan(forSelectedGroupIndices: [0]))
        #expect(plan1.backspaceCount == 1)
        #expect(plan1.segments.count == 1)
        #expect(plan1.segments[0].sourceID == thai)
        #expect(plan1.segments[0].shouldSwitch == true)
        buffer.applyConversion(plan1, resolvedSourceIDs: [abc])
        #expect(buffer.groups[0].inputSourceID == abc)

        let plan2 = try #require(buffer.conversionPlan(forSelectedGroupIndices: [0]))
        #expect(plan2.backspaceCount == 1)
        #expect(plan2.segments[0].sourceID == abc)
        #expect(plan2.segments[0].shouldSwitch == true)
        buffer.applyConversion(plan2, resolvedSourceIDs: [thai])
        #expect(buffer.groups[0].inputSourceID == thai)
    }

    @Test func defaultMaxLengthIs256() {
        var buffer = TypingBuffer()
        #expect(buffer.maxLength == 256)

        for index in 1...260 {
            buffer.append(RecordedKeystroke(keyCode: UInt16(index % 26), isShifted: index.isMultiple(of: 2)), inputSourceID: thai)
        }
        #expect(buffer.count == 256)
    }

    @Test func threeWordExampleVideoTestRunAllSelected() throws {
        var buffer = TypingBuffer()
        // "อรกำน เำหะ พีื" -> "video test run"
        for code: UInt16 in [9, 34, 2, 14, 31] { // video (5)
            buffer.append(RecordedKeystroke(keyCode: code, isShifted: false), inputSourceID: thai)
        }
        buffer.append(space, inputSourceID: thai)
        for code: UInt16 in [17, 14, 1, 17] { // test (4)
            buffer.append(RecordedKeystroke(keyCode: code, isShifted: false), inputSourceID: thai)
        }
        buffer.append(space, inputSourceID: thai)
        for code: UInt16 in [15, 32, 45] { // run (3)
            buffer.append(RecordedKeystroke(keyCode: code, isShifted: false), inputSourceID: thai)
        }

        #expect(buffer.groups.count == 3)
        #expect(buffer.count == 14)

        let plan = try #require(buffer.conversionPlan(forSelectedGroupIndices: [0, 1, 2]))
        #expect(plan.backspaceCount == 14)
        #expect(plan.segments.count == 3)
        #expect(plan.segments.allSatisfy { $0.shouldSwitch })
        buffer.applyConversion(plan, resolvedSourceIDs: [abc, abc, abc])
        #expect(buffer.groups.allSatisfy { $0.inputSourceID == abc })
    }
}
