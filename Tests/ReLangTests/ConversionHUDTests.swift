import Testing
@testable import ReLang

@Suite("ConversionHUD")
struct ConversionHUDTests {
    private let thai = "com.apple.keylayout.Thai"
    private let abc = "com.apple.keylayout.ABC"
    private let space = RecordedKeystroke(keyCode: RecordedKeystroke.spaceKeyCode, isShifted: false)

    @Test func conversionPlanForArbitraryWordGroupSelection() throws {
        var buffer = TypingBuffer()
        // Word 0: "อรกำน" (5) + space + Word 1: "เำหะ" (4) + space + Word 2: "พีื" (3)
        for code: UInt16 in [9, 34, 2, 14, 31] {
            buffer.append(RecordedKeystroke(keyCode: code, isShifted: false), inputSourceID: thai)
        }
        buffer.append(space, inputSourceID: thai)
        for code: UInt16 in [17, 14, 1, 17] {
            buffer.append(RecordedKeystroke(keyCode: code, isShifted: false), inputSourceID: thai)
        }
        buffer.append(space, inputSourceID: thai)
        for code: UInt16 in [15, 32, 45] {
            buffer.append(RecordedKeystroke(keyCode: code, isShifted: false), inputSourceID: thai)
        }

        // Default selection picks the rightmost word group (#2)
        #expect(buffer.defaultHUDSelectedGroupIndices() == [2])

        // Select non-contiguous groups #0 and #2 (keep #1 in Thai)
        let plan = try #require(buffer.conversionPlan(forSelectedGroupIndices: [0, 2]))
        #expect(plan.backspaceCount == 14) // 5 + 1 + 4 + 1 + 3
        #expect(plan.segments.count == 3)
        #expect(plan.segments[0].groupIndex == 0)
        #expect(plan.segments[0].shouldSwitch == true)
        #expect(plan.segments[1].groupIndex == 1)
        #expect(plan.segments[1].shouldSwitch == false)
        #expect(plan.segments[2].groupIndex == 2)
        #expect(plan.segments[2].shouldSwitch == true)

        buffer.applyConversion(plan, resolvedSourceIDs: [abc, thai, abc])
        #expect(buffer.groups[0].inputSourceID == abc)
        #expect(buffer.groups[1].inputSourceID == thai)
        #expect(buffer.groups[2].inputSourceID == abc)

        // Select only middle group #1 -> backspaces #1 + space + #2 (4 + 1 + 3 = 8)
        let planMiddle = try #require(buffer.conversionPlan(forSelectedGroupIndices: [1]))
        #expect(planMiddle.backspaceCount == 8)
        #expect(planMiddle.segments.count == 2)
        #expect(planMiddle.segments[0].groupIndex == 1)
        #expect(planMiddle.segments[0].shouldSwitch == true)
        #expect(planMiddle.segments[1].groupIndex == 2)
        #expect(planMiddle.segments[1].shouldSwitch == false)
        #expect(planMiddle.segments[1].sourceID == abc)
    }

    @Test func conversionPlanReturnsNilForEmptyOrInvalidSelection() {
        var buffer = TypingBuffer()
        buffer.append(RecordedKeystroke(keyCode: 9, isShifted: false), inputSourceID: thai)

        #expect(buffer.conversionPlan(forSelectedGroupIndices: []) == nil)
        #expect(buffer.conversionPlan(forSelectedGroupIndices: [5, -1]) == nil)
    }

    @Test func hudSelectionModelTogglesAndPreviewsCombinedText() {
        let items = [
            HUDWordItem(
                groupIndex: 0,
                originalText: "อรกำน",
                convertedText: "video",
                sourceName: "Thai",
                targetSourceName: "ABC",
                trailingSpaceCount: 1,
                isSelectable: true
            ),
            HUDWordItem(
                groupIndex: 1,
                originalText: "เำหะ",
                convertedText: "test",
                sourceName: "Thai",
                targetSourceName: "ABC",
                trailingSpaceCount: 1,
                isSelectable: true
            ),
            HUDWordItem(
                groupIndex: 2,
                originalText: "พีื",
                convertedText: "run",
                sourceName: "Thai",
                targetSourceName: "ABC",
                trailingSpaceCount: 0,
                isSelectable: true
            ),
        ]

        var model = HUDSelectionModel(items: items, selectedIndices: [2])
        #expect(model.canConfirm == true)
        #expect(model.combinedPreviewText == "อรกำน เำหะ run")

        model.toggle(0)
        #expect(model.selectedIndices == [0, 2])
        #expect(model.combinedPreviewText == "video เำหะ run")

        model.selectAll()
        #expect(model.selectedIndices == [0, 1, 2])
        #expect(model.combinedPreviewText == "video test run")

        model.clearSelection()
        #expect(model.canConfirm == false)
        #expect(model.combinedPreviewText == "อรกำน เำหะ พีื")
    }
}
