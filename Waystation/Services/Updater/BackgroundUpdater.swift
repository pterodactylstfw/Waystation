import AppKit

/// Updates extensions while Waystation is closed. The launchd agent `org.waystation.autoupdate` starts it.
enum BackgroundUpdater {
    /// Runs after the Mac wakes, often before Wi-Fi is back, so requests wait for a connection instead of failing.
    private static let downloader: CRXDownloader = {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForResource = 300
        return CRXDownloader(session: URLSession(configuration: configuration))
    }()

    /// Updates every extension that has a newer Web Store version. Returns false if any of them failed.
    static func run(
        registry: ExtensionRegistry = .shared,
        isAppOpen: @MainActor () -> Bool = { isWaystationOpen },
        latestVersion: (InstalledExtension) async throws -> String? = {
            try await downloader.latestVersion(extensionId: $0.id, installedVersion: $0.version)
        },
        update: (InstalledExtension, @escaping @Sendable (String) -> Void) async throws -> Bool = downloadAndInstall,
        log: @escaping @Sendable (String) -> Void
    ) async throws -> Bool {
        var succeeded = true
        var updated = 0
        for ext in try await registry.loadAll() {
            // The open app runs its own checks and shows them on screen.
            guard !isAppOpen() else {
                log("[Updates] Waystation is open and does the updates itself.")
                break
            }
            // Someone who moved the app to the Trash must not get it back overnight. The Library still offers the update.
            guard ext.existsOnDisk else { continue }
            do {
                guard let version = try await latestVersion(ext) else { continue }
                let lock = try await ExtensionLock.acquire(in: registry.appSupportDirectory, onOutputLine: log)
                defer { lock.release() }
                // It may have been uninstalled or updated while we waited.
                guard try await registry.find(id: ext.id)?.version == ext.version, !isAppOpen() else { continue }
                log("[Updates] Updating '\(ext.name)' from v\(ext.version) to v\(version)")
                if try await update(ext, log) { updated += 1 }
            } catch {
                log("[Updates] Could not update '\(ext.name)': \(error.localizedDescription)")
                succeeded = false
            }
        }
        log("[Updates] Finished: \(updated) updated.")
        return succeeded
    }

    /// For the open app: waits for a background run to finish its current extension, then tells
    /// whether `ext` is still installed at the same version.
    static func isStillInstalled(_ ext: InstalledExtension, registry: ExtensionRegistry = .shared) async -> Bool {
        guard let lock = try? await ExtensionLock.acquire(in: registry.appSupportDirectory) else { return false }
        defer { lock.release() }
        return (try? await registry.find(id: ext.id))?.version == ext.version
    }

    /// Returns false when the new version has to wait for the user.
    private static func downloadAndInstall(
        _ ext: InstalledExtension, log: @escaping @Sendable (String) -> Void
    ) async throws -> Bool {
        let package = try await ArchiveExtractor.shared.extract(sourceURL: downloader.downloadCRX(extensionId: ext.id))
        // The app asks before installing these, and nobody is here to answer.
        guard package.validationResult.incompatibleAPIs.isEmpty else {
            log("[Updates] Skipped '\(ext.name)': the new version uses Chrome-only APIs. Open Waystation to review it.")
            return false
        }
        try await ExtensionInstaller.install(package, chromeExtensionID: ext.id, onOutputLine: log)
        // The Drop Zone opens the container app so Safari notices it. In the background, register without a window.
        await SafariAutomationService.shared.registerAllContainers(onOutputLine: log)
        return true
    }

    /// Background runs have no AppKit session, so only the app itself is listed here.
    private static var isWaystationOpen: Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }
}
