import CryptoKit
import Foundation

/// Turns an ingested extension package into a signed container app that Safari can load.
/// Uses the precompiled template inside Waystation and macOS's own `codesign`, so no Xcode is needed.
public actor ConverterService {
    public static let shared = ConverterService()

    private let processRunner: ProcessRunner
    private let fileManager = FileManager.default

    public init(processRunner: ProcessRunner = .shared) {
        self.processRunner = processRunner
    }

    /// Builds, signs and registers the container app for a validated extension package.
    ///
    /// - Parameters:
    ///   - package: The validated extension package containing staged files.
    ///   - nameSuffix: Added to the app name and bundle identifier, see `nameSuffix(for:name:installed:)`.
    ///   - onOutputLine: Receives progress lines for the Log Drawer.
    public func convert(
        package: IngestedPackage,
        nameSuffix: String = "",
        onOutputLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> ConvertedProject {
        let directory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Waystation/Extensions", isDirectory: true)
        let project = try await buildApp(package: package, nameSuffix: nameSuffix, in: directory, onOutputLine: onOutputLine)

        // Register with macOS LaunchServices so Safari immediately recognizes the extension
        let lsregisterPath = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        let status = await processRunner.runQuietly(command: lsregisterPath, arguments: ["-f", "-R", project.containerAppURL.path], timeout: 20)
        onOutputLine?(status == 0
            ? "Registered container app with macOS LaunchServices."
            : "Warning: LaunchServices registration did not finish (\(status.map { "exit code \($0)" } ?? "timed out")). Opening the app once registers it too.")
        // An update can rename the plug-in inside the app (1.3.1 used another name). PlugInKit then drops the old one
        // and does not look for the new one by itself, so the extension would vanish from Safari.
        let plugin = project.containerAppURL.appendingPathComponent("Contents/PlugIns/Extension.appex").path
        if await processRunner.runQuietly(command: "/usr/bin/pluginkit", arguments: ["-a", plugin], timeout: 20) != 0 {
            onOutputLine?("Warning: Safari may not show the extension yet. Opening its app once fixes that.")
        }
        return project
    }

    /// `convert` without the registration, so tests can build an app that Safari never sees.
    func buildApp(
        package: IngestedPackage,
        nameSuffix: String = "",
        in directory: URL,
        identity: String? = nil,
        onOutputLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> ConvertedProject {
        let appName = Self.sanitizeAppName(package.name) + nameSuffix
        let bundleID = Self.defaultBundleID(forName: package.name) + nameSuffix
        onOutputLine?("Converting '\(package.name)' for Safari...")
        onOutputLine?("Bundle Identifier: \(bundleID)")

        // The extension still converts without the stand-ins, so a failure here is only a warning.
        do {
            try SafariShim.install(in: package.stagedDirectoryURL)
            onOutputLine?("Added stand-ins for Chrome APIs that Safari does not have.")
        } catch {
            onOutputLine?("Warning: could not add stand-ins for missing Chrome APIs: \(error.localizedDescription)")
        }

        guard let template = Bundle.main.url(forResource: "ContainerTemplate", withExtension: nil) else {
            throw WaystationError.conversionFailed(reason: "This copy of Waystation is incomplete: its container app template is missing.")
        }

        // Built and signed in a temporary folder, so a failed update leaves the installed app untouched.
        let workURL = fileManager.temporaryDirectory.appendingPathComponent("WaystationBuild-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: workURL) }
        let builtAppURL = workURL.appendingPathComponent("\(appName).app")
        do {
            try fileManager.createDirectory(at: workURL, withIntermediateDirectories: true)
            try ContainerTemplate.assemble(
                template: template, extensionFiles: package.stagedDirectoryURL,
                name: package.name, version: package.version, bundleID: bundleID, output: builtAppURL
            )
        } catch {
            throw WaystationError.conversionFailed(reason: "Could not build the container app: \(error.localizedDescription)")
        }
        try await SigningManager.shared.sign(targetURL: builtAppURL, identity: identity, onOutputLine: onOutputLine)

        let appURL = directory.appendingPathComponent("\(appName).app")
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: appURL.path) {
                _ = try fileManager.replaceItemAt(appURL, withItemAt: builtAppURL, options: .usingNewMetadataOnly)
            } else {
                try fileManager.moveItem(at: builtAppURL, to: appURL)
            }
        } catch {
            throw WaystationError.conversionFailed(reason: "Could not save the container app to \(directory.path): \(error.localizedDescription)")
        }
        onOutputLine?("Installed container app at: \(appURL.path)")

        return ConvertedProject(appName: appName, bundleIdentifier: bundleID, containerAppURL: appURL, sourcePackage: package)
    }

    /// Cleans an app name to ensure safe paths.
    nonisolated static func sanitizeAppName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: " ", with: "")
            .filter { $0.isLetter || $0.isNumber }
        return cleaned.isEmpty ? "ConvertedExtension" : cleaned
    }

    /// `org.waystation.ext.<slug>`. Bundle identifiers allow only ASCII letters and digits, so a name with
    /// other letters also gets a short hash; otherwise all Cyrillic or Chinese names would share one slug.
    nonisolated static func defaultBundleID(forName name: String) -> String {
        let letters = sanitizeAppName(name).lowercased()
        let ascii = letters.filter(\.isASCII)
        guard ascii != letters else { return "org.waystation.ext." + ascii }
        let hash = SHA256.hash(data: Data(letters.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
        return "org.waystation.ext." + ascii + hash
    }

    /// Two Web Store extensions can have the same name. The second one gets part of its ID added, so it does
    /// not replace the first one's app. An installed extension keeps the name it already has when it updates.
    nonisolated static func nameSuffix(for chromeID: String?, name: String, installed: [InstalledExtension]) -> String {
        guard let chromeID else { return "" }
        let suffix = String(chromeID.prefix(6))
        if let own = installed.first(where: { $0.id == chromeID }) {
            return own.bundleIdentifier.hasSuffix(suffix) ? suffix : ""
        }
        let bundleID = defaultBundleID(forName: name)
        // Entries without a Chrome ID are the same extension saved under the old key, and are replaced on purpose.
        return installed.contains {
            $0.bundleIdentifier == bundleID && $0.id.range(of: "^[a-p]{32}$", options: .regularExpression) != nil
        } ? suffix : ""
    }
}
