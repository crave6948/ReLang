import AppKit
import Foundation

@main
@MainActor
struct ReLang {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let monitor = EventMonitor()
    private let inspector = BufferInspectorController()
    private let conversionHUD = ConversionHUDController()
    private var permissionTimer: Timer?
    private var appSwitchObserver: NSObjectProtocol?
    private var recentEvents: [String] = []

    private var statusMenuItem: NSMenuItem?
    private var permissionMenuItem: NSMenuItem?
    private var toggleMenuItem: NSMenuItem?
    private var inspectorMenuItem: NSMenuItem?

    private static let inspectorPrefKey = "showBufferInspector"

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusBar()
        setupHUD()
        setupInspector()
        observeAppSwitches()
        attemptStartMonitor(promptIfNeeded: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        if let observer = appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        monitor.stop()
        conversionHUD.hide()
        inspector.cleanup()
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = Self.makeMenuBarIcon(enabled: true)
            button.toolTip = "ReLang — Double-tap Caps Lock to convert typed text"
        }

        let menu = NSMenu()

        let statusItemEntry = NSMenuItem(title: "Status: Starting…", action: nil, keyEquivalent: "")
        statusItemEntry.isEnabled = false
        menu.addItem(statusItemEntry)
        self.statusMenuItem = statusItemEntry

        let permEntry = NSMenuItem(
            title: "Grant Accessibility Permission…",
            action: #selector(requestAccessibilityPermission),
            keyEquivalent: ""
        )
        permEntry.target = self
        menu.addItem(permEntry)
        self.permissionMenuItem = permEntry

        menu.addItem(.separator())

        let toggleEntry = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "")
        toggleEntry.target = self
        toggleEntry.state = .on
        menu.addItem(toggleEntry)
        self.toggleMenuItem = toggleEntry

        let inspectorEntry = NSMenuItem(
            title: "Show Buffer Inspector",
            action: #selector(toggleInspector),
            keyEquivalent: ""
        )
        inspectorEntry.target = self
        menu.addItem(inspectorEntry)
        self.inspectorMenuItem = inspectorEntry

        menu.addItem(.separator())

        let quitEntry = NSMenuItem(title: "Quit ReLang", action: #selector(quitApp), keyEquivalent: "q")
        quitEntry.target = self
        menu.addItem(quitEntry)

        item.menu = menu
        self.statusItem = item
    }

    private func setupHUD() {
        monitor.onHUDRequested = { [weak self] items, defaultSelected in
            self?.conversionHUD.show(items: items, defaultSelected: defaultSelected)
        }
        monitor.onHUDConfirmKey = { [weak self] in
            self?.conversionHUD.confirm()
        }
        monitor.onHUDDismissRequested = { [weak self] in
            self?.conversionHUD.hide()
        }
        conversionHUD.onConfirm = { [weak self] selectedIndices in
            self?.monitor.confirmHUDSelection(selectedIndices)
        }
        conversionHUD.onCancel = { [weak self] in
            self?.monitor.cancelHUDSelection()
        }
    }

    private func setupInspector() {
        monitor.shouldIgnoreMouseClickAtScreenPoint = { [weak self] point in
            guard let self else { return false }
            if self.conversionHUD.containsScreenPoint(point) {
                return true
            }
            if let panel = self.inspector.panel, panel.isVisible, panel.frame.contains(point) {
                return true
            }
            return false
        }

        monitor.onStateChange = { [weak self] eventMessage in
            self?.publishInspectorState(eventMessage: eventMessage)
        }

        inspector.onClearRequested = { [weak self] in
            self?.monitor.clearBuffer(reason: "Cleared from Inspector")
        }

        inspector.onVisibilityChanged = { [weak self] visible in
            UserDefaults.standard.set(visible, forKey: Self.inspectorPrefKey)
            self?.inspectorMenuItem?.state = visible ? .on : .off
        }

        let showInspector = (UserDefaults.standard.object(forKey: Self.inspectorPrefKey) as? Bool) ?? true
        inspectorMenuItem?.state = showInspector ? .on : .off
        if showInspector {
            inspector.show()
            publishInspectorState(eventMessage: "Inspector started")
        }
    }

    private func publishInspectorState(eventMessage: String?) {
        if let eventMessage, !eventMessage.isEmpty {
            recentEvents.append(eventMessage)
            if recentEvents.count > 12 {
                recentEvents.removeFirst(recentEvents.count - 12)
            }
        }

        let snapshot = BufferSnapshot.build(
            buffer: monitor.currentBuffer,
            isEnabled: monitor.isEnabled,
            isReplaying: monitor.currentlyReplaying,
            isHUDActive: monitor.isHUDActive,
            isCapsLockDown: monitor.isCapsLockPhysicallyDown,
            currentInputSourceID: monitor.activeInputSourceID(),
            lastReleaseDelta: monitor.lastCapsLockDelta,
            recentEvents: recentEvents
        )
        inspector.update(snapshot: snapshot, newEvent: eventMessage)
    }

    private func observeAppSwitches() {
        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let activatedApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let isSelf = activatedApp == NSRunningApplication.current
            MainActor.assumeIsolated {
                guard !isSelf else { return }
                self?.monitor.clearBuffer(reason: "App switched")
            }
        }
    }

    private func attemptStartMonitor(promptIfNeeded: Bool) {
        let trusted = EventMonitor.isAccessibilityTrusted(prompt: promptIfNeeded)
        if trusted, monitor.start() {
            permissionTimer?.invalidate()
            permissionTimer = nil
        } else if permissionTimer == nil {
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.attemptStartMonitor(promptIfNeeded: false)
                }
            }
        }
        updateMenuState(trusted: trusted)
    }

    private func updateMenuState(trusted: Bool) {
        if trusted && monitor.isRunning {
            statusMenuItem?.title = monitor.isEnabled
                ? "Status: Active (Double-tap Caps Lock for HUD)"
                : "Status: Paused"
            permissionMenuItem?.title = "Accessibility: Granted"
            permissionMenuItem?.isEnabled = false
            permissionMenuItem?.state = .on
        } else {
            statusMenuItem?.title = "Status: Waiting for Accessibility Permission"
            permissionMenuItem?.title = "Grant Accessibility Permission…"
            permissionMenuItem?.isEnabled = true
            permissionMenuItem?.state = .off
        }

        toggleMenuItem?.state = monitor.isEnabled ? .on : .off
        statusItem?.button?.image = Self.makeMenuBarIcon(enabled: trusted && monitor.isEnabled)
    }

    @objc private func requestAccessibilityPermission() {
        _ = EventMonitor.isAccessibilityTrusted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        attemptStartMonitor(promptIfNeeded: false)
    }

    @objc private func toggleEnabled() {
        monitor.isEnabled.toggle()
        updateMenuState(trusted: EventMonitor.isAccessibilityTrusted(prompt: false))
    }

    @objc private func toggleInspector() {
        inspector.toggle()
        if inspector.isVisible {
            publishInspectorState(eventMessage: "Inspector opened")
        }
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    /// Draws a crisp 18x18 monochrome template icon for the macOS menu bar:
    /// a rounded keycap outline with "ก" / "A" glyph feel.
    private static func makeMenuBarIcon(enabled: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let color: NSColor = enabled ? .black : NSColor.black.withAlphaComponent(0.45)
            color.setStroke()
            color.setFill()

            // Outer keycap border
            let box = NSRect(x: 1.5, y: 2.0, width: 15.0, height: 14.0)
            let path = NSBezierPath(roundedRect: box, xRadius: 3.5, yRadius: 3.5)
            path.lineWidth = 1.4
            path.stroke()

            // Subtle "กA" lettering inside keycap
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 8.5, weight: .semibold),
                .foregroundColor: color,
            ]
            let text = NSAttributedString(string: "กA", attributes: attrs)
            let textSize = text.size()
            let textRect = NSRect(
                x: (rect.width - textSize.width) / 2.0,
                y: (rect.height - textSize.height) / 2.0 + 0.3,
                width: textSize.width,
                height: textSize.height
            )
            text.draw(in: textRect)
            return true
        }
        image.isTemplate = true
        return image
    }
}
