import SwiftUI
import Observation

/// Unified navigation tabs supported by the application shell.
public enum AppTab: String, CaseIterable, Identifiable {
    case store = "Store"
    case dropZone = "Drop Zone"
    case library = "Library"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .store: return "bag"
        case .dropZone: return "arrow.down.doc"
        case .library: return "square.grid.2x2"
        }
    }
}

public extension Notification.Name {
    static let showHelpGuide = Notification.Name("WaystationShowHelpGuide")
    static let reSignAllRequested = Notification.Name("WaystationReSignAllRequested")
    static let showFirstSteps = Notification.Name("WaystationShowFirstSteps")
    /// Opens the problem report. The object is the `InstalledExtension` it is about, or nil for the Drop Zone's package.
    static let reportProblem = Notification.Name("WaystationReportProblem")
}

/// Central application state coordinator conforming to AD-1.
/// Manages global navigation and child view models.
@Observable
@MainActor
public final class AppState {
    public var selectedTab: AppTab = .store
    public var showHelpGuide: Bool = false
    public var showFirstSteps: Bool = false
    public var problemReport: ProblemReport?
    /// Version of a newer Waystation release, also when the user chose to skip it.
    public private(set) var latestWaystationVersion: String?
    private var skippedVersion = UserDefaults.standard.string(forKey: AppState.skippedVersionKey)
    /// The version the banner offers: nil when it was skipped or the notice is turned off.
    public var newWaystationVersion: String? {
        AppSettings.shared.notifyNewVersions && latestWaystationVersion != skippedVersion ? latestWaystationVersion : nil
    }
    public private(set) var releaseCheckError: String?
    public private(set) var isCheckingRelease = false
    public private(set) var isCheckingExtensions = false

    public var logDrawerViewModel: LogDrawerViewModel
    public var dropZoneViewModel: DropZoneViewModel
    public var libraryViewModel: LibraryViewModel
    public var storeViewModel: StoreViewModel

    private var isAutoUpdating = false

    public init(
        logDrawerViewModel: LogDrawerViewModel = .shared,
        dropZoneViewModel: DropZoneViewModel? = nil,
        libraryViewModel: LibraryViewModel? = nil,
        storeViewModel: StoreViewModel? = nil
    ) {
        self.logDrawerViewModel = logDrawerViewModel
        self.dropZoneViewModel = dropZoneViewModel ?? DropZoneViewModel(logDrawerViewModel: logDrawerViewModel)
        self.libraryViewModel = libraryViewModel ?? LibraryViewModel(logDrawerViewModel: logDrawerViewModel)

        if let storeViewModel = storeViewModel {
            self.storeViewModel = storeViewModel
        } else {
            let store = StoreViewModel(logDrawerViewModel: logDrawerViewModel)
            self.storeViewModel = store
            store.onTriggerPipeline = { [weak self] crxURL, extensionID in
                await self?.triggerConversionPipeline(for: crxURL, chromeExtensionID: extensionID)
            }
        }
        self.libraryViewModel.onReinstall = { [weak self] crxURL, extensionID in
            guard let self else { return }
            let inBackground = self.isAutoUpdating
            await self.triggerConversionPipeline(for: crxURL, chromeExtensionID: extensionID, inBackground: inBackground)
            if inBackground { self.clearDropZoneAfterAutoUpdate() }
        }
    }

    /// Leaves the Drop Zone empty again. A failure goes to the log, and the Library keeps offering the update.
    private func clearDropZoneAfterAutoUpdate() {
        guard !dropZoneViewModel.showIncompatibilitySheet else { return }
        if let reason = dropZoneViewModel.conversionError?.localizedDescription ?? dropZoneViewModel.errorMessage {
            logDrawerViewModel.append(line: "[Updates] Update failed: \(reason)")
            dropZoneViewModel.showConversionErrorAlert = false
        }
        dropZoneViewModel.reset()
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private static let skippedVersionKey = "skipped_waystation_version"

    /// Looks for a newer Waystation on launch and every 6 hours while the app is open.
    public func runReleaseCheckLoop() async {
        while !Task.isCancelled {
            if AppSettings.shared.notifyNewVersions { await checkForNewVersion() }
            try? await Task.sleep(for: .seconds(6 * 60 * 60))
        }
    }

    public func checkForNewVersion() async {
        guard !isCheckingRelease else { return }
        isCheckingRelease = true
        defer { isCheckingRelease = false }
        do {
            let newer = try await ReleaseChecker.newerVersion(than: Self.currentVersion)
            withAnimation { latestWaystationVersion = newer }
            releaseCheckError = nil
            AppSettings.shared.lastReleaseCheck = Date()
        } catch {
            releaseCheckError = error.localizedDescription
            logDrawerViewModel.append(line: "[Waystation] Could not check for a new version: \(error.localizedDescription)")
        }
    }

    public func dismissNewVersion() {
        skippedVersion = latestWaystationVersion
        UserDefaults.standard.set(skippedVersion, forKey: Self.skippedVersionKey)
    }

    private static let firstStepsShownKey = "first_steps_shown"

    /// Shows the first steps once, and only to someone with no extensions: people who update already did the setup.
    public func showFirstStepsIfNew() async {
        guard !UserDefaults.standard.bool(forKey: Self.firstStepsShownKey),
              let installed = try? await ExtensionRegistry.shared.loadAll(), installed.isEmpty else { return }
        UserDefaults.standard.set(true, forKey: Self.firstStepsShownKey)
        showFirstSteps = true
    }

    public func reportProblem(about ext: InstalledExtension? = nil) {
        problemReport = makeProblemReport(about: ext)
    }

    /// Prepares a report about `ext`, or about whatever is in the Drop Zone.
    public func makeProblemReport(about ext: InstalledExtension? = nil) -> ProblemReport {
        let package = ext == nil ? dropZoneViewModel.ingestedPackage : nil
        return ProblemReport(
            extensionName: ext?.name ?? package?.name,
            extensionVersion: ext?.version ?? package?.version,
            extensionID: ext?.id ?? (package == nil ? nil : dropZoneViewModel.packageExtensionID),
            error: ext == nil ? dropZoneViewModel.conversionError?.localizedDescription ?? dropZoneViewModel.errorMessage : nil,
            log: logDrawerViewModel.entries.map(\.text),
            environment: ProblemReport.currentEnvironment,
            redactor: .current
        )
    }

    /// Checks the Web Store on launch and every 6 hours while the app is open (`BackgroundUpdater` does it while closed).
    public func runAutoUpdateLoop() async {
        // Every install and update leaves its unpacked sources behind. At launch nothing on screen uses them.
        if let keep = try? await ExtensionRegistry.shared.loadAll().map(\.containerAppPath) {
            await Task.detached { LibraryViewModel.purgeStagingCaches(keeping: keep) }.value
        }
        while !Task.isCancelled {
            await checkExtensions()
            try? await Task.sleep(for: .seconds(6 * 60 * 60))
        }
    }

    /// Looks for extension updates once. With auto-update on, each newer version is reinstalled through the
    /// normal pipeline, one at a time.
    public func checkExtensions() async {
        guard !isCheckingExtensions else { return }
        isCheckingExtensions = true
        defer { isCheckingExtensions = false }
        await libraryViewModel.loadExtensions()
        if AppSettings.shared.autoUpdateExtensions {
            for ext in LibraryViewModel.extensionsWithUpdates(libraryViewModel.extensions, libraryViewModel.availableUpdates) {
                // Never replace a package the user is converting or reviewing in the Drop Zone.
                guard !dropZoneViewModel.isBusy else { break }
                // A background run may still be finishing this one. Wait, then skip what it already updated.
                guard await BackgroundUpdater.isStillInstalled(ext) else {
                    await libraryViewModel.loadExtensions()
                    continue
                }
                guard !dropZoneViewModel.isBusy else { break }
                logDrawerViewModel.append(line: "[Updates] Auto-updating '\(ext.name)' to v\(libraryViewModel.availableUpdates[ext.id] ?? "?")")
                isAutoUpdating = true
                await libraryViewModel.updateExtension(ext)
                isAutoUpdating = false
            }
        }
    }

    /// Triggers automated pipeline execution from Store tab download (Story 2.3).
    public func triggerConversionPipeline(for crxURL: URL, chromeExtensionID: String? = nil, inBackground: Bool = false) async {
        // The Drop Zone holds one package at a time, and an auto-update may be converting right now.
        while dropZoneViewModel.isProcessing || dropZoneViewModel.isConverting {
            try? await Task.sleep(for: .seconds(1))
        }
        // A background update must not pull the user away from the tab they are using.
        if !inBackground { selectedTab = .dropZone }
        await dropZoneViewModel.handleIngestedFileURL(crxURL, chromeExtensionID: chromeExtensionID)
    }

    /// Downloads each extension from the Web Store and runs it through the pipeline, one at a time.
    public func installFromChrome(_ extensions: [ChromeInstalledExtension]) async {
        for (index, ext) in extensions.enumerated() {
            logDrawerViewModel.append(line: "[Import] (\(index + 1)/\(extensions.count)) '\(ext.name)' (ID: \(ext.id))")
            do {
                let crxURL = try await CRXDownloader.shared.downloadCRX(extensionId: ext.id)
                await triggerConversionPipeline(for: crxURL, chromeExtensionID: ext.id)
            } catch {
                logDrawerViewModel.append(line: "[Import] Skipped '\(ext.name)': \(error.localizedDescription)")
            }
            // The incompatibility sheet waits for the user; continuing would replace its package.
            if dropZoneViewModel.showIncompatibilitySheet {
                let left = extensions.count - index - 1
                if left > 0 { logDrawerViewModel.append(line: "[Import] Paused: \(left) extension(s) not installed. Run the import again after answering.") }
                return
            }
        }
    }
}
