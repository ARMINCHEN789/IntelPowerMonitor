// SPDX-License-Identifier: BSD-3-Clause
// Requests administrator rights once and relaunches the app into the current
// GUI session as root. The app itself is not a privileged helper: this is the
// same model already documented for `sudo open IntelPowerMonitor.app`.
import AppKit
import Foundation
import Darwin

enum PrivilegedLauncher {
    static var isRoot: Bool { geteuid() == 0 }

    static var elevationAttempted: Bool {
        CommandLine.arguments.contains("--elevation-attempt")
    }

    static var isHeadlessTest: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["IPM_FORCE_BACKEND"] != nil
            || env["IPM_HEADLESS"] == "1"
            || env["IPM_DEBUG_DUMP"] == "1"
    }

    /// Returns nil when the relaunch request was accepted, or a human-readable
    /// error when authorization was cancelled or AppleScript failed.
    static func relaunchAsAdministrator(language: AppLanguage) -> String? {
        guard !isRoot else { return nil }
        guard !isHeadlessTest else { return "headless test" }

        let appPath = Bundle.main.bundlePath
        let exe = Bundle.main.executablePath
            ?? appPath + "/Contents/MacOS/IntelPowerMonitor"
        // Execute the Mach-O directly instead of going through LaunchServices:
        // `open -a` re-launches the bundle as the console user, so the new
        // instance would be exactly as unprivileged as this one. `launchctl
        // asuser` keeps it inside the GUI session (WindowServer, TCC, Dock)
        // while the process itself stays root.
        //
        // The trailing `&` matters: `do shell script` is synchronous and would
        // otherwise block until the elevated app quits. Output is redirected so
        // AppleScript does not hold an open pipe on the child.
        let shell = "/usr/bin/nohup /usr/bin/launchctl asuser "
            + "$(/usr/bin/stat -f %u /dev/console) "
            + "\(shellQuote(exe)) --elevation-attempt --language=\(language.rawValue) "
            + "> /tmp/ipm-elevated.log 2>&1 &"
        let source = "do shell script \(appleScriptQuote(shell)) with administrator privileges"

        guard let script = NSAppleScript(source: source) else {
            return "NSAppleScript unavailable"
        }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
        if let error = error {
            if let message = error[NSAppleScript.errorMessage] as? String {
                return message
            }
            return "authorization failed"
        }
        return nil
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptQuote(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
