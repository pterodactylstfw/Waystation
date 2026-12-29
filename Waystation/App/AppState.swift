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
/// Manages global navigation, environment checks, and child view models.
@Observable
@MainActor
public final class AppState {
    public var selectedTab: AppTab = .store
    public var doctorReport: DoctorReport?
    public var isCheckingDoctor: Bool = false
    public var copiedCommandToast: Bool = false
    public var showHelpGuide: Bool = false
    public var showFirstSteps: Bool = false
    public var problemReport: ProblemReport?
    /// Version of a newer Waystation release, unless the user chose to skip it.
    public var newWaystationVersion: String?

    public var logDrawerViewModel: LogDrawerViewModel
    public var dropZoneViewModel: DropZoneViewModel
    public var libraryViewModel: LibraryViewModel
    public var storeViewModel: StoreViewModel

    /// Whether the warning banner should appear (if Command Line Tools are missing)
    public var showDoctorWarning: Bool {
        guard let report = doctorReport else { return false }
        return !report.isCommandLineToolsInstalled || !report.isConverterAvailable
    }

    private let doctorService: DoctorService
    private var isAutoUpdating = false

    public init(
        doctorService: DoctorService = .shared,
        logDrawerViewModel: LogDrawerViewModel = .shared,
        dropZoneViewModel: DropZoneViewModel? = nil,
        libraryViewModel: LibraryViewModel? = nil,
        storeViewModel: StoreViewModel? = nil
    ) {
        self.doctorService = doctorService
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

    /// Verifies system developer prerequisites.
    public func checkEnvironment() async {
        isCheckingDoctor = true
        let report = await doctorService.checkPrerequisites()
        self.doctorReport = report
        self.isCheckingDoctor = false
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private static let skippedVersionKey = "skipped_waystation_version"

    /// Looks for a newer Waystation on launch and every 6 hours while the app is open.
    public func runReleaseCheckLoop() async {
        while !Task.isCancelled {
            do {
                let newer = try await ReleaseChecker.newerVersion(than: Self.currentVersion)
                let skipped = UserDefaults.standard.string(forKey: Self.skippedVersionKey)
                withAnimation { newWaystationVersion = newer == skipped ? nil : newer }
            } catch {
                logDrawerViewModel.append(line: "[Waystation] Could not check for a new version: \(error.localizedDescription)")
            }
            try? await Task.sleep(for: .seconds(6 * 60 * 60))
        }
    }

    public func dismissNewVersion() {
        UserDefaults.standard.set(newWaystationVersion, forKey: Self.skippedVersionKey)
        newWaystationVersion = nil
    }

    private static let firstStepsShownKey = "first_steps_shown"

    /// Shows the first steps once, and only to someone with no extensions: people who update already did the setup.
    public func showFirstStepsIfNew() async {
        guard !UserDefaults.standard.bool(forKey: Self.firstStepsShownKey),
              let installed = try? await ExtensionRegistry.shared.loadAll(), installed.isEmpty else { return }
        UserDefaults.standard.set(true, forKey: Self.firstStepsShownKey)
        showFirstSteps = true
    }

    /// Prepares a report about `ext`, or about whatever is in the Drop Zone.
    public func reportProblem(about ext: InstalledExtension? = nil) {
        let package = ext == nil ? dropZoneViewModel.ingestedPackage : nil
        problemReport = ProblemReport(
            extensionName: ext?.name ?? package?.name,
            extensionVersion: ext?.version ?? package?.version,
            extensionID: ext?.id ?? (package == nil ? nil : dropZoneViewModel.packageExtensionID),
            error: ext == nil ? dropZoneViewModel.conversionError?.localizedDescription ?? dropZoneViewModel.errorMessage : nil,
            log: logDrawerViewModel.entries.map(\.text),
            environment: ProblemReport.currentEnvironment,
            redactor: .current
        )
    }

    /// Copies remediation command to macOS pasteboard as required by Story 1.1.
    public func copyCLTInstallCommand() {
        let command = doctorReport?.remediationCommand ?? "xcode-select --install"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        withAnimation {
            copiedCommandToast = true
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation {
                self.copiedCommandToast = false
            }
        }
    }

    /// Checks the Web Store on launch and every 6 hours while the app is open. With auto-update on,
    /// each newer version is reinstalled through the normal pipeline, one at a time.
    public func runAutoUpdateLoop() async {
        // Every install and update leaves its sources and Xcode project behind. At launch nothing on screen uses them.
        if let keep = try? await ExtensionRegistry.shared.loadAll().map(\.containerAppPath) {
            await Task.detached { LibraryViewModel.purgeStagingCaches(keeping: keep) }.value
        }
        while !Task.isCancelled {
            await libraryViewModel.loadExtensions()
            if AppSettings.shared.autoUpdateExtensions {
                for ext in LibraryViewModel.extensionsWithUpdates(libraryViewModel.extensions, libraryViewModel.availableUpdates) {
                    // Never replace a package the user is converting or reviewing in the Drop Zone.
                    guard !dropZoneViewModel.isBusy else { break }
                    logDrawerViewModel.append(line: "[Updates] Auto-updating '\(ext.name)' to v\(libraryViewModel.availableUpdates[ext.id] ?? "?")")
                    isAutoUpdating = true
                    await libraryViewModel.updateExtension(ext)
                    isAutoUpdating = false
                }
            }
            try? await Task.sleep(for: .seconds(6 * 60 * 60))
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
