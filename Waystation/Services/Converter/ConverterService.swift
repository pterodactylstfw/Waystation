import CryptoKit
import Foundation

/// Service orchestrating the transformation of an ingested extension package into an Xcode project
/// using Apple's official `safari-web-extension-converter` tool.
/// Conforms strictly to AD-1 (Architecture Spine) and AD-2 (Isolated Process Execution).
public actor ConverterService {
    public static let shared = ConverterService()

    private let processRunner: ProcessRunner
    private let fileManager = FileManager.default

    public init(processRunner: ProcessRunner = .shared) {
        self.processRunner = processRunner
    }

    /// Converts a validated extension package into an Xcode project.
    ///
    /// - Parameters:
    ///   - package: The validated extension package containing staged files.
    ///   - destinationURL: Optional custom destination directory. Defaults to standard caches.
    ///   - bundleIdentifier: Optional custom bundle identifier. If nil, defaults to `org.waystation.ext.<sanitized-name>`.
    ///   - nameSuffix: Added to the app name and bundle identifier, see `nameSuffix(for:name:installed:)`.
    ///   - onOutputLine: Callback streamed line-by-line from the CLI process for the Log Drawer.
    /// - Returns: A `ConvertedProject` value describing the generated project paths.
    public func convert(
        package: IngestedPackage,
        destinationURL: URL? = nil,
        bundleIdentifier: String? = nil,
        nameSuffix: String = "",
        onOutputLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> ConvertedProject {
        // 1. Prepare unique output directory inside ~/Library/Caches/org.waystation.app/converted/
        let cacheBaseURL = destinationURL ?? fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("org.waystation.app", isDirectory: true)
            .appendingPathComponent("converted", isDirectory: true)

        let projectLocationURL = cacheBaseURL.appendingPathComponent(UUID().uuidString, isDirectory: true)

        do {
            try fileManager.createDirectory(at: projectLocationURL, withIntermediateDirectories: true)
        } catch {
            throw WaystationError.conversionFailed(
                reason: "Could not create the conversion folder: \(error.localizedDescription)",
                exitCode: 1
            )
        }

        // 2. Sanitize app name and bundle identifier with matching casing
        let cleanAppName = Self.sanitizeAppName(package.name) + nameSuffix
        let resolvedBundleID = bundleIdentifier ?? (Self.defaultBundleID(forName: package.name) + nameSuffix)

        onOutputLine?("Starting Safari Web Extension conversion for '\(cleanAppName)'...")
        onOutputLine?("Target location: \(projectLocationURL.path)")
        onOutputLine?("Bundle Identifier: \(resolvedBundleID)")

        // The extension still converts without the stand-ins, so a failure here is only a warning.
        do {
            try SafariShim.install(in: package.stagedDirectoryURL)
            onOutputLine?("Added stand-ins for Chrome APIs that Safari does not have.")
        } catch {
            onOutputLine?("Warning: could not add stand-ins for missing Chrome APIs: \(error.localizedDescription)")
        }

        // 3. Build headless command arguments conforming strictly to AD-3
        let arguments = [
            "safari-web-extension-converter",
            package.stagedDirectoryURL.path,
            "--project-location", projectLocationURL.path,
            "--app-name", cleanAppName,
            "--bundle-identifier", resolvedBundleID,
            "--swift",
            "--macos-only",
            "--no-open",
            "--no-prompt",
            "--force"
        ]

        // Cooperative asynchronous process execution (AD-2)
        let result = try await processRunner.run(
            command: "/usr/bin/xcrun",
            arguments: arguments,
            onOutputLine: onOutputLine
        )

        guard result.isSuccess else {
            let errorMsg = result.standardError.isEmpty ? result.standardOutput : result.standardError
            throw WaystationError.conversionFailed(
                reason: errorMsg.trimmingCharacters(in: .whitespacesAndNewlines),
                exitCode: result.exitCode
            )
        }

        // 4. Locate the generated .xcodeproj file inside projectLocationURL
        guard let xcodeProjURL = findXcodeProject(in: projectLocationURL) else {
            // The converter exited 0 but left no usable project: show what it did write and what it said.
            let written = (fileManager.enumerator(atPath: projectLocationURL.path)?.allObjects as? [String] ?? [])
                .prefix(40).joined(separator: "\n")
            let said = (result.standardOutput + "\n" + result.standardError)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: "\n").suffix(15).joined(separator: "\n")
            throw WaystationError.conversionFailed(
                reason: "safari-web-extension-converter exited 0 but produced no .xcodeproj containing project.pbxproj or project.xcproj in \(projectLocationURL.path).\nFiles written:\n\(written.isEmpty ? "(none)" : written)\nConverter output:\n\(said.isEmpty ? "(none)" : said)",
                exitCode: result.exitCode
            )
        }

        onOutputLine?("Conversion succeeded! Xcode project ready at: \(xcodeProjURL.path)")

        // 5. Patch the project file to fix macOS deployment target and bundle ID mismatch
        try patchXcodeProject(at: xcodeProjURL, appName: cleanAppName, bundleID: resolvedBundleID)

        // 6. Build the container .app bundle and copy to ~/Library/Application Support/Waystation/Extensions/
        // A failed build must fail the install; otherwise the Library records an extension that was never built.
        let containerAppURL = try await buildAndStageContainerApp(
            projectURL: xcodeProjURL,
            appName: cleanAppName,
            onOutputLine: onOutputLine
        )

        return ConvertedProject(
            appName: cleanAppName,
            bundleIdentifier: resolvedBundleID,
            projectLocationURL: projectLocationURL,
            xcodeProjectURL: xcodeProjURL,
            containerAppURL: containerAppURL,
            sourcePackage: package
        )
    }

    private func patchXcodeProject(at projectURL: URL, appName: String, bundleID: String) throws {
        // Newer Xcode writes project.xcproj (JSON-like) instead of project.pbxproj.
        let legacyURL = projectURL.appendingPathComponent("project.pbxproj")
        let pbxprojURL = fileManager.fileExists(atPath: legacyURL.path)
            ? legacyURL : projectURL.appendingPathComponent("project.xcproj")
        let content: String
        do {
            content = try String(contentsOf: pbxprojURL, encoding: .utf8)
        } catch {
            throw WaystationError.conversionFailed(
                reason: "Could not read the project file at '\(pbxprojURL.path)': \(error.localizedDescription)",
                exitCode: 1
            )
        }

        let updated = Self.patchedPBXProj(content, bundleID: bundleID)

        do {
            try updated.write(to: pbxprojURL, atomically: true, encoding: .utf8)
        } catch {
            throw WaystationError.conversionFailed(
                reason: "Could not save changes to \(pbxprojURL.lastPathComponent): \(error.localizedDescription)",
                exitCode: 1
            )
        }
    }

    /// Pure text transform applied to the generated project.pbxproj (split out so it can be unit tested).
    nonisolated static func patchedPBXProj(_ content: String, bundleID: String) -> String {
        var updated = content.replacingOccurrences(
            of: "MACOSX_DEPLOYMENT_TARGET = 10.14;",
            with: "MACOSX_DEPLOYMENT_TARGET = 14.0;"
        )
        // xcproj inherits the converting Xcode's own macOS version (e.g. 27.2), too new for most Macs.
        updated = updated.replacingOccurrences(
            of: #""MACOSX_DEPLOYMENT_TARGET": "[^"]+""#,
            with: "\"MACOSX_DEPLOYMENT_TARGET\": \"14.0\"",
            options: .regularExpression
        )

        // Ensure both host app and extension targets have perfectly aligned bundle identifiers.
        // Apple's safari-web-extension-converter bug: it slugifies app-name with uppercase/hyphens
        // for the parent app target (e.g. org.waystation.ext.Control-Panel-for-YouTube)
        // while the extension target gets bundleID.Extension (org.waystation.ext.controlpanelforyoutube.Extension),
        // causing xcodebuild error: "Embedded binary's bundle identifier is not prefixed with parent app's bundle identifier".
        var lines = updated.components(separatedBy: "\n")
        for i in 0..<lines.count {
            let line = lines[i]
            guard line.contains("PRODUCT_BUNDLE_IDENTIFIER") else { continue }
            // Only as the last part after the name: an app called "Extension Manager" has ".Extension" in its own ID.
            let isAppex = line.range(of: #"\.ext\.[^.]+\.Extension"?[;,]"#, options: .regularExpression) != nil
            let id = isAppex ? "\(bundleID).Extension" : bundleID
            // pbxproj: `PRODUCT_BUNDLE_IDENTIFIER = x;`   xcproj: `"PRODUCT_BUNDLE_IDENTIFIER": "x",`
            lines[i] = line
                .replacingOccurrences(of: #"PRODUCT_BUNDLE_IDENTIFIER = [^;]+;"#,
                                      with: "PRODUCT_BUNDLE_IDENTIFIER = \(id);", options: .regularExpression)
                .replacingOccurrences(of: #""PRODUCT_BUNDLE_IDENTIFIER": "[^"]+""#,
                                      with: "\"PRODUCT_BUNDLE_IDENTIFIER\": \"\(id)\"", options: .regularExpression)
        }
        updated = lines.joined(separator: "\n")

        return updated
    }

    private func buildAndStageContainerApp(
        projectURL: URL,
        appName: String,
        onOutputLine: (@Sendable (String) -> Void)?
    ) async throws -> URL {
        onOutputLine?("[Build] Compiling container application for '\(appName)'...")

        let signingIdentity = await SigningManager.shared.detectSigningIdentity(onOutputLine: onOutputLine)

        // Discover the actual macOS scheme name. Apple's safari-web-extension-converter
        // generates schemes with platform suffixes like "AppName (macOS)" and "AppName (iOS)"
        // rather than bare "AppName", causing xcodebuild to fail with "does not contain a scheme".
        let schemeName = await discoverMacOSScheme(projectURL: projectURL, appName: appName, onOutputLine: onOutputLine)
        onOutputLine?("[Build] Using scheme: '\(schemeName)'")

        // Isolated temporary DerivedData directory to avoid polluting global Xcode cache
        // and prevent Safari from discovering duplicate intermediate build artifacts.
        let tempDerivedDataURL = fileManager.temporaryDirectory
            .appendingPathComponent("WaystationBuild-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: tempDerivedDataURL, withIntermediateDirectories: true)
        } catch {
            throw WaystationError.projectBuildFailed(reason: "Could not create the temporary build folder: \(error.localizedDescription)")
        }

        defer {
            // Clean up temporary build directory when staging finishes
            try? fileManager.removeItem(at: tempDerivedDataURL)
        }

        let buildArgs = [
            "-project", projectURL.path,
            "-scheme", schemeName,
            "-destination", "platform=macOS",
            "-configuration", "Release",
            "-derivedDataPath", tempDerivedDataURL.path,
            "CODE_SIGN_IDENTITY=\(signingIdentity)",
            "CODE_SIGN_STYLE=Manual",
            "-quiet",
            "build"
        ]

        let buildResult = try await processRunner.run(
            command: "/usr/bin/xcodebuild",
            arguments: buildArgs,
            onOutputLine: onOutputLine
        )

        guard buildResult.isSuccess else {
            let output = buildResult.standardError.isEmpty ? buildResult.standardOutput : buildResult.standardError
            // Keep the alert readable: the full output is already in the Log Drawer.
            let tail = output.trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: "\n").suffix(8).joined(separator: "\n")
            onOutputLine?("[Build] xcodebuild failed with exit code \(buildResult.exitCode).")
            throw WaystationError.projectBuildFailed(
                reason: "xcodebuild exited with code \(buildResult.exitCode). Project: \(projectURL.path)\n\(tail)"
            )
        }

        onOutputLine?("[Build] Container app compilation successful! Staging to Application Support...")

        // Destination: ~/Library/Application Support/Waystation/Extensions/<appName>.app
        let baseAppSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let extensionsDir = baseAppSupport
            .appendingPathComponent("Waystation", isDirectory: true)
            .appendingPathComponent("Extensions", isDirectory: true)

        do {
            try fileManager.createDirectory(at: extensionsDir, withIntermediateDirectories: true)
        } catch {
            throw WaystationError.projectBuildFailed(reason: "Could not create the Extensions folder in Application Support: \(error.localizedDescription)")
        }
        let destinationAppURL = extensionsDir.appendingPathComponent("\(appName).app")

        // 1. Locate built .app inside the isolated temporary build folder
        let directAppURL = tempDerivedDataURL
            .appendingPathComponent("Build/Products/Release/\(appName).app")

        var foundAppURL: URL? = fileManager.fileExists(atPath: directAppURL.path) ? directAppURL : nil

        if foundAppURL == nil {
            if let enumerator = fileManager.enumerator(at: tempDerivedDataURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                while let fileURL = enumerator.nextObject() as? URL {
                    if fileURL.pathExtension == "app" && fileURL.lastPathComponent == "\(appName).app" {
                        foundAppURL = fileURL
                        break
                    }
                }
            }
        }

        guard let sourceAppURL = foundAppURL else {
            throw WaystationError.projectBuildFailed(
                reason: "xcodebuild succeeded but '\(appName).app' was not found in the build output. Project: \(projectURL.path)"
            )
        }

        // 3. Stage .app into Application Support/Waystation/Extensions/
        // Copy next to it first: a full disk or a killed background run must not leave the extension without its app.
        let incomingURL = extensionsDir.appendingPathComponent(".\(UUID().uuidString).incoming")
        defer { try? fileManager.removeItem(at: incomingURL) }
        try fileManager.copyItem(at: sourceAppURL, to: incomingURL)
        if fileManager.fileExists(atPath: destinationAppURL.path) {
            try fileManager.removeItem(at: destinationAppURL)
        }
        try fileManager.moveItem(at: incomingURL, to: destinationAppURL)
        onOutputLine?("[Build] Successfully staged container .app at: \(destinationAppURL.path)")

        // 4. Sign both .appex and .app bundles in place using SigningManager
        do {
            try await SigningManager.shared.sign(targetURL: destinationAppURL, onOutputLine: onOutputLine)
        } catch {
            onOutputLine?("[Build] Warning: Immediate post-build signing failed: \(error.localizedDescription)")
        }

        // 5. Register with macOS LaunchServices so Safari immediately recognizes the extension
        let lsregisterPath = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        if fileManager.fileExists(atPath: lsregisterPath) {
            let status = await processRunner.runQuietly(command: lsregisterPath, arguments: ["-f", "-R", destinationAppURL.path], timeout: 20)
            onOutputLine?(status == 0
                ? "[Build] Registered container app with macOS LaunchServices."
                : "[Build] Warning: LaunchServices registration did not finish (\(status.map { "exit code \($0)" } ?? "timed out")). Opening the app once registers it too.")
        }

        return destinationAppURL
    }

    /// Recursively searches for an `.xcodeproj` that actually contains a `project.pbxproj`
    /// (or `project.xcproj`, the format newer Xcode versions write).
    /// A bare `.xcodeproj` folder (e.g. a half-written converter output) is skipped, not returned.
    private func findXcodeProject(in rootURL: URL) -> URL? {
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        for case let fileURL as URL in enumerator where fileURL.pathExtension == "xcodeproj" {
            enumerator.skipDescendants()
            if ["project.pbxproj", "project.xcproj"].contains(where: {
                fileManager.fileExists(atPath: fileURL.appendingPathComponent($0).path)
            }) {
                return fileURL
            }
        }
        return nil
    }

    /// Cleans an app name to ensure safe paths and scheme names.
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

    /// Discovers the actual macOS scheme name from the generated Xcode project.
    ///
    /// Apple's `safari-web-extension-converter` generates schemes with platform suffixes
    /// (e.g. "DarkReader (macOS)", "DarkReader (iOS)") rather than the bare app name.
    /// This function runs `xcodebuild -list` and parses the output to find the correct macOS scheme.
    ///
    /// Falls back to the bare `appName` if scheme discovery fails.
    private func discoverMacOSScheme(
        projectURL: URL,
        appName: String,
        onOutputLine: (@Sendable (String) -> Void)?
    ) async -> String {
        do {
            let listResult = try await processRunner.run(
                command: "/usr/bin/xcodebuild",
                arguments: ["-project", projectURL.path, "-list"],
                onOutputLine: nil
            )

            guard listResult.isSuccess else {
                onOutputLine?("[Build] Warning: Could not list project schemes, falling back to '\(appName)'")
                return appName
            }

            // Parse xcodebuild -list output to extract scheme names
            // The output format is:
            //     Schemes:
            //         DarkReader (iOS)
            //         DarkReader (macOS)
            let output = listResult.standardOutput
            let lines = output.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }

            var inSchemesSection = false
            var schemes: [String] = []

            for line in lines {
                if line.hasPrefix("Schemes:") {
                    inSchemesSection = true
                    continue
                }
                if inSchemesSection {
                    if line.isEmpty || line.hasSuffix(":") {
                        break
                    }
                    schemes.append(line)
                }
            }

            // Priority: prefer "(macOS)" scheme, then any scheme containing the app name, then first available
            if let macOSScheme = schemes.first(where: { $0.contains("(macOS)") }) {
                return macOSScheme
            }
            if let matchingScheme = schemes.first(where: { $0.contains(appName) }) {
                return matchingScheme
            }
            if let firstScheme = schemes.first {
                onOutputLine?("[Build] Warning: No macOS-specific scheme found. Using '\(firstScheme)'")
                return firstScheme
            }
        } catch {
            onOutputLine?("[Build] Warning: Scheme discovery failed: \(error.localizedDescription)")
        }

        return appName
    }
}
