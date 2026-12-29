import Foundation

/// The install step shared by the Drop Zone and background updates: converts, signs and saves to the Library.
/// The caller holds `ExtensionLock`.
enum ExtensionInstaller {
    @discardableResult
    static func install(
        _ package: IngestedPackage,
        chromeExtensionID: String?,
        converter: ConverterService = .shared,
        registry: ExtensionRegistry = .shared,
        onOutputLine: @escaping @Sendable (String) -> Void
    ) async throws -> (project: ConvertedProject, isUpdate: Bool) {
        let alreadyInstalled = try await registry.loadAll()
        let suffix = ConverterService.nameSuffix(
            for: chromeExtensionID,
            name: package.name,
            installed: alreadyInstalled
        )
        let project = try await converter.convert(package: package, nameSuffix: suffix, onOutputLine: onOutputLine)

        // Story 3.1: Register converted extension in the persistent Library
        var iconData: Data?
        if let bestIconRelPath = package.metadata.icons.max(by: { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) })?.value {
            let iconURL = package.stagedDirectoryURL.appendingPathComponent(bestIconRelPath)
            iconData = try? Data(contentsOf: iconURL)
        }

        // Key by Chrome extension ID so two extensions with similar names never share a Library entry.
        // Unpacked folders without a manifest `key` have no Chrome ID; they keep the old bundle-slug key.
        let slug = project.bundleIdentifier.replacingOccurrences(of: "org.waystation.ext.", with: "")
        let installed = InstalledExtension(
            id: chromeExtensionID ?? (slug.isEmpty ? UUID().uuidString : slug),
            name: package.name,
            version: package.version,
            bundleIdentifier: project.bundleIdentifier,
            containerAppPath: project.containerAppURL.path,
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
        onOutputLine("[Library] Registered '\(installed.name)' in persistent extension registry.")
        return (project, alreadyInstalled.contains { $0.id == installed.id })
    }
}
