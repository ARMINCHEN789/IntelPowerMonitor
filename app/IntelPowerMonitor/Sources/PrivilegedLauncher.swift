// SPDX-License-Identifier: BSD-3-Clause
// Requests administrator rights once and relaunches the app into the current
// GUI session as root. The app itself is not a privileged helper: this is the
// same model already documented for `sudo open IntelPowerMonitor.app`.
import AppKit
import Foundation
import Darwin

enum PrivilegedLauncher {
    /// Returned when no pcm-sensor-server binary can be found. The UI turns
    /// this marker into a localized "install PCM first" message.
    static let pcmBinaryMissing = "pcm-sensor-server not found"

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

    /// Starts pcm-sensor-server once with administrator rights. The process is
    /// detached from the authorization host so it keeps running after this app
    /// exits, and it is bound to localhost instead of all interfaces.
    static func startPcmSensorServer() -> String? {
        if pcmSensorServerRunning() { return nil }
        guard !isHeadlessTest else { return "headless test" }

        guard let binary = pcmSensorServerPath() else { return Self.pcmBinaryMissing }

        // `do shell script ... with administrator privileges` already runs as
        // root. `nohup` fails here ("can't detach from console"), and the
        // documented CLI flags are `-l` / `-p`, not host:port. PCM's own `-d`
        // daemonizes the service, so no nohup or extra sudo is needed.
        let shell = "\(shellQuote(binary)) -d -l 127.0.0.1 -p 9738 "
            + "> /tmp/ipm-pcm-sensor-server.log 2>&1 < /dev/null"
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

    private static func pcmSensorServerPath() -> String? {
        let task = Process()
        task.launchPath = "/bin/bash"
        task.arguments = ["-lc", "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH; command -v pcm-sensor-server"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let path = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) else { return nil }
            return path
        } catch {
            return nil
        }
    }

    static func pcmSensorServerRunning() -> Bool {
        let task = Process()
        task.launchPath = "/usr/bin/pgrep"
        task.arguments = ["-f", "[p]cm-sensor-server"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return task.terminationStatus == 0 && !data.isEmpty
        } catch {
            return false
        }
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
        let shell = "/usr/bin/launchctl asuser "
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
