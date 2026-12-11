// SPDX-License-Identifier: BSD-3-Clause
// IntelPowerMonitor 0.2.0 - macOS real-time Intel CPU power telemetry.
import SwiftUI
import AppKit

@main
struct IntelPowerMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    // The engine and localizer are owned by AppDelegate for the whole process.
    // Observing them (instead of wrapping them in @StateObject) avoids two
    // SwiftUI graphs trying to own the same object's lifetime.
    @ObservedObject private var engine = AppDelegate.sharedEngine
    @ObservedObject private var l10n = AppDelegate.sharedL10n

    var body: some Scene {
        WindowGroup("IntelPowerMonitor") {
            ContentView()
                .environmentObject(engine)
                .environmentObject(l10n)
                // Fill the window: min bounds keep it shrinkable, infinity max
                // makes the root view track window resizes so the dashboard's
                // adaptive grid actually re-layouts when dragged wider.
                .frame(minWidth: 620, idealWidth: 880, maxWidth: .infinity,
                       minHeight: 440, idealHeight: 620, maxHeight: .infinity)
        }
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu(l10n.t(LK.menuMonitor)) {
                Button(engine.running ? l10n.t(LK.menuPauseSampling) : l10n.t(LK.menuStartSampling)) {
                    engine.running ? engine.stop() : engine.start()
                }
                .keyboardShortcut("r", modifiers: .command)
                Divider()
                Button(l10n.t(LK.menuExportCSV)) {
                    engine.requestExport(title: l10n.t(LK.engineExportTitle))
                }
                .keyboardShortcut("e", modifiers: .command)
            }
        }
    }
}

// SwiftUI on macOS 12 has no portable "initial window size" modifier, so the
// default frame is applied once through AppKit. No autosave name: every launch
// starts compact, and the user can freely drag the window larger in-session.
private let kDefaultWindowSize = NSSize(width: 880, height: 620)
private let kMinWindowSize    = NSSize(width: 620, height: 440)

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let sharedEngine = MonitorEngine()
    static let sharedL10n = Localization()

    private let debugWindow = ProcessInfo.processInfo.environment["IPM_DEBUG_WINDOW"] != nil
    private let testResize  = ProcessInfo.processInfo.environment["IPM_DEBUG_RESIZE"] != nil
    private var statusItem: NSStatusItem?
    private var menuBarEngine: MonitorEngine?
    private var menuBarL10n: Localization?
    private var refreshTimer: Timer?

    deinit { refreshTimer?.invalidate() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        installMenuBarItem()
        if debugWindow { logWindow("delegate fired debug=\(debugWindow) resizeTest=\(testResize)") }
        DispatchQueue.main.async {
            guard let window = NSApp.windows.first(where: { $0.isVisible })
                    ?? NSApp.windows.first else {
                self.logWindow("no window found")
                return
            }
            window.minSize = kMinWindowSize
            window.setContentSize(kDefaultWindowSize)
            window.center()
            if self.debugWindow { self.logWindow("initial size applied") }

            // Opt-in verification of resizability: simulates a user dragging
            // the window wider, since AppleScript/System Events may be blocked
            // by Accessibility permissions on hardened systems.
            if self.testResize {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    window.setContentSize(NSSize(width: 1300, height: 900))
                    self.logWindow("after simulated drag to 1300x900")
                }
            }
        }
    }

    private func installMenuBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "IntelPowerMonitor")
        item.button?.image?.isTemplate = true
        item.button?.toolTip = "IntelPowerMonitor"
        statusItem = item

        if ProcessInfo.processInfo.environment["IPM_HEADLESS"] != nil { return }
        menuBarEngine = Self.sharedEngine
        menuBarL10n = Self.sharedL10n

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        refreshMenuBarItem()

        // Only the status-item title needs to tick every second. Rebuilding
        // the whole NSMenu while AppKit is tracking it caused a crash on
        // macOS 26; the menu itself is now rebuilt in menuNeedsUpdate only.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.updateMenuBarTitle() }
        }
    }

    private func updateMenuBarTitle() {
        guard let item = statusItem else { return }
        let reading = menuBarEngine?.latest ?? menuBarEngine?.history.last
        let power = reading.map { String(format: "%.1f", $0.packageW) }
        item.button?.title = power.map { "\($0) W" } ?? ""

        let title = (menuBarL10n?.language ?? .chinese) == .chinese
            ? "实时功耗 \(power ?? "--") W"
            : "Live power \(power ?? "--") W"
        item.menu?.item(withTag: 100)?.title = title
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu(menu)
    }

    private func refreshMenuBarItem() {
        guard let item = statusItem else { return }
        let menu = item.menu ?? {
            let new = NSMenu()
            new.delegate = self
            item.menu = new
            return new
        }()
        rebuildMenu(menu)
    }

    private func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let reading = menuBarEngine?.latest ?? menuBarEngine?.history.last
        let power = reading.map { String(format: "%.1f", $0.packageW) }
        let title = (menuBarL10n?.language ?? .chinese) == .chinese
            ? "实时功耗 \(power ?? "--") W"
            : "Live power \(power ?? "--") W"
        let status = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        status.tag = 100
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(NSMenuItem.separator())

        let showTitle = NSApp.windows.contains(where: { $0.isVisible })
            ? (menuBarL10n?.t(LK.menuHideWindow) ?? "Hide Window")
            : (menuBarL10n?.t(LK.menuShowWindow) ?? "Show Window")
        menu.addItem(withTitle: showTitle,
                     action: #selector(toggleMainWindow), keyEquivalent: "")
        let runTitle = (menuBarEngine?.running ?? false)
            ? (menuBarL10n?.t(LK.menuPauseSampling) ?? "Pause Sampling")
            : (menuBarL10n?.t(LK.menuStartSampling) ?? "Start Sampling")
        menu.addItem(withTitle: runTitle,
                     action: #selector(toggleSampling), keyEquivalent: "r")

        let intervalMenu = NSMenu()
        for ms in [1000, 2000, 5000] {
            let option = NSMenuItem(title: "\(ms / 1000) s",
                                    action: #selector(setIntervalFromMenu(_:)),
                                    keyEquivalent: "")
            option.tag = ms
            option.state = menuBarEngine?.intervalMs == ms ? .on : .off
            intervalMenu.addItem(option)
        }
        let intervalItem = NSMenuItem(title: menuBarL10n?.t(LK.intervalLabel) ?? "Sample Interval",
                                      action: nil, keyEquivalent: "")
        intervalItem.submenu = intervalMenu
        menu.addItem(intervalItem)

        let exportTitle = menuBarL10n?.t(LK.menuExportCSV) ?? "Export CSV…"
        menu.addItem(withTitle: exportTitle,
                     action: #selector(exportFromMenu), keyEquivalent: "e")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: menuBarL10n?.t(LK.menuQuit) ?? "Quit IntelPowerMonitor",
                     action: #selector(quitApp), keyEquivalent: "q")
    }

    @objc private func toggleMainWindow() {
        if let visible = NSApp.windows.first(where: { $0.isVisible }) {
            visible.orderOut(nil)
        } else if let hidden = NSApp.windows.first {
            NSApp.activate(ignoringOtherApps: true)
            hidden.makeKeyAndOrderFront(nil)
        }
        refreshMenuBarItem()
    }

    @objc private func toggleSampling() {
        guard let engine = menuBarEngine else { return }
        engine.running ? engine.stop() : engine.start()
        refreshMenuBarItem()
    }

    @objc private func setIntervalFromMenu(_ sender: NSMenuItem) {
        menuBarEngine?.setInterval(sender.tag)
        refreshMenuBarItem()
    }

    @objc private func exportFromMenu() {
        guard let engine = menuBarEngine,
              let l10n = menuBarL10n else { return }
        engine.requestExport(title: l10n.t(LK.engineExportTitle))
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func logWindow(_ message: String) {
        let info: String
        if let w = NSApp.windows.first {
            info = "frame=\(NSStringFromRect(w.frame)) "
                 + "content=\(NSStringFromSize(w.contentRect(forFrameRect: w.frame).size)) "
                 + "min=\(NSStringFromSize(w.minSize)) "
                 + "resizable=\(w.styleMask.contains(.resizable))"
        } else {
            info = "no window"
        }
        // stderr is unbuffered here, unlike stdout redirected to a file.
        FileHandle.standardError.write(Data(("IPM_WINDOW \(message) | \(info)\n").utf8))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep sampling and the menu-bar item alive when the window is closed.
        false
    }
}
