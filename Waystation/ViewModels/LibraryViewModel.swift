import SwiftUI
import AppKit

/// ViewModel driving Tab 3 (Library): extension list, search filter, expiration warnings, and batch re-signing.
/// Conforms to Story 3.1, Story 3.2, Story 3.3, and Swift 6 concurrency specifications.
@Observable
@MainActor
public final class LibraryViewModel {
    public var extensions: [InstalledExtension] = []
    public var searchText: String = ""
    public var isLoading: Bool = false
    public var errorMessage: String?
    public var extensionToUninstall: InstalledExtension?
    public var showUninstallConfirmation: Bool = false

    // Story 3.2: Re-signing state
    public var isResigningAll: Bool = false
    public var resigningExtensionName: String?

    // Signature Verification & Real-time Safari Health State
    public var signatureStatuses: [String: SignatureVerificationResult] = [:]
    public var isVerifyingSignatures: Bool = false
    public var safariStatus: SafariHealthStatus?
    public var isCheckingSafari: Bool = false

    // Web Store updates: extension ID -> newer version available on the Chrome Web Store.
    public var availableUpdates: [String: String] = [:]
    /// How many extensions the last check got no answer for.
    public private(set) var failedUpdateChecks = 0
    public var updatingExtensionID: String?
    /// Hands a downloaded .crx to the conversion pipeline (wired by AppState, same path as Store installs).
    public var onReinstall: (@MainActor (URL, String) async -> Void)?

    public let logDrawerViewModel: LogDrawerViewModel?
    private let registry: ExtensionRegistry
    private let signingManager: SigningManager

    // Lifecycle observers for real-time Safari process detection
    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultNotificationObservers: [NSObjectProtocol] = []

    public init(
        registry: ExtensionRegistry = .shared,
        signingManager: SigningManager = .shared,
        logDrawerViewModel: LogDrawerViewModel? = nil
    ) {
        self.registry = registry
        self.signingManager = signingManager
        self.logDrawerViewModel = logDrawerViewModel ?? .shared
    }

    /// Automatically observes Safari launches, quits (⌘Q), and window activations in real time.
    public func startObservingSafariLifecycle() {
        guard workspaceObservers.isEmpty && defaultNotificationObservers.isEmpty else { return }

        let wsCenter = NSWorkspace.shared.notificationCenter

        let termObs = wsCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == "com.apple.Safari" else { return }
            Task { @MainActor [weak self] in
                await self?.checkSafariHealth()
            }
        }

        let launchObs = wsCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == "com.apple.Safari" else { return }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 500_000_000)
                await self?.checkSafariHealth()
            }
        }

        let activateObs = wsCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == "com.apple.Safari" else { return }
            Task { @MainActor [weak self] in
                await self?.checkSafariHealth()
            }
        }

        workspaceObservers = [termObs, launchObs, activateObs]

        let appFocusObs = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.checkSafariHealth()
            }
        }

        defaultNotificationObservers = [appFocusObs]
    }

    /// Cleans up observers when the view disappears.
    public func stopObservingSafariLifecycle() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers {
            wsCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()

        for obs in defaultNotificationObservers {
            NotificationCenter.default.removeObserver(obs)
        }
        defaultNotificationObservers.removeAll()
    }

    /// Filtered extensions matching the user's search query (Story 3.1).
    public var filteredExtensions: [InstalledExtension] {
        guard !searchText.trimmingCharacters(in: .whitespaces).isEmpty else {
            return extensions
        }
        let query = searchText.lowercased()
        return extensions.filter { ext in
            ext.name.lowercased().contains(query) ||
            ext.bundleIdentifier.lowercased().contains(query) ||
            ext.version.lowercased().contains(query)
        }
    }

    /// Loads all installed extensions from the registry and checks their real-time status.
    public func loadExtensions() async {
        isLoading = true
        errorMessage = nil
        do {
            let loaded = try await registry.loadAll()
            self.extensions = loaded.sorted { $0.installedDate > $1.installedDate }
            isLoading = false
            await verifyAllSignatures()
            await checkForUpdates()
        } catch {
            self.errorMessage = "Failed to load extensions: \(error.localizedDescription)"
            self.isLoading = false
        }
    }

    /// Verifies the codesign and gatekeeper validity of each installed extension in parallel.
    public func verifyAllSignatures() async {
        isVerifyingSignatures = true
        var results: [String: SignatureVerificationResult] = [:]

        for ext in extensions {
            let status = await signingManager.verifySignature(for: ext.containerAppURL)
            results[ext.id] = status
        }

        self.signatureStatuses = results
        self.isVerifyingSignatures = false
    }

    /// Asks the Chrome Web Store for newer versions of extensions keyed by a real Chrome ID.
    /// Entries without one (unpacked folders with no manifest `key`) are skipped.
    public func checkForUpdates() async {
        var found: [String: String] = [:]
        var failed = 0
        let checkable = extensions.filter { $0.id.range(of: "^[a-z]{32}$", options: .regularExpression) != nil }
        for ext in checkable {
            do {
                if let newer = try await CRXDownloader.shared.latestVersion(extensionId: ext.id, installedVersion: ext.version) {
                    found[ext.id] = newer
                }
            } catch {
                failed += 1
                logDrawerViewModel?.append(line: "[Updates] Could not check '\(ext.name)': \(error.localizedDescription)")
            }
        }
        availableUpdates = found
        failedUpdateChecks = failed
        // Offline, every check fails and nothing was learned.
        if failed == 0 || failed < checkable.count { AppSettings.shared.lastExtensionCheck = Date() }
        if !found.isEmpty {
            logDrawerViewModel?.append(line: "[Updates] \(found.count) update(s) available on the Chrome Web Store.")
        }
    }

    /// Installed extensions that have a newer Web Store version, in Library order.
    nonisolated static func extensionsWithUpdates(_ extensions: [InstalledExtension], _ updates: [String: String]) -> [InstalledExtension] {
        extensions.filter { updates[$0.id] != nil }
    }

    /// Downloads the latest .crx for `ext` and reinstalls it through the normal conversion pipeline.
    public func updateExtension(_ ext: InstalledExtension) async {
        guard updatingExtensionID == nil else { return }
        updatingExtensionID = ext.id
        defer { updatingExtensionID = nil }
        logDrawerViewModel?.append(line: "[Updates] Downloading the latest '\(ext.name)' from the Chrome Web Store...")
        do {
            let crxURL = try await CRXDownloader.shared.downloadCRX(extensionId: ext.id)
            await onReinstall?(crxURL, ext.id)
            await loadExtensions()
        } catch {
            errorMessage = "Could not update '\(ext.name)': \(error.localizedDescription)"
        }
    }

    /// Checks Safari's running state, Develop menu, and "Allow Unsigned Extensions" toggle.
    public func checkSafariHealth() async {
        isCheckingSafari = true
        let status = await SafariAutomationService.shared.checkSafariHealth()
        self.safariStatus = status
        self.isCheckingSafari = false
    }

    /// Requests automated toggle of "Allow Unsigned Extensions" in Safari.
    public func toggleSafariUnsignedExtensions() async {
        _ = await SafariAutomationService.shared.toggleAllowUnsignedExtensions { [weak self] line in
            Task { @MainActor [weak self] in
                self?.logDrawerViewModel?.append(line: line)
            }
        }
        try? await Task.sleep(nanoseconds: 800_000_000)
        await checkSafariHealth()
    }

    /// Re-signs every installed extension through `SigningManager.reSignAll`, the same path the
    /// launchd agent uses. Only verified successes move an extension's `lastSignedDate`.
    public func reSignAll() async {
        guard !isResigningAll else { return }
        isResigningAll = true
        errorMessage = nil
        logDrawerViewModel?.isStreaming = true
        logDrawerViewModel?.append(line: "--- Re-signing all extensions ---")

        let log: @Sendable (String) -> Void = { [weak self] line in
            Task { @MainActor [weak self] in self?.logDrawerViewModel?.append(line: line) }
        }
        let progress: @Sendable (Int, Int, String) -> Void = { [weak self] _, _, name in
            Task { @MainActor [weak self] in self?.resigningExtensionName = name }
        }

        do {
            let report = try await signingManager.reSignAll(onProgress: progress, onOutputLine: log)
            extensions = report.updated.sorted { $0.installedDate > $1.installedDate }
            if !report.failed.isEmpty {
                errorMessage = "Could not re-sign: " + report.failed.map(\.name).joined(separator: ", ") + ". See the log for details."
            }
        } catch {
            errorMessage = "Re-signing failed: \(error.localizedDescription)"
        }

        isResigningAll = false
        resigningExtensionName = nil
        logDrawerViewModel?.isStreaming = false
        await verifyAllSignatures()
    }

    /// Prompts user confirmation before uninstalling an extension (Story 3.3).
    public func requestUninstall(_ ext: InstalledExtension) {
        self.extensionToUninstall = ext
        self.showUninstallConfirmation = true
    }

    /// Confirms and performs uninstallation of the active extension (Story 3.3).
    public func confirmUninstall() async {
        guard let ext = extensionToUninstall else { return }
        errorMessage = nil

        do {
            let lock = try await ExtensionLock.acquire(in: registry.appSupportDirectory)
            defer { lock.release() }
            try await registry.remove(id: ext.id)

            // Unregister from PlugInKit/LaunchServices while the bundle still exists, then delete it.
            let appURL = ext.containerAppURL
            await SafariAutomationService.shared.unregisterContainer(at: appURL)
            if FileManager.default.fileExists(atPath: appURL.path) {
                do {
                    try FileManager.default.removeItem(at: appURL)
                } catch {
                    errorMessage = "'\(ext.name)' was removed from the Library, but its app is still at \(appURL.path): \(error.localizedDescription)"
                }
            }

            // Read from disk, not `extensions`, which can be stale or not yet loaded. No list, no purge.
            if let keep = try? await registry.loadAll().map(\.containerAppPath) {
                await Task.detached { Self.purgeStagingCaches(keeping: keep) }.value
            }

            self.extensions.removeAll { $0.id == ext.id }
            self.extensionToUninstall = nil
            self.showUninstallConfirmation = false
            logDrawerViewModel?.append(line: "[Library] Uninstalled extension '\(ext.name)'.")
        } catch {
            self.errorMessage = "Failed to uninstall extension: \(error.localizedDescription)"
            self.extensionToUninstall = nil
            self.showUninstallConfirmation = false
        }
    }

    nonisolated static var cacheDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("org.waystation.app", isDirectory: true)
    }

    /// The only cache folders `purgeStagingCaches` cleans, so the size shown in Settings counts nothing else.
    nonisolated static func stagingFolders(in root: URL = cacheDirectory) -> [URL] {
        ["staged", "converted", "downloads"].map { root.appendingPathComponent($0, isDirectory: true) }
    }

    /// Space on disk used by everything inside `folders`. Folders that do not exist count as empty.
    nonisolated static func diskUsage(of folders: [URL]) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        var total: Int64 = 0
        for folder in folders {
            guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { continue }
            for case let file as URL in files {
                total += Int64((try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }

    /// Removes intermediate conversion leftovers in `~/Library/Caches/org.waystation.app`
    /// (staged sources, generated Xcode projects, downloaded .crx files). These are only needed during
    /// a conversion; the installed .app lives in Application Support. Anything a remaining extension
    /// still points at (e.g. a project whose build failed) is kept.
    /// shortcut: skips items touched in the last hour so an in-progress conversion is not deleted; a
    /// real lock with DropZoneViewModel would be exact if that ever matters.
    nonisolated static func purgeStagingCaches(
        keeping referencedPaths: [String],
        root: URL = cacheDirectory,
        olderThan cutoff: Date = Date().addingTimeInterval(-3600)
    ) {
        let fm = FileManager.default
        // Compare resolved paths: /var vs /private/var (temp dirs) must not make a kept item look unreferenced.
        let referenced = referencedPaths.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }

        for dir in stagingFolders(in: root) {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for item in items {
                let itemPath = item.resolvingSymlinksInPath().path
                if referenced.contains(where: { $0 == itemPath || $0.hasPrefix(itemPath + "/") }) { continue }
                let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if modified > cutoff { continue }
                try? fm.removeItem(at: item)
            }
        }
    }

    /// Reveals the extension container app in Finder.
    public func revealInFinder(_ ext: InstalledExtension) {
        let url = ext.containerAppURL
        let dirPath = url.deletingLastPathComponent().path
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: dirPath)
        } else {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: dirPath)
        }
    }
}
