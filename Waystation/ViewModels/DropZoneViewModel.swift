import SwiftUI

/// ViewModel managing state and user actions for the Drop Zone tab.
/// Conforms to Story 1.2, Story 1.3, Story 1.5, and Story 3.1 acceptance criteria.
@Observable
@MainActor
public final class DropZoneViewModel {
    public var isTargeted: Bool = false
    public var isProcessing: Bool = false
    public var ingestedPackage: IngestedPackage?
    public var errorMessage: String?
    public var shakeTrigger: Int = 0

    // Story 1.3: Incompatibility warning state
    public var showIncompatibilitySheet: Bool = false
    public var pendingIncompatiblePackage: IngestedPackage?
    /// Why the pending package is known not to work in Safari, when it is on the tested list.
    public var pendingLimitation: String?
    /// Web Store ID of the current package, kept while the warning waits for an answer.
    private(set) var packageExtensionID: String?

    // Story 1.5: Converter state
    public var isConverting: Bool = false
    public var convertedProject: ConvertedProject?
    public var conversionError: WaystationError?
    public var showConversionErrorAlert: Bool = false
    /// The Xcode project the failed conversion left behind, if any, for "Open in Xcode".
    public var failedProjectURL: URL?

    /// A package is being unpacked, reviewed or converted, so a background update must not replace it.
    public var isBusy: Bool {
        isProcessing || isConverting || showIncompatibilitySheet || (ingestedPackage != nil && convertedProject == nil)
    }

    public let logDrawerViewModel: LogDrawerViewModel
    private let extractor: ArchiveExtractor
    private let converterService: ConverterService
    private let registry: ExtensionRegistry

    public init(
        extractor: ArchiveExtractor = .shared,
        converterService: ConverterService = .shared,
        registry: ExtensionRegistry = .shared,
        logDrawerViewModel: LogDrawerViewModel
    ) {
        self.extractor = extractor
        self.converterService = converterService
        self.registry = registry
        self.logDrawerViewModel = logDrawerViewModel
    }

    public convenience init() {
        self.init(
            extractor: .shared,
            converterService: .shared,
            registry: .shared,
            logDrawerViewModel: .shared
        )
    }

    /// Processes URLs dropped onto the Drop Zone view.
    public func handleDroppedURLs(_ urls: [URL], chromeExtensionID: String? = nil) async {
        guard let firstURL = urls.first else { return }

        isProcessing = true
        // Otherwise, if this one fails to unpack, the previous package would be converted under its ID.
        ingestedPackage = nil
        errorMessage = nil
        convertedProject = nil
        conversionError = nil

        do {
            let package = try await extractor.extract(sourceURL: firstURL)
            let extensionID = chromeExtensionID ?? ChromeExtensionID.fromManifest(at: package.manifestURL)
            packageExtensionID = extensionID

            // Already in the Library means the user chose it before; asking again would stall auto-updates.
            var limitation = KnownLimitations.reason(for: extensionID)
            if let extensionID, limitation != nil, (try? await registry.find(id: extensionID)) != nil {
                limitation = nil
            }

            if limitation != nil || !package.validationResult.incompatibleAPIs.isEmpty {
                self.pendingIncompatiblePackage = package
                self.pendingLimitation = limitation
                self.showIncompatibilitySheet = true
            } else {
                self.ingestedPackage = package
            }
        } catch let error as WaystationError {
            self.errorMessage = error.errorDescription
            self.shakeTrigger += 1
        } catch {
            self.errorMessage = error.localizedDescription
            self.shakeTrigger += 1
        }

        isProcessing = false
    }

    /// Handles file handed off from the Store tab or external intent, and automatically initiates conversion.
    public func handleIngestedFileURL(_ url: URL, chromeExtensionID: String? = nil) async {
        await handleDroppedURLs([url], chromeExtensionID: chromeExtensionID)
        if ingestedPackage != nil && !showIncompatibilitySheet {
            await convertCurrentPackage(chromeExtensionID: chromeExtensionID)
        }
    }

    /// Triggers Safari Web Extension conversion for the current package.
    /// - Parameter chromeExtensionID: The Web Store ID when known (Store installs). Dropped packages fall back to the manifest `key`.
    public func convertCurrentPackage(chromeExtensionID: String? = nil) async {
        guard let package = ingestedPackage else { return }

        isConverting = true
        conversionError = nil
        showConversionErrorAlert = false
        failedProjectURL = nil
        let startedAt = Date()
        logDrawerViewModel.isStreaming = true
        logDrawerViewModel.append(line: "--- Initiating Conversion Pipeline ---")

        do {
            let suffix = ConverterService.nameSuffix(
                for: chromeExtensionID ?? ChromeExtensionID.fromManifest(at: package.manifestURL),
                name: package.name,
                installed: try await registry.loadAll()
            )
            let project = try await converterService.convert(
                package: package,
                nameSuffix: suffix
            ) { [weak self] line in
                Task { @MainActor [weak self] in
                    self?.logDrawerViewModel.append(line: line)
                }
            }
            self.convertedProject = project

            // Story 3.1: Register converted extension in the persistent Library
            var iconData: Data?
            if let bestIconRelPath = package.metadata.icons.max(by: { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) })?.value {
                let iconURL = package.stagedDirectoryURL.appendingPathComponent(bestIconRelPath)
                iconData = try? Data(contentsOf: iconURL)
            }

            // Key by Chrome extension ID so two extensions with similar names never share a Library entry.
            // Unpacked folders without a manifest `key` have no Chrome ID; they keep the old bundle-slug key.
            let slug = project.bundleIdentifier.replacingOccurrences(of: "org.waystation.ext.", with: "")
            let extId = chromeExtensionID
                ?? packageExtensionID
                ?? (slug.isEmpty ? UUID().uuidString : slug)
            let installed = InstalledExtension(
                id: extId,
                name: package.name,
                version: package.version,
                bundleIdentifier: project.bundleIdentifier,
                containerAppPath: (project.containerAppURL ?? project.xcodeProjectURL).path,
                installedDate: Date(),
                lastSignedDate: Date(),
                iconData: iconData
            )
            do {
                try await registry.register(installed)
            } catch {
                // The app was built, but without a registry entry the Library cannot show, re-sign or uninstall it.
                throw WaystationError.registryError(
                    reason: "'\(installed.name)' was built at \(installed.containerAppPath) but could not be saved to the Library: \(error.localizedDescription)"
                )
            }
            logDrawerViewModel.append(line: "[Library] Registered '\(installed.name)' in persistent extension registry.")

            // Launching the container app once makes Safari list the extension.
            if AppSettings.shared.autoOpenSafariOnInstall, let appURL = project.containerAppURL {
                do {
                    _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
                    logDrawerViewModel.append(line: "[Library] Opened '\(appURL.lastPathComponent)' so Safari picks up the extension.")
                } catch {
                    logDrawerViewModel.append(line: "[Library] Could not open '\(appURL.lastPathComponent)': \(error.localizedDescription)")
                }
            }

            self.isConverting = false
            self.logDrawerViewModel.isStreaming = false
        } catch let error as WaystationError {
            self.failedProjectURL = Self.newestProject(since: startedAt)
            self.conversionError = error
            self.showConversionErrorAlert = true
            self.logDrawerViewModel.isExpanded = true
            self.shakeTrigger += 1
            self.isConverting = false
            self.logDrawerViewModel.isStreaming = false
        } catch {
            self.failedProjectURL = Self.newestProject(since: startedAt)
            let wrapped = WaystationError.conversionFailed(reason: error.localizedDescription, exitCode: 1)
            self.conversionError = wrapped
            self.showConversionErrorAlert = true
            self.logDrawerViewModel.isExpanded = true
            self.shakeTrigger += 1
            self.isConverting = false
            self.logDrawerViewModel.isStreaming = false
        }
    }

    /// Finds the .xcodeproj written by a conversion that started at `date`. The converter puts each run
    /// in a fresh folder under Caches/org.waystation.app/converted, so the newest folder is this run's.
    nonisolated static func newestProject(
        since date: Date,
        root: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("org.waystation.app/converted", isDirectory: true)
    ) -> URL? {
        let fm = FileManager.default
        let created: (URL) -> Date = { (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        guard let newest = folders.filter({ created($0) >= date.addingTimeInterval(-1) }).max(by: { created($0) < created($1) }),
              let walker = fm.enumerator(at: newest, includingPropertiesForKeys: nil) else { return nil }
        for case let url as URL in walker where url.pathExtension == "xcodeproj" {
            return url
        }
        return nil
    }

    /// User confirms proceeding despite incompatible Chrome APIs.
    public func proceedWithIncompatible() {
        if let pending = pendingIncompatiblePackage {
            self.ingestedPackage = pending
        }
        self.pendingIncompatiblePackage = nil
        self.showIncompatibilitySheet = false
    }

    /// User cancels ingestion of incompatible extension.
    public func cancelIncompatible() {
        if let pending = pendingIncompatiblePackage {
            try? FileManager.default.removeItem(at: pending.stagedDirectoryURL)
        }
        self.pendingIncompatiblePackage = nil
        self.showIncompatibilitySheet = false
        reset()
    }

    /// Resets the current package state to allow another drop.
    public func reset() {
        ingestedPackage = nil
        convertedProject = nil
        conversionError = nil
        failedProjectURL = nil
        errorMessage = nil
        isProcessing = false
        isConverting = false
    }
}
