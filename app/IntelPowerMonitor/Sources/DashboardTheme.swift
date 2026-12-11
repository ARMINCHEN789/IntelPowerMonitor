// SPDX-License-Identifier: BSD-3-Clause
// Lightweight theme selection for the Power-Gadget-style dashboard.
import SwiftUI
import AppKit

enum DashboardTheme: String, CaseIterable, Identifiable {
    case system
    case dark
    case light

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .system: return LK.themeSystem
        case .dark: return LK.themeDark
        case .light: return LK.themeLight
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .dark: return "moon.fill"
        case .light: return "sun.max.fill"
        }
    }

    /// Explicit scheme for dark/light; nil means "follow the system".
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    func resolvedScheme(_ system: ColorScheme) -> ColorScheme {
        switch self {
        case .system: return system
        case .dark: return .dark
        case .light: return .light
        }
    }
}

/// Tracks the macOS light/dark appearance so that the "follow system" theme
/// actually swaps palettes when the OS switches (daylight/dark schedule,
/// System Settings change, or a manual appearance toggle), without needing
/// to relaunch the app.
final class SystemAppearance: ObservableObject {
    @Published private(set) var scheme: ColorScheme = SystemAppearance.current

    private var distributedObserver: NSObjectProtocol?
    private var kvoToken: NSKeyValueObservation?

    init() {
        // KVO on effectiveAppearance is the canonical, reliable signal on
        // macOS 10.14+; it fires whenever Aqua <-> DarkAqua is resolved.
        kvoToken = NSApp?.observe(\.effectiveAppearance, options: [.initial, .new]) {
            [weak self] _, _ in
            DispatchQueue.main.async { self?.scheme = SystemAppearance.current }
        }
        // Distributed notification is a fallback for scheduled/OS-wide flips.
        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async {
                self?.scheme = SystemAppearance.current
            }
        }
    }

    deinit {
        if let distributedObserver {
            DistributedNotificationCenter.default().removeObserver(distributedObserver)
        }
        kvoToken?.invalidate()
    }

    static var current: ColorScheme {
        let appearance = NSApp?.effectiveAppearance ?? NSAppearance(named: .aqua)
        return appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    }
}

/// App version and build/revision number, read from the bundle so both are
/// always consistent with Info.plist (and shown in About / footer).
enum AppInfo {
    static let version: String =
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.2.0"
    static let build: String =
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "0"

    static var versionLine: String { "\(version) (\(build))" }
}
