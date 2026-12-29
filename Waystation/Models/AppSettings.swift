import SwiftUI

/// User interface appearance modes.
public enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    public var id: String { rawValue }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Central user preferences coordinator for Waystation.
/// Conforms to AD-1 and persists settings in UserDefaults.
@Observable
@MainActor
public final class AppSettings {
    public static let shared = AppSettings()

    private enum Keys {
        static let theme = "app_theme"
        static let autoResignEnabled = "auto_resign_enabled"
        static let autoResignIntervalDays = "auto_resign_interval_days"
        static let customSigningIdentity = "custom_signing_identity"
        static let autoOpenSafariOnInstall = "auto_open_safari_on_install"
        static let autoToggleSafariDevelopOption = "auto_toggle_safari_develop_option"
        static let autoUpdateExtensions = "auto_update_extensions"
        static let notifyNewVersions = "notify_new_versions"
        static let lastExtensionCheck = "last_extension_check"
        static let lastReleaseCheck = "last_release_check"
    }

    private var launchdSyncTask: Task<Void, Never>?

    public var theme: AppTheme {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: Keys.theme)
        }
    }

    public var autoResignEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoResignEnabled, forKey: Keys.autoResignEnabled)
            scheduleLaunchdSync()
        }
    }

    public var autoResignIntervalDays: Int {
        didSet {
            UserDefaults.standard.set(autoResignIntervalDays, forKey: Keys.autoResignIntervalDays)
            scheduleLaunchdSync()
        }
    }

    public var customSigningIdentity: String {
        didSet {
            UserDefaults.standard.set(customSigningIdentity, forKey: Keys.customSigningIdentity)
        }
    }

    public var autoOpenSafariOnInstall: Bool {
        didSet {
            UserDefaults.standard.set(autoOpenSafariOnInstall, forKey: Keys.autoOpenSafariOnInstall)
        }
    }

    public var autoToggleSafariDevelopOption: Bool {
        didSet {
            UserDefaults.standard.set(autoToggleSafariDevelopOption, forKey: Keys.autoToggleSafariDevelopOption)
        }
    }

    public var autoUpdateExtensions: Bool {
        didSet {
            UserDefaults.standard.set(autoUpdateExtensions, forKey: Keys.autoUpdateExtensions)
            scheduleLaunchdSync()
        }
    }

    /// Shows the banner when GitHub has a newer Waystation. Off also stops the automatic check.
    public var notifyNewVersions: Bool {
        didSet { UserDefaults.standard.set(notifyNewVersions, forKey: Keys.notifyNewVersions) }
    }

    /// When the Chrome Web Store last answered, for the open app or for a background run.
    public var lastExtensionCheck: Date? {
        didSet { UserDefaults.standard.set(lastExtensionCheck, forKey: Keys.lastExtensionCheck) }
    }

    /// When GitHub last answered about new Waystation versions.
    public var lastReleaseCheck: Date? {
        didSet { UserDefaults.standard.set(lastReleaseCheck, forKey: Keys.lastReleaseCheck) }
    }

    public init() {
        let savedTheme = UserDefaults.standard.string(forKey: Keys.theme) ?? AppTheme.system.rawValue
        self.theme = AppTheme(rawValue: savedTheme) ?? .system

        self.autoResignEnabled = UserDefaults.standard.object(forKey: Keys.autoResignEnabled) as? Bool ?? true
        self.autoResignIntervalDays = UserDefaults.standard.object(forKey: Keys.autoResignIntervalDays) as? Int ?? 5
        self.customSigningIdentity = UserDefaults.standard.string(forKey: Keys.customSigningIdentity) ?? ""
        self.autoOpenSafariOnInstall = UserDefaults.standard.object(forKey: Keys.autoOpenSafariOnInstall) as? Bool ?? true
        self.autoToggleSafariDevelopOption = UserDefaults.standard.object(forKey: Keys.autoToggleSafariDevelopOption) as? Bool ?? false
        self.autoUpdateExtensions = UserDefaults.standard.object(forKey: Keys.autoUpdateExtensions) as? Bool ?? true
        self.notifyNewVersions = UserDefaults.standard.object(forKey: Keys.notifyNewVersions) as? Bool ?? true
        self.lastExtensionCheck = UserDefaults.standard.object(forKey: Keys.lastExtensionCheck) as? Date
        self.lastReleaseCheck = UserDefaults.standard.object(forKey: Keys.lastReleaseCheck) as? Date
    }

    private func scheduleLaunchdSync() {
        launchdSyncTask?.cancel()
        launchdSyncTask = Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            await updateLaunchdAgent()
        }
    }

    /// Installs, refreshes or removes both background agents to match the settings.
    public func updateLaunchdAgent() async {
        await LaunchdManager.shared.syncWithSettings(
            resignEnabled: autoResignEnabled,
            intervalDays: autoResignIntervalDays,
            updateEnabled: autoUpdateExtensions
        )
    }
}
