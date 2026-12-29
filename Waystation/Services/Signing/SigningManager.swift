import Foundation

/// Verification details for an installed extension's code signature.
public struct SignatureVerificationResult: Sendable, Equatable {
    public let isValidOnDisk: Bool
    public let isAdHoc: Bool
    public let authority: String?
    public let statusMessage: String

    nonisolated public init(isValidOnDisk: Bool, isAdHoc: Bool, authority: String? = nil, statusMessage: String) {
        self.isValidOnDisk = isValidOnDisk
        self.isAdHoc = isAdHoc
        self.authority = authority
        self.statusMessage = statusMessage
    }
}

/// Service coordinating code signing and batch re-signing for installed extension container apps.
/// Conforms strictly to AD-2 (isolated async process execution) and AD-6 (dual-track code signing strategy).
public actor SigningManager {
    public static let shared = SigningManager()

    private let processRunner: ProcessRunner
    private let registry: ExtensionRegistry
    private static let identityRegex = try? NSRegularExpression(
        pattern: #"^\s*\d+\)\s+([A-Fa-f0-9]{40})\s+"([^"]+)""#,
        options: .anchorsMatchLines
    )

    public init(
        processRunner: ProcessRunner = .shared,
        registry: ExtensionRegistry = .shared
    ) {
        self.processRunner = processRunner
        self.registry = registry
    }

    /// Detects an available code signing identity on this Mac.
    /// Conforms to AD-6: Returns a Personal Team / Apple Development certificate if found,
    /// or falls back to ad-hoc signing ("-").
    public func detectSigningIdentity(onOutputLine: (@Sendable (String) -> Void)? = nil) async -> String {
        do {
            let result = try await processRunner.run(
                command: "/usr/bin/security",
                arguments: ["find-identity", "-v", "-p", "codesigning"],
                onOutputLine: nil
            )

            guard result.isSuccess else {
                onOutputLine?("[Signing] No valid identity found via security tool. Falling back to ad-hoc ('-').")
                return "-"
            }

            let lines = result.standardOutput.components(separatedBy: .newlines)
            for line in lines {
                let range = NSRange(location: 0, length: line.utf16.count)
                if let match = Self.identityRegex?.firstMatch(in: line, options: [], range: range) {
                    if let certRange = Range(match.range(at: 2), in: line) {
                        let certName = String(line[certRange])
                        if certName.contains("Apple Development") || certName.contains("Developer ID Application") {
                            onOutputLine?("[Signing] Detected signing identity: \(certName)")
                            return certName
                        }
                    }
                }
            }

            onOutputLine?("[Signing] No Apple Development identity discovered. Falling back to ad-hoc ('-').")
            return "-"
        } catch {
            onOutputLine?("[Signing] Security command execution failed: \(error.localizedDescription). Falling back to ad-hoc ('-').")
            return "-"
        }
    }

    /// Verifies the code signature integrity of an installed container app or appex bundle.
    /// Returns detailed verification status including ad-hoc identification and certificate authority.
    public func verifySignature(for targetURL: URL) async -> SignatureVerificationResult {
        guard FileManager.default.fileExists(atPath: targetURL.path) else {
            return SignatureVerificationResult(
                isValidOnDisk: false,
                isAdHoc: false,
                authority: nil,
                statusMessage: "Container app not found at path"
            )
        }

        do {
            let result = try await processRunner.run(
                command: "/usr/bin/codesign",
                arguments: ["--verify", "--verbose=4", targetURL.path],
                onOutputLine: nil
            )

            let combinedOutput = result.standardOutput + "\n" + result.standardError

            if result.isSuccess {
                // Now inspect signature details
                let detailResult = try await processRunner.run(
                    command: "/usr/bin/codesign",
                    arguments: ["-dvvv", targetURL.path],
                    onOutputLine: nil
                )
                let detailOutput = detailResult.standardOutput + "\n" + detailResult.standardError

                var authority: String?
                var isAdHoc = false

                if detailOutput.contains("Signature=adhoc") {
                    isAdHoc = true
                }

                // Parse Authority
                for line in detailOutput.components(separatedBy: .newlines) {
                    if line.hasPrefix("Authority=") {
                        let auth = line.replacingOccurrences(of: "Authority=", with: "").trimmingCharacters(in: .whitespaces)
                        if authority == nil {
                            authority = auth
                        }
                    }
                }

                return SignatureVerificationResult(
                    isValidOnDisk: true,
                    isAdHoc: isAdHoc,
                    authority: authority,
                    statusMessage: isAdHoc ? "Signed (Ad-hoc)" : "Signed (\(authority ?? "Verified"))"
                )
            } else {
                let errorMsg = combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                return SignatureVerificationResult(
                    isValidOnDisk: false,
                    isAdHoc: false,
                    authority: nil,
                    statusMessage: errorMsg.isEmpty ? "Invalid or expired signature" : errorMsg
                )
            }
        } catch {
            return SignatureVerificationResult(
                isValidOnDisk: false,
                isAdHoc: false,
                authority: nil,
                statusMessage: "Codesign inspection error: \(error.localizedDescription)"
            )
        }
    }

    /// Creates a temporary entitlements file with the App Sandbox entitlement plus the two the Xcode template adds.
    /// PlugInKit rejects all plug-ins without this entitlement ("plug-ins must be sandboxed").
    private func createSandboxEntitlementsFile() throws -> URL {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("waystation-sandbox-\(UUID().uuidString).entitlements")
        let content = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>com.apple.security.app-sandbox</key>
            <true/>
            <!-- Same as Xcode's Safari extension template. Without network.client a sandboxed WKWebView
                 stays blank, so the container app's "turn on the extension" page never shows. -->
            <key>com.apple.security.network.client</key>
            <true/>
            <key>com.apple.security.files.user-selected.read-only</key>
            <true/>
        </dict>
        </plist>
        """
        do {
            try content.write(to: tempURL, atomically: true, encoding: .utf8)
            return tempURL
        } catch {
            throw WaystationError.signingFailed(reason: "Could not create the sandbox entitlements file: \(error.localizedDescription)")
        }
    }

    /// Recursively signs an application bundle with the given identity and mandatory App Sandbox entitlement.
    /// Conforms to AD-6: signs embedded .appex bundles first, followed by the main container .app.
    public func sign(
        targetURL: URL,
        identity: String? = nil,
        onOutputLine: (@Sendable (String) -> Void)? = nil
    ) async throws {
        let resolvedIdentity = if let identity = identity {
            identity
        } else {
            await detectSigningIdentity(onOutputLine: onOutputLine)
        }

        onOutputLine?("[Signing] Signing '\(targetURL.lastPathComponent)' with identity '\(resolvedIdentity)'...")

        guard FileManager.default.fileExists(atPath: targetURL.path) else {
            throw WaystationError.signingFailed(reason: "The path does not exist on disk: \(targetURL.path)")
        }

        let entitlementsURL = try createSandboxEntitlementsFile()
        defer {
            try? FileManager.default.removeItem(at: entitlementsURL)
        }

        // 1. Sign any nested .appex extension plugin bundles inside Contents/PlugIns/ first
        let pluginsURL = targetURL.appendingPathComponent("Contents/PlugIns", isDirectory: true)
        if let contents = try? FileManager.default.contentsOfDirectory(at: pluginsURL, includingPropertiesForKeys: nil) {
            for item in contents where item.pathExtension == "appex" {
                let appexArgs = [
                    "--force",
                    "--sign", resolvedIdentity,
                    "--entitlements", entitlementsURL.path,
                    item.path
                ]

                let appexResult = try await processRunner.run(
                    command: "/usr/bin/codesign",
                    arguments: appexArgs,
                    onOutputLine: onOutputLine
                )
                if !appexResult.isSuccess {
                    let err = appexResult.standardError.isEmpty ? appexResult.standardOutput : appexResult.standardError
                    throw WaystationError.signingFailed(reason: "Could not sign nested plugin '\(item.lastPathComponent)': \(err.trimmingCharacters(in: .whitespacesAndNewlines))")
                }
            }
        }

        // 2. Sign the top-level container .app bundle
        let arguments = [
            "--force",
            "--sign", resolvedIdentity,
            "--entitlements", entitlementsURL.path,
            targetURL.path
        ]

        let result = try await processRunner.run(
            command: "/usr/bin/codesign",
            arguments: arguments,
            onOutputLine: onOutputLine
        )

        guard result.isSuccess else {
            let errorMsg = result.standardError.isEmpty ? result.standardOutput : result.standardError
            throw WaystationError.signingFailed(reason: errorMsg.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        onOutputLine?("[Signing] Successfully signed '\(targetURL.lastPathComponent)'.")
    }

    /// Outcome of one batch re-sign. `updated` holds every registry entry after the run;
    /// only entries in `succeeded` had their `lastSignedDate` moved.
    public struct ReSignReport: Sendable {
        public var updated: [InstalledExtension] = []
        public var succeeded: [String] = []
        public var failed: [(name: String, reason: String)] = []
    }

    /// The single re-sign path used by the Library button, the ⌘R menu command and the launchd agent.
    /// An extension counts as re-signed only if `codesign` succeeds and the result verifies on disk;
    /// anything else is reported as a failure and keeps its previous `lastSignedDate`.
    public func reSignAll(
        onProgress: (@Sendable (Int, Int, String) -> Void)? = nil,
        onOutputLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> ReSignReport {
        let lock = try await ExtensionLock.acquire(in: registry.appSupportDirectory, onOutputLine: onOutputLine)
        defer { lock.release() }
        var report = ReSignReport()
        let extensions = try await registry.loadAll()
        report.updated = extensions
        guard !extensions.isEmpty else {
            onOutputLine?("[Signing] No installed extensions to re-sign.")
            return report
        }

        onOutputLine?("[Signing] Resolving code signing identity for \(extensions.count) extension(s)...")
        let identity = await detectSigningIdentity(onOutputLine: onOutputLine)

        for (index, ext) in extensions.enumerated() {
            onProgress?(index + 1, extensions.count, ext.name)

            guard let appURL = resolveAppBundle(for: ext) else {
                let reason = ext.containerAppURL.pathExtension == "xcodeproj"
                    ? "No built .app found. Build the project in Xcode first."
                    : "Container app not found at \(ext.containerAppPath)."
                onOutputLine?("[Signing] Skipped '\(ext.name)': \(reason)")
                report.failed.append((ext.name, reason))
                continue
            }

            do {
                try await sign(targetURL: appURL, identity: identity, onOutputLine: onOutputLine)
                let check = await verifySignature(for: appURL)
                guard check.isValidOnDisk else {
                    throw WaystationError.signingFailed(reason: "Signature did not verify: \(check.statusMessage)")
                }

                report.updated[index] = try await registry.markSigned(id: ext.id, containerAppPath: appURL.path, at: Date())
                report.succeeded.append(ext.name)
            } catch {
                onOutputLine?("[Signing] Failed to re-sign '\(ext.name)': \(error.localizedDescription)")
                report.failed.append((ext.name, error.localizedDescription))
            }
        }

        onOutputLine?("[Signing] Re-sign finished: \(report.succeeded.count)/\(extensions.count) succeeded.")
        return report
    }

    /// Attempts to locate the compiled `.app` container within standard DerivedData or the project build directory.
    private func resolveAppBundle(for ext: InstalledExtension) -> URL? {
        let directURL = ext.containerAppURL
        if directURL.pathExtension == "app" && FileManager.default.fileExists(atPath: directURL.path) {
            return directURL
        }

        // If stored path is an .xcodeproj or directory, scan Products in DerivedData
        let appName = ext.name.replacingOccurrences(of: " ", with: "")
        let possibleAppNames = [
            appName + ".app",
            ext.name + ".app"
        ]

        let derivedData = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true)

        if let enumerator = FileManager.default.enumerator(
            at: derivedData,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                if possibleAppNames.contains(fileURL.lastPathComponent) {
                    return fileURL
                }
            }
        }

        return nil
    }
}
