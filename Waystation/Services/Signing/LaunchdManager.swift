import Foundation

/// Service managing the macOS launchd user agents for silent background re-signing and extension updates.
/// Conforms to Story 3.2 and maintains `org.waystation.autoresign.plist` and `org.waystation.autoupdate.plist`
/// in `~/Library/LaunchAgents/`.
public actor LaunchdManager {
    public static let shared = LaunchdManager()

    public static let agentLabel = "org.waystation.autoresign"
    public static let updateAgentLabel = "org.waystation.autoupdate"

    /// Every 6 hours, like the open app. Clock times rather than `StartInterval`, because launchd skips an
    /// interval that ends while the Mac sleeps but runs a missed clock time on wake.
    nonisolated static let updateSchedule = """
    <key>StartCalendarInterval</key>
        <array>
            <dict><key>Hour</key><integer>3</integer><key>Minute</key><integer>17</integer></dict>
            <dict><key>Hour</key><integer>9</integer><key>Minute</key><integer>17</integer></dict>
            <dict><key>Hour</key><integer>15</integer><key>Minute</key><integer>17</integer></dict>
            <dict><key>Hour</key><integer>21</integer><key>Minute</key><integer>17</integer></dict>
        </array>
    """

    private let fileManager = FileManager.default
    private let processRunner: ProcessRunner

    public init(processRunner: ProcessRunner = .shared) {
        self.processRunner = processRunner
    }

    /// `~/Library/LaunchAgents/`
    public var launchAgentsDirectory: URL {
        let home = fileManager.homeDirectoryForCurrentUser
        return home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchAgents", isDirectory: true)
    }

    /// Destination plist URL: `~/Library/LaunchAgents/<label>.plist`
    private func plistURL(for label: String) -> URL {
        launchAgentsDirectory.appendingPathComponent("\(label).plist")
    }

    /// `~/Library/Logs/Waystation/`
    public var logsDirectory: URL {
        let home = fileManager.homeDirectoryForCurrentUser
        return home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("Waystation", isDirectory: true)
    }

    /// Checks if the re-signing agent's plist file exists on disk.
    public var isAgentInstalled: Bool {
        fileManager.fileExists(atPath: plistURL(for: Self.agentLabel).path)
    }

    /// Synchronizes both background LaunchAgents with app settings.
    public func syncWithSettings(resignEnabled: Bool, intervalDays: Int, updateEnabled: Bool) async {
        if resignEnabled {
            await installAgent(intervalDays: intervalDays)
        } else {
            await uninstallAgent(label: Self.agentLabel)
        }
        if updateEnabled {
            await installAgent(
                label: Self.updateAgentLabel, argument: "--headless-update", logName: "autoupdate", schedule: Self.updateSchedule
            )
        } else {
            await uninstallAgent(label: Self.updateAgentLabel)
        }
    }

    /// Installs and loads the launchd agent to automatically re-sign extensions in the background.
    @discardableResult
    public func installAgent(intervalDays: Int = 5) async -> Bool {
        // Calculate interval in seconds (default: 5 days = 432,000 seconds)
        let schedule = "<key>StartInterval</key>\n    <integer>\(max(1, intervalDays) * 86400)</integer>"
        return await installAgent(
            label: Self.agentLabel, argument: "--headless-resign", logName: "autoresign", schedule: schedule
        )
    }

    nonisolated static func plist(
        label: String, bundleID: String, executablePath: String, argument: String,
        schedule: String, stdoutLog: String, stderrLog: String
    ) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(label)</string>
            <key>AssociatedBundleIdentifiers</key>
            <array>
                <string>\(bundleID)</string>
            </array>
            <key>ProgramArguments</key>
            <array>
                <string>\(executablePath)</string>
                <string>\(argument)</string>
            </array>
            \(schedule)
            <key>RunAtLoad</key>
            <false/>
            <key>ProcessType</key>
            <string>Background</string>
            <key>StandardOutPath</key>
            <string>\(stdoutLog)</string>
            <key>StandardErrorPath</key>
            <string>\(stderrLog)</string>
        </dict>
        </plist>
        """
    }

    @discardableResult
    private func installAgent(label: String, argument: String, logName: String, schedule: String) async -> Bool {
        guard let executablePath = Bundle.main.executablePath else { return false }

        do {
            let launchAgentsDir = launchAgentsDirectory
            let logsDir = logsDirectory
            let targetPlistURL = plistURL(for: label)

            let stdoutLog = logsDir.appendingPathComponent("\(logName).log").path
            let stderrLog = logsDir.appendingPathComponent("\(logName)-error.log").path

            let bundleID = Bundle.main.bundleIdentifier ?? "com.pterodactylstfw.Waystation"

            let plistContent = Self.plist(
                label: label, bundleID: bundleID, executablePath: executablePath, argument: argument,
                schedule: schedule, stdoutLog: stdoutLog, stderrLog: stderrLog
            )

            // Reloading restarts the StartInterval countdown, so opening the app daily would postpone the run forever.
            if (try? String(contentsOf: targetPlistURL, encoding: .utf8)) == plistContent,
               let loaded = try? await processRunner.run(command: "/bin/launchctl", arguments: ["list", label]),
               loaded.isSuccess {
                return true
            }

            // Perform disk I/O in detached task off cooperative thread pool
            try await Task.detached {
                let fm = FileManager.default
                try fm.createDirectory(at: launchAgentsDir, withIntermediateDirectories: true)
                try fm.createDirectory(at: logsDir, withIntermediateDirectories: true)
                try plistContent.write(to: targetPlistURL, atomically: true, encoding: .utf8)
            }.value

            // Unload previous instance if present, then load new agent
            _ = try? await processRunner.run(command: "/bin/launchctl", arguments: ["unload", targetPlistURL.path], onOutputLine: nil)
            _ = try? await processRunner.run(command: "/bin/launchctl", arguments: ["load", targetPlistURL.path], onOutputLine: nil)
            return fileManager.fileExists(atPath: targetPlistURL.path)
        } catch {
            return false
        }
    }

    /// Unloads and removes a launchd background agent.
    private func uninstallAgent(label: String) async {
        let plistURL = plistURL(for: label)
        guard fileManager.fileExists(atPath: plistURL.path) else { return }

        _ = try? await processRunner.run(command: "/bin/launchctl", arguments: ["unload", plistURL.path], onOutputLine: nil)
        try? fileManager.removeItem(at: plistURL)
    }
}
