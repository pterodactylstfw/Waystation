import Foundation
import AppKit

/// Status of the Safari "Allow Unsigned Extensions" developer setting.
public enum SafariUnsignedStatus: Sendable, Equatable {
    case enabled
    case disabled
    case safariNotRunning
    case developMenuMissing
    case accessibilityRequired
    case unknown(String)

    nonisolated public static func == (lhs: SafariUnsignedStatus, rhs: SafariUnsignedStatus) -> Bool {
        switch (lhs, rhs) {
        case (.enabled, .enabled): return true
        case (.disabled, .disabled): return true
        case (.safariNotRunning, .safariNotRunning): return true
        case (.developMenuMissing, .developMenuMissing): return true
        case (.accessibilityRequired, .accessibilityRequired): return true
        case (.unknown(let a), .unknown(let b)): return a == b
        default: return false
        }
    }
}

/// Comprehensive health status of Safari for running converted web extensions.
public struct SafariHealthStatus: Sendable, Equatable {
    public let isSafariRunning: Bool
    public let unsignedStatus: SafariUnsignedStatus
    public let hasAccessibility: Bool

    nonisolated public init(
        isSafariRunning: Bool,
        unsignedStatus: SafariUnsignedStatus,
        hasAccessibility: Bool
    ) {
        self.isSafariRunning = isSafariRunning
        self.unsignedStatus = unsignedStatus
        self.hasAccessibility = hasAccessibility
    }

    nonisolated public static func == (lhs: SafariHealthStatus, rhs: SafariHealthStatus) -> Bool {
        lhs.isSafariRunning == rhs.isSafariRunning &&
        lhs.unsignedStatus == rhs.unsignedStatus &&
        lhs.hasAccessibility == rhs.hasAccessibility
    }
}

/// Service managing Safari extension registration, lifecycle launch, and assistive accessibility automation.
/// Conforms to AD-2, HIG, and macOS security sandboxing guidelines.
public actor SafariAutomationService {
    public static let shared = SafariAutomationService()

    private let processRunner: ProcessRunner
    private let registry: ExtensionRegistry
    private let lsregisterPath = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    /// Safari PIDs in which Waystation has *seen* the checkbox on. Safari resets the setting only on quit,
    /// so a match means "still on unless you unchecked it by hand". Never used to infer "off".
    private var seenEnabledPIDs: Set<Int> = []

    /// Words that identify Safari UI by title, per language. Everything else is found by structure or
    /// keyboard shortcut so a non-English Safari still works. Add a language by adding its word here.
    /// shortcut: Romanian words are best guesses; if the log shows "not found", paste the listed titles.
    nonisolated static let unsignedKeywords = ["unsigned", "nesemnat", "nesemnate"]
    nonisolated static let developerSettingsKeywords = ["developer settings", "dezvoltator", "dezvoltare"]

    /// AppleScript handlers shared by every script below.
    /// The Develop menu is the one holding ⌥⌘I (Show Web Inspector), which is the same in every language.
    nonisolated private static var scriptHelpers: String {
        func list(_ words: [String]) -> String { "{" + words.map { "\"\($0)\"" }.joined(separator: ", ") + "}" }
        return """
        on findDevelopMenu(p)
            tell application "System Events"
                set mb to menu bar 1 of p
                repeat with i from (count of menu bar items of mb) to 2 by -1
                    try
                        set m to menu 1 of menu bar item i of mb
                        repeat with mi in menu items of m
                            try
                                if (value of attribute "AXMenuItemCmdChar" of mi) is "I" and (value of attribute "AXMenuItemCmdModifiers" of mi) is 2 then return m
                            end try
                        end repeat
                    end try
                end repeat
            end tell
            return missing value
        end findDevelopMenu

        on hasWord(t, kws)
            if t is missing value then return false
            repeat with k in kws
                if (t as text) contains (k as text) then return true
            end repeat
            return false
        end hasWord

        on findUnsignedCheckbox(p)
            tell application "System Events"
                repeat with w in windows of p
                    try
                        repeat with chk in checkboxes of group 1 of group 1 of w
                            if my hasWord(name of chk, \(list(unsignedKeywords))) then return contents of chk
                        end repeat
                    end try
                end repeat
            end tell
            return missing value
        end findUnsignedCheckbox

        on openDeveloperSettings(p)
            set devMenu to my findDevelopMenu(p)
            if devMenu is missing value then return "DEVELOP_MENU_MISSING"
            tell application "System Events"
                set titles to {}
                repeat with mi in menu items of devMenu
                    try
                        set t to name of mi
                        if my hasWord(t, \(list(developerSettingsKeywords))) then
                            click mi
                            return "OPENED"
                        end if
                        if t is not missing value then set end of titles to t
                    end try
                end repeat
            end tell
            set AppleScript's text item delimiters to " | "
            return "SETTINGS_ITEM_NOT_FOUND: " & (titles as text)
        end openDeveloperSettings

        """
    }

    public init(
        processRunner: ProcessRunner = .shared,
        registry: ExtensionRegistry = .shared
    ) {
        self.processRunner = processRunner
        self.registry = registry
    }

    /// Checks if Waystation currently has macOS Accessibility permissions for GUI automation.
    nonisolated public func isAccessibilityGranted() -> Bool {
        AXIsProcessTrusted()
    }

    /// Checks if Safari is currently running in memory.
    nonisolated public func isSafariRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").isEmpty
    }

    /// Returns the PID of the active Safari instance, if running.
    nonisolated public func currentSafariPID() -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first?.processIdentifier
    }

    /// Prompts the macOS system prompt to request Accessibility permissions for Waystation.
    nonisolated public func requestAccessibilityPrompt() {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        AXIsProcessTrustedWithOptions(options)
    }

    nonisolated public func requestAccessibilityPermission() {
        requestAccessibilityPrompt()
    }

    /// Forgets PIDs of Safari instances that have quit (quitting resets the setting).
    private func cleanTerminatedPIDs() {
        let running = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").map { Int($0.processIdentifier) })
        seenEnabledPIDs.formIntersection(running)
    }

    /// Evaluates current Safari extension readiness and unsigned extensions toggle state.
    public func checkSafariHealth(forceFreshCheck: Bool = false) async -> SafariHealthStatus {
        await checkHealth(forceFreshCheck: forceFreshCheck)
    }

    public func checkHealth(forceFreshCheck: Bool = false) async -> SafariHealthStatus {
        guard isSafariRunning() else {
            cleanTerminatedPIDs()
            return SafariHealthStatus(
                isSafariRunning: false,
                unsignedStatus: .safariNotRunning,
                hasAccessibility: isAccessibilityGranted()
            )
        }

        guard isAccessibilityGranted() else {
            return SafariHealthStatus(
                isSafariRunning: true,
                unsignedStatus: .accessibilityRequired,
                hasAccessibility: false
            )
        }

        cleanTerminatedPIDs()
        let unsignedStatus = await inspectSafariUnsignedSetting()

        return SafariHealthStatus(
            isSafariRunning: true,
            unsignedStatus: unsignedStatus,
            hasAccessibility: true
        )
    }

    /// Reads the "Allow unsigned extensions" checkbox if Safari's Developer settings are open. Passive:
    /// opens no windows. When the checkbox can't be seen, reports what was last *seen* in this Safari
    /// process, or `.unknown` — it never guesses "off".
    private func inspectSafariUnsignedSetting() async -> SafariUnsignedStatus {
        let script = Self.scriptHelpers + """
        tell application "System Events"
            if not (exists (first process whose bundle identifier is "com.apple.Safari")) then return "NOT_RUNNING"
            set p to first process whose bundle identifier is "com.apple.Safari"
        end tell
        if my findDevelopMenu(p) is missing value then return "DEVELOP_MENU_MISSING"
        set chk to my findUnsignedCheckbox(p)
        if chk is missing value then return "UNKNOWN"
        tell application "System Events"
            if (value of chk) is 1 then return "ENABLED"
        end tell
        return "DISABLED"
        """

        guard let result = try? await processRunner.run(command: "/usr/bin/osascript", arguments: ["-e", script], onOutputLine: nil) else {
            return .unknown("Could not read Safari's settings")
        }
        let output = result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let safariPID = currentSafariPID() else { return .safariNotRunning }
        let pid = Int(safariPID)

        switch output {
        case "NOT_RUNNING": return .safariNotRunning
        case "DEVELOP_MENU_MISSING": return .developMenuMissing
        case "ENABLED":
            seenEnabledPIDs.insert(pid)
            return .enabled
        case "DISABLED":
            seenEnabledPIDs.remove(pid)
            return .disabled
        default:
            if seenEnabledPIDs.contains(pid) { return .enabled }
            if !result.standardError.isEmpty {
                return .unknown("Could not read Safari's settings")
            }
            return .unknown("Unsigned extensions: status unknown")
        }
    }

    /// Opens Safari's Developer settings (found by shortcut and keyword, not by English menu titles).
    public func openSafariDeveloperSettings(onOutputLine: (@Sendable (String) -> Void)? = nil) async {
        let script = Self.scriptHelpers + """
        tell application "Safari" to activate
        tell application "System Events"
            set p to first process whose bundle identifier is "com.apple.Safari"
            set frontmost of p to true
        end tell
        return my openDeveloperSettings(p)
        """
        if let result = try? await processRunner.run(command: "/usr/bin/osascript", arguments: ["-e", script], onOutputLine: nil) {
            let out = result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            if out != "OPENED" { onOutputLine?("[Safari] Could not open Developer settings: \(out)") }
        }
    }

    public func openDeveloperSettings(onOutputLine: (@Sendable (String) -> Void)? = nil) async {
        await openSafariDeveloperSettings(onOutputLine: onOutputLine)
    }

    /// Registers all installed container apps with macOS LaunchServices and PlugInKit so Safari extension manager detects them without opening any app windows.
    public func registerAllContainers(onOutputLine: (@Sendable (String) -> Void)? = nil) async {
        do {
            let extensions = try await registry.loadAll()
            for ext in extensions {
                let appURL = ext.containerAppURL
                guard FileManager.default.fileExists(atPath: appURL.path) else { continue }

                // 1. Register silently with LaunchServices database
                let args = ["-f", appURL.path]
                _ = try? await processRunner.run(command: lsregisterPath, arguments: args, onOutputLine: nil)

                // 2. Register extension plugin(s) directly with PlugInKit
                let pluginsDir = appURL.appendingPathComponent("Contents/PlugIns")
                if let plugins = try? FileManager.default.contentsOfDirectory(at: pluginsDir, includingPropertiesForKeys: nil) {
                    for plugin in plugins where plugin.pathExtension == "appex" {
                        _ = try? await processRunner.run(
                            command: "/usr/bin/pluginkit",
                            arguments: ["-a", plugin.path],
                            onOutputLine: nil
                        )
                    }
                }

                onOutputLine?("[Safari] Registered extension bundle: '\(ext.name)'")
            }
        } catch {
            onOutputLine?("[Safari] Note: Registry check failed: \(error.localizedDescription)")
        }
    }

    /// Reverse of `registerAllContainers` for one app: drops its .appex plug-ins from PlugInKit and the
    /// app from LaunchServices. Call before deleting the bundle, since both tools need the path on disk.
    public func unregisterContainer(at appURL: URL, onOutputLine: (@Sendable (String) -> Void)? = nil) async {
        guard appURL.pathExtension == "app", FileManager.default.fileExists(atPath: appURL.path) else { return }

        let pluginsDir = appURL.appendingPathComponent("Contents/PlugIns")
        if let plugins = try? FileManager.default.contentsOfDirectory(at: pluginsDir, includingPropertiesForKeys: nil) {
            for plugin in plugins where plugin.pathExtension == "appex" {
                _ = try? await processRunner.run(command: "/usr/bin/pluginkit", arguments: ["-r", plugin.path], onOutputLine: nil)
            }
        }
        _ = try? await processRunner.run(command: lsregisterPath, arguments: ["-u", appURL.path], onOutputLine: nil)
        onOutputLine?("[Safari] Unregistered '\(appURL.lastPathComponent)' from PlugInKit and LaunchServices.")
    }

    /// Prepares extensions, launches Safari, and assists the user in activating unsigned extensions.
    public func launchSafariAndPrepare(
        autoToggleDevelopOption: Bool = false,
        onOutputLine: (@Sendable (String) -> Void)? = nil
    ) async {
        onOutputLine?("[Safari] Preparing installed extensions for Safari session...")

        // 1. Register container apps silently via LaunchServices & PlugInKit (no windows)
        await registerAllContainers(onOutputLine: onOutputLine)

        // 2. Launch or activate Safari
        onOutputLine?("[Safari] Launching Safari...")
        _ = try? await processRunner.run(command: "/usr/bin/open", arguments: ["-a", "Safari"], onOutputLine: onOutputLine)

        // Give Safari a moment to initialize its menu bar
        try? await Task.sleep(nanoseconds: 400_000_000)

        // 3. Attempt automated toggle if enabled and Accessibility is granted
        if autoToggleDevelopOption {
            if isAccessibilityGranted() {
                onOutputLine?("[Safari] Attempting automated activation of 'Allow Unsigned Extensions'...")
                _ = await toggleAllowUnsignedExtensions(onOutputLine: onOutputLine)
            } else {
                onOutputLine?("[Safari] Accessibility permission not yet granted for automatic menu clicking.")
                onOutputLine?("[Safari] Tip: Grant permission in System Settings > Privacy & Security > Accessibility.")
            }
        }

        onOutputLine?("[Safari] Ready! In Safari, ensure Develop > 'Allow Unsigned Extensions' is enabled.")
        onOutputLine?("[Safari] Pro-tip: Keep Safari running in the background (close windows with ⌘W, do not ⌘Q) to maintain extensions active indefinitely.")
    }

    /// Turns on "Allow unsigned extensions", opening Developer settings if needed. Returns true when the
    /// checkbox reads on, or when Safari is waiting for the user's password/Touch ID to confirm it.
    @discardableResult
    public func toggleAllowUnsignedExtensions(onOutputLine: (@Sendable (String) -> Void)? = nil) async -> Bool {
        let script = Self.scriptHelpers + """
        tell application "Safari" to activate
        tell application "System Events"
            set p to first process whose bundle identifier is "com.apple.Safari"
            set frontmost of p to true
        end tell
        delay 0.3
        set chk to my findUnsignedCheckbox(p)
        if chk is missing value then
            set opened to my openDeveloperSettings(p)
            if opened is not "OPENED" then return opened
            delay 0.6
            set chk to my findUnsignedCheckbox(p)
        end if
        if chk is missing value then
            set titles to {}
            tell application "System Events"
                try
                    repeat with c in checkboxes of group 1 of group 1 of window 1 of p
                        set end of titles to (name of c as text)
                    end repeat
                end try
            end tell
            set AppleScript's text item delimiters to " | "
            return "CHECKBOX_NOT_FOUND: " & (titles as text)
        end if
        tell application "System Events"
            if (value of chk) is 0 then
                click chk
                delay 0.4
            end if
            if (value of chk) is 1 then return "ENABLED"
        end tell
        return "AUTH_PENDING"
        """

        do {
            let result = try await processRunner.run(command: "/usr/bin/osascript", arguments: ["-e", script], onOutputLine: nil)
            let out = result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            switch out {
            case "ENABLED":
                if let pid = currentSafariPID() { seenEnabledPIDs.insert(Int(pid)) }
                onOutputLine?("[Safari] 'Allow unsigned extensions' is on.")
                return true
            case "AUTH_PENDING":
                // Not recorded as enabled: the next status check reads the checkbox after the user confirms.
                onOutputLine?("[Safari] Confirm with your password or Touch ID in Safari to finish enabling unsigned extensions.")
                return true
            case "DEVELOP_MENU_MISSING":
                onOutputLine?("[Safari] The Develop menu is off. Turn on 'Show features for web developers' in Safari Settings > Advanced.")
                return false
            default:
                let err = result.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
                onOutputLine?("[Safari] Could not turn on unsigned extensions: \(out.isEmpty ? err : out)")
                return false
            }
        } catch {
            onOutputLine?("[Safari] Could not run the Safari automation script: \(error.localizedDescription)")
            return false
        }
    }
}
