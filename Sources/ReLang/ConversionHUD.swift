import AppKit
import Foundation
import SwiftUI

/// Represents a single word group shown inside the conversion selection HUD.
struct HUDWordItem: Identifiable, Equatable, Sendable {
    var id: Int { groupIndex }
    let groupIndex: Int
    let originalText: String
    let convertedText: String
    let sourceName: String
    let targetSourceName: String
    let trailingSpaceCount: Int
    let isSelectable: Bool
}

/// Pure, testable selection state for the conversion HUD.
struct HUDSelectionModel: Equatable, Sendable {
    let items: [HUDWordItem]
    private(set) var selectedIndices: Set<Int>

    init(items: [HUDWordItem], selectedIndices: Set<Int>) {
        self.items = items
        let selectable = Set(items.filter(\.isSelectable).map(\.groupIndex))
        self.selectedIndices = selectedIndices.intersection(selectable)
    }

    var canConfirm: Bool { !selectedIndices.isEmpty }

    mutating func toggle(_ groupIndex: Int) {
        guard items.contains(where: { $0.groupIndex == groupIndex && $0.isSelectable }) else {
            return
        }
        if selectedIndices.contains(groupIndex) {
            selectedIndices.remove(groupIndex)
        } else {
            selectedIndices.insert(groupIndex)
        }
    }

    mutating func selectAll() {
        selectedIndices = Set(items.filter(\.isSelectable).map(\.groupIndex))
    }

    mutating func clearSelection() {
        selectedIndices.removeAll()
    }

    /// Renders the full buffer preview reflecting currently selected word groups.
    var combinedPreviewText: String {
        items.map { item in
            let text = selectedIndices.contains(item.groupIndex) ? item.convertedText : item.originalText
            let spaces = String(repeating: " ", count: item.trailingSpaceCount)
            return text + spaces
        }.joined()
    }
}

/// Floating non-activating HUD panel that lets the user choose which word groups
/// in the buffer to convert before replaying.
@MainActor
final class ConversionHUDController: NSObject {
    @MainActor
    final class ViewModel: ObservableObject {
        @Published var model = HUDSelectionModel(items: [], selectedIndices: [])

        func configure(items: [HUDWordItem], selectedIndices: Set<Int>) {
            model = HUDSelectionModel(items: items, selectedIndices: selectedIndices)
        }

        func toggle(_ index: Int) {
            model.toggle(index)
        }

        func selectAll() {
            model.selectAll()
        }

        func clearSelection() {
            model.clearSelection()
        }
    }

    private let viewModel = ViewModel()
    private(set) var panel: NSPanel?

    var onConfirm: ((Set<Int>) -> Void)?
    var onCancel: (() -> Void)?

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func show(items: [HUDWordItem], defaultSelected: Set<Int>) {
        viewModel.configure(items: items, selectedIndices: defaultSelected)
        let targetPanel = ensurePanel()
        positionPanel(targetPanel)
        targetPanel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func confirm() {
        let selected = viewModel.model.selectedIndices
        guard !selected.isEmpty else { return }
        hide()
        onConfirm?(selected)
    }

    func cancel() {
        guard isVisible else { return }
        hide()
        onCancel?()
    }

    func containsScreenPoint(_ point: NSPoint) -> Bool {
        guard let panel, panel.isVisible else { return false }
        return panel.frame.contains(point)
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }

        let contentRect = NSRect(x: 0, y: 0, width: 420, height: 340)
        let newPanel = NSPanel(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.hidesOnDeactivate = false
        newPanel.becomesKeyOnlyIfNeeded = true
        newPanel.isMovableByWindowBackground = true
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = true
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isReleasedWhenClosed = false

        let rootView = ConversionHUDView(
            viewModel: viewModel,
            onConfirm: { [weak self] in self?.confirm() },
            onCancel: { [weak self] in self?.cancel() }
        )
        newPanel.contentView = NSHostingView(rootView: rootView)

        self.panel = newPanel
        return newPanel
    }

    private func positionPanel(_ panel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else { return }

        let size = panel.frame.size
        let x = visibleFrame.midX - size.width / 2.0
        let y = visibleFrame.midY - size.height / 2.0 + visibleFrame.height * 0.08
        let clampedX = min(max(x, visibleFrame.minX + 12), visibleFrame.maxX - size.width - 12)
        let clampedY = min(max(y, visibleFrame.minY + 12), visibleFrame.maxY - size.height - 12)
        panel.setFrameOrigin(NSPoint(x: clampedX, y: clampedY))
    }
}

private struct ConversionHUDView: View {
    @ObservedObject var viewModel: ConversionHUDController.ViewModel
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        let model = viewModel.model
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(spacing: 8) {
                Text("ReLang")
                    .font(.system(size: 13, weight: .bold))
                Text("Select word groups to convert")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("All") { viewModel.selectAll() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .medium))
                Button("None") { viewModel.clearSelection() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .medium))
            }

            Divider()

            // Word Group List
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.items.filter(\.isSelectable)) { item in
                        let isSelected = model.selectedIndices.contains(item.groupIndex)
                        wordRow(item: item, isSelected: isSelected)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            // Live Result Preview
            VStack(alignment: .leading, spacing: 4) {
                Text("Preview")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(model.combinedPreviewText)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(2)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.secondary.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            // Footer Actions
            HStack(spacing: 8) {
                Text("Enter: OK  •  Esc: Cancel")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                Button("OK", action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(!model.canConfirm)
            }
        }
        .padding(14)
        .frame(width: 420, height: 340)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        )
    }

    private func wordRow(item: HUDWordItem, isSelected: Bool) -> some View {
        Button {
            viewModel.toggle(item.groupIndex)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)

                Text("#\(item.groupIndex + 1)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)

                Text(item.originalText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? .secondary : .primary)
                    .strikethrough(isSelected, color: .secondary)
                    .lineLimit(1)

                if isSelected {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(item.convertedText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(isSelected ? "\(item.sourceName) → \(item.targetSourceName)" : item.sourceName)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((isSelected ? Color.accentColor : Color.teal).opacity(0.15))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.teal)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
