import AppKit
import Foundation
import SwiftUI

/// JSON-serializable live snapshot of the TypingBuffer and monitor state.
struct BufferSnapshot: Codable, Equatable, Sendable {
    struct GroupItem: Codable, Equatable, Sendable, Identifiable {
        var id: Int { index }
        let index: Int
        let keys: [String]
        let rawKeyCodes: [UInt16]
        let shiftedFlags: [Bool]
        let trailingSpaces: Int
        let inputSource: String
        let isConverted: Bool
        let isNextTarget: Bool
    }

    let timestamp: String
    let isEnabled: Bool
    let isReplaying: Bool
    let isCapsLockDown: Bool
    let currentInputSource: String
    let count: Int
    let maxLength: Int
    let nextTargetGroupIndex: Int?
    let nextBackspaceCount: Int?
    let lastReleaseDeltaMs: Int?
    let groups: [GroupItem]
    let recentEvents: [String]

    static func empty(isEnabled: Bool = true, currentInputSourceID: String? = nil) -> BufferSnapshot {
        BufferSnapshot(
            timestamp: iso8601String(from: Date()),
            isEnabled: isEnabled,
            isReplaying: false,
            isCapsLockDown: false,
            currentInputSource: KeyCodeLabel.shortSourceName(currentInputSourceID),
            count: 0,
            maxLength: TypingBuffer.defaultMaxLength,
            nextTargetGroupIndex: nil,
            nextBackspaceCount: nil,
            lastReleaseDeltaMs: nil,
            groups: [],
            recentEvents: []
        )
    }

    static func build(
        buffer: TypingBuffer,
        isEnabled: Bool,
        isReplaying: Bool,
        isCapsLockDown: Bool,
        currentInputSourceID: String?,
        lastReleaseDelta: TimeInterval?,
        recentEvents: [String],
        timestamp: Date = Date()
    ) -> BufferSnapshot {
        let plan = buffer.nextConversionPlan()
        let targetIndex: Int? = (plan?.resetsConvertedState == false) ? plan?.segments.first?.groupIndex : nil

        let groupItems = buffer.groups.enumerated().map { idx, group in
            let all = group.allKeystrokes
            return GroupItem(
                index: idx,
                keys: all.map(KeyCodeLabel.label(for:)),
                rawKeyCodes: all.map(\.keyCode),
                shiftedFlags: all.map(\.isShifted),
                trailingSpaces: group.trailingSpaces.count,
                inputSource: KeyCodeLabel.shortSourceName(group.inputSourceID),
                isConverted: group.isConverted,
                isNextTarget: idx == targetIndex
            )
        }

        let deltaMs = lastReleaseDelta.map { Int(($0 * 1000.0).rounded()) }

        return BufferSnapshot(
            timestamp: iso8601String(from: timestamp),
            isEnabled: isEnabled,
            isReplaying: isReplaying,
            isCapsLockDown: isCapsLockDown,
            currentInputSource: KeyCodeLabel.shortSourceName(currentInputSourceID),
            count: buffer.count,
            maxLength: buffer.maxLength,
            nextTargetGroupIndex: targetIndex,
            nextBackspaceCount: plan?.backspaceCount,
            lastReleaseDeltaMs: deltaMs,
            groups: groupItems,
            recentEvents: recentEvents
        )
    }

    private static func iso8601String(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

/// Writes live snapshots and event logs to /tmp on a serial background queue
/// only while the Buffer Inspector is active.
final class InspectorFileWriter: @unchecked Sendable {
    static let snapshotPath = "/tmp/relang-debug.json"
    static let eventsPath = "/tmp/relang-events.jsonl"
    private static let maxEventsFileBytes = 64 * 1024
    private static let maxRetainedLines = 200

    private let queue = DispatchQueue(label: "com.relang.inspector-io", qos: .utility)

    func writeSnapshot(_ snapshot: BufferSnapshot) {
        queue.async {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: URL(fileURLWithPath: Self.snapshotPath), options: .atomic)
        }
    }

    func appendEvent(_ line: String, timestamp: String) {
        queue.async {
            struct EventLine: Encodable {
                let ts: String
                let event: String
            }

            let url = URL(fileURLWithPath: Self.eventsPath)
            guard let jsonData = try? JSONEncoder().encode(EventLine(ts: timestamp, event: line)),
                  var entry = String(data: jsonData, encoding: .utf8)
            else {
                return
            }
            entry.append("\n")

            let fm = FileManager.default
            if !fm.fileExists(atPath: Self.eventsPath) {
                try? entry.data(using: .utf8)?.write(to: url, options: .atomic)
                return
            }

            if let attrs = try? fm.attributesOfItem(atPath: Self.eventsPath),
               let size = attrs[.size] as? Int,
               size > Self.maxEventsFileBytes,
               let existing = try? String(contentsOf: url, encoding: .utf8)
            {
                let lines = existing.split(separator: "\n", omittingEmptySubsequences: true)
                let trimmed = lines.suffix(Self.maxRetainedLines).joined(separator: "\n")
                let updated = (trimmed.isEmpty ? "" : trimmed + "\n") + entry
                try? updated.data(using: .utf8)?.write(to: url, options: .atomic)
                return
            }

            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                if let data = entry.data(using: .utf8) {
                    try? handle.write(contentsOf: data)
                }
            }
        }
    }

    func cleanupFiles() {
        queue.async {
            let fm = FileManager.default
            try? fm.removeItem(atPath: Self.snapshotPath)
            try? fm.removeItem(atPath: Self.eventsPath)
        }
    }
}

/// Floating non-activating HUD panel that displays the live TypingBuffer state
/// and syncs snapshots/events to /tmp for external inspection.
@MainActor
final class BufferInspectorController: NSObject, NSWindowDelegate {
    @MainActor
    final class ViewModel: ObservableObject {
        @Published var snapshot: BufferSnapshot

        init(snapshot: BufferSnapshot) {
            self.snapshot = snapshot
        }
    }

    private let viewModel = ViewModel(snapshot: .empty())
    private let fileWriter = InspectorFileWriter()
    private(set) var panel: NSPanel?

    var onVisibilityChanged: ((Bool) -> Void)?
    var onClearRequested: (() -> Void)?

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func show() {
        let targetPanel = ensurePanel()
        targetPanel.orderFrontRegardless()
        fileWriter.writeSnapshot(viewModel.snapshot)
        onVisibilityChanged?(true)
    }

    func hide() {
        panel?.orderOut(nil)
        fileWriter.cleanupFiles()
        onVisibilityChanged?(false)
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func update(snapshot: BufferSnapshot, newEvent: String?) {
        viewModel.snapshot = snapshot
        guard isVisible else { return }
        fileWriter.writeSnapshot(snapshot)
        if let newEvent, !newEvent.isEmpty {
            fileWriter.appendEvent(newEvent, timestamp: snapshot.timestamp)
        }
    }

    func cleanup() {
        fileWriter.cleanupFiles()
    }

    func windowWillClose(_ notification: Notification) {
        fileWriter.cleanupFiles()
        onVisibilityChanged?(false)
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }

        let contentRect = NSRect(x: 0, y: 0, width: 380, height: 300)
        let newPanel = NSPanel(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        newPanel.title = "ReLang Buffer Inspector"
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.hidesOnDeactivate = false
        newPanel.becomesKeyOnlyIfNeeded = true
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isReleasedWhenClosed = false
        newPanel.delegate = self

        let rootView = BufferInspectorView(viewModel: viewModel) { [weak self] in
            self?.onClearRequested?()
        }
        newPanel.contentView = NSHostingView(rootView: rootView)

        if let visibleFrame = NSScreen.main?.visibleFrame {
            let origin = NSPoint(
                x: visibleFrame.maxX - 396,
                y: visibleFrame.maxY - 316
            )
            newPanel.setFrameOrigin(origin)
        }

        self.panel = newPanel
        return newPanel
    }
}

private struct BufferInspectorView: View {
    @ObservedObject var viewModel: BufferInspectorController.ViewModel
    let onClear: () -> Void

    var body: some View {
        let s = viewModel.snapshot
        VStack(alignment: .leading, spacing: 8) {
            // Top Status Bar
            HStack(spacing: 6) {
                badge("\(s.count) / \(s.maxLength)", color: .blue)
                badge(s.currentInputSource, color: .teal)
                badge(
                    s.isCapsLockDown ? "Caps DOWN" : "Caps UP",
                    color: s.isCapsLockDown ? .orange : .secondary
                )
                if s.isReplaying {
                    badge("REPLAYING", color: .purple)
                }
                if let deltaMs = s.lastReleaseDeltaMs {
                    badge("Δ \(deltaMs)ms", color: .indigo)
                }
                Spacer(minLength: 4)
                Button("Clear", action: onClear)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Divider()

            // Word Groups
            if s.groups.isEmpty {
                Spacer()
                Text("Buffer empty — type in any app…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(s.groups) { group in
                            groupRow(group, nextBackspaceCount: s.nextBackspaceCount)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if !s.recentEvents.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(s.recentEvents.suffix(4).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
        }
        .padding(10)
        .frame(minWidth: 320, minHeight: 220)
    }

    private func groupRow(_ group: BufferSnapshot.GroupItem, nextBackspaceCount: Int?) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text("#\(group.index)")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)

            Text(group.keys.joined(separator: " "))
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(2)

            Spacer(minLength: 4)

            badge(group.inputSource, color: .teal)

            if group.isConverted {
                Text("✓")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.green)
            }

            if group.isNextTarget {
                HStack(spacing: 3) {
                    Text("NEXT")
                    if let bs = nextBackspaceCount {
                        Text("⌫\(bs)")
                    }
                }
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.2))
                .foregroundStyle(Color.accentColor)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(group.isNextTarget ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(group.isNextTarget ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
        )
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}
