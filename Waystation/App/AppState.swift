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
            await self?.triggerConversionPipeline(for: crxURL, chromeExtensionID: extensionID)
        }
    }

    /// Verifies system developer prerequisites.
    public func checkEnvironment() async {
        isCheckingDoctor = true
        let report = await doctorService.checkPrerequisites()
        self.doctorReport = report
        self.isCheckingDoctor = false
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
        while !Task.isCancelled {
            await libraryViewModel.loadExtensions()
            if AppSettings.shared.autoUpdateExtensions {
                for ext in LibraryViewModel.extensionsWithUpdates(libraryViewModel.extensions, libraryViewModel.availableUpdates) {
                    // Never replace a package the user is converting or reviewing in the Drop Zone.
                    guard !dropZoneViewModel.isConverting, !dropZoneViewModel.showIncompatibilitySheet else { break }
                    logDrawerViewModel.append(line: "[Updates] Auto-updating '\(ext.name)' to v\(libraryViewModel.availableUpdates[ext.id] ?? "?")")
                    await libraryViewModel.updateExtension(ext)
                }
            }
            try? await Task.sleep(for: .seconds(6 * 60 * 60))
        }
    }

    /// Triggers automated pipeline execution from Store tab download (Story 2.3).
    public func triggerConversionPipeline(for crxURL: URL, chromeExtensionID: String? = nil) async {
        selectedTab = .dropZone
        await dropZoneViewModel.handleIngestedFileURL(crxURL, chromeExtensionID: chromeExtensionID)
    }

    /// Downloads each extension from the Web Store and runs it through the pipeline, one at a time.
    public func installFromChrome(_ extensions: [ChromeInstalledExtension]) async {
        for (index, ext) in extensions.enumerated() {
            // An auto-update may be converting right now; the Drop Zone holds one package at a time.
            while dropZoneViewModel.isConverting { try? await Task.sleep(for: .seconds(1)) }
            logDrawerViewModel.append(line: "[Chrome Import] (\(index + 1)/\(extensions.count)) '\(ext.name)' (ID: \(ext.id))")
            do {
                let crxURL = try await CRXDownloader.shared.downloadCRX(extensionId: ext.id)
                await triggerConversionPipeline(for: crxURL, chromeExtensionID: ext.id)
            } catch {
                logDrawerViewModel.append(line: "[Chrome Import] Skipped '\(ext.name)': \(error.localizedDescription)")
            }
            // The incompatibility sheet waits for the user; continuing would replace its package.
            if dropZoneViewModel.showIncompatibilitySheet {
                let left = extensions.count - index - 1
                if left > 0 { logDrawerViewModel.append(line: "[Chrome Import] Paused: \(left) extension(s) not installed. Run the import again after answering.") }
                return
            }
        }
    }
}
