// SPDX-License-Identifier: BSD-3-Clause
// IntelPowerMonitor 0.1.1 - macOS real-time Intel CPU power telemetry.
import SwiftUI
import AppKit

@main
struct IntelPowerMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var engine = MonitorEngine()
    @StateObject private var l10n = Localization()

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

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let debugWindow = ProcessInfo.processInfo.environment["IPM_DEBUG_WINDOW"] != nil
    private let testResize  = ProcessInfo.processInfo.environment["IPM_DEBUG_RESIZE"] != nil

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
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
        true
    }
}
