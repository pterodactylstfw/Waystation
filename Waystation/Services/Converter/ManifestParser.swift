import Foundation

/// Decoupled pre-flight manifest parser and compatibility linter.
/// Conforms to AD-7 and Story 1.3 acceptance criteria.
public struct ManifestParser: Sendable {
    public nonisolated static let shared = ManifestParser()

    /// Known Chrome extension APIs that are not supported in Apple Safari Web Extensions.
    public nonisolated static let knownIncompatibleAPIs: Set<String> = [
        "debugger",
        "declarativeContent",
        "desktopCapture",
        "documentScan",
        "enterprise.deviceAttributes",
        "enterprise.hardwarePlatform",
        "enterprise.networkingAttributes",
        "enterprise.platformKeys",
        "fileBrowserHandler",
        "fileSystemProvider",
        "fontSettings",
        "gcm",
        "identity.email",
        "input",
        "loginState",
        "networking.config",
        "platformKeys",
        "processes",
        "proxy",
        "system.cpu",
        "system.display",
        "system.memory",
        "system.storage",
        "tabCapture",
        "tts",
        "ttsEngine",
        "vpnProvider",
        "wallpaper"
    ]

    public nonisolated init() {}

    /// Parses a manifest.json file from disk, resolves Chrome i18n message tokens, and evaluates Safari compatibility.
    public nonisolated func parseAndValidate(manifestURL: URL) throws -> ManifestValidationResult {
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw WaystationError.invalidManifest(reason: "manifest.json was not found at the given path.")
        }

        let data: Data
        do {
            data = try Data(contentsOf: manifestURL)
        } catch {
            throw WaystationError.invalidManifest(reason: "manifest.json could not be read: \(error.localizedDescription)")
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WaystationError.invalidManifest(reason: "manifest.json is not valid JSON.")
        }

        guard let rawName = json["name"] as? String, !rawName.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw WaystationError.invalidManifest(reason: "The required 'name' field is missing or empty.")
        }

        guard let version = json["version"] as? String, !version.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw WaystationError.invalidManifest(reason: "The required 'version' field is missing or empty.")
        }

        let defaultLocale = json["default_locale"] as? String
        let name = resolveI18nString(rawName, manifestURL: manifestURL, defaultLocale: defaultLocale)
        let manifestVersion = json["manifest_version"] as? Int ?? 2
        let rawDescription = json["description"] as? String
        let description = rawDescription.map { resolveI18nString($0, manifestURL: manifestURL, defaultLocale: defaultLocale) }
        let permissions = Self.strings(json["permissions"])
        let optionalPermissions = Self.strings(json["optional_permissions"])
        let hostPermissions = Self.strings(json["host_permissions"])
        let icons = json["icons"] as? [String: String] ?? [:]

        let metadata = ManifestMetadata(
            name: name,
            version: version,
            manifestVersion: manifestVersion,
            descriptionText: description,
            permissions: permissions,
            optionalPermissions: optionalPermissions,
            hostPermissions: hostPermissions,
            icons: icons
        )

        // Check for incompatible APIs
        var detectedIncompatible: [String] = []
        for perm in metadata.allPermissions {
            let cleanPerm = perm.replacingOccurrences(of: "chrome.", with: "")
            if Self.knownIncompatibleAPIs.contains(cleanPerm) {
                detectedIncompatible.append(perm)
            }
        }

        if !detectedIncompatible.isEmpty {
            return .incompatible(metadata: metadata, incompatibleAPIs: detectedIncompatible.sorted())
        }

        // Check non-fatal warnings
        var warnings: [String] = []
        if manifestVersion < 2 || manifestVersion > 3 {
            warnings.append("Manifest version (\(manifestVersion)) may need adjustments for Safari.")
        }
        warnings += Self.safariKeyWarnings(json)

        if !warnings.isEmpty {
            return .warning(metadata: metadata, warnings: warnings)
        }

        return .valid(metadata: metadata)
    }

    /// Chrome allows objects in permission lists (e.g. `{"fileSystem": ["write"]}`); keep the plain names around them.
    private nonisolated static func strings(_ value: Any?) -> [String] {
        (value as? [Any] ?? []).compactMap { $0 as? String }
    }

    /// Manifest keys Safari ignores or lacks. The extension still converts, but the named feature may not work.
    nonisolated static func safariKeyWarnings(_ json: [String: Any]) -> [String] {
        var warnings: [String] = []
        // "background.type": "module" and content_scripts "world": "MAIN" are not warned about: Safari runs both
        // (module workers since WebKit 247325; MAIN confirmed with Control Panel for YouTube), though the converter still warns.
        let permissions = strings(json["permissions"]) + strings(json["optional_permissions"])
        if json["side_panel"] != nil || permissions.contains("sidePanel") {
            warnings.append("Uses Chrome's side panel, which Safari does not have.")
        }
        if json["oauth2"] != nil {
            warnings.append("Uses Chrome account sign-in (\"oauth2\"), which Safari does not provide.")
        }
        return warnings
    }

    /// Resolves Chrome extension i18n message strings formatted as `__MSG_<message_name>__`.
    /// Reads from `_locales/<default_locale>/messages.json` or fallback locales if present.
    private nonisolated func resolveI18nString(_ raw: String, manifestURL: URL, defaultLocale: String?) -> String {
        guard raw.hasPrefix("__MSG_") && raw.hasSuffix("__") && raw.count > 8 else {
            return raw
        }

        let key = String(raw.dropFirst(6).dropLast(2))
        let extensionDir = manifestURL.deletingLastPathComponent()
        let localesDir = extensionDir.appendingPathComponent("_locales")

        guard FileManager.default.fileExists(atPath: localesDir.path) else {
            return raw
        }

        // Candidate locales: defaultLocale, "en", "en_US", "en_GB", or any locale directory
        var candidateLocales: [String] = []
        if let defaultLocale = defaultLocale, !defaultLocale.isEmpty {
            candidateLocales.append(defaultLocale)
        }
        candidateLocales.append(contentsOf: ["en", "en_US", "en_GB"])

        if let allDirs = try? FileManager.default.contentsOfDirectory(atPath: localesDir.path) {
            for dir in allDirs where !candidateLocales.contains(dir) {
                candidateLocales.append(dir)
            }
        }

        for locale in candidateLocales {
            let messagesURL = localesDir.appendingPathComponent(locale).appendingPathComponent("messages.json")
            guard FileManager.default.fileExists(atPath: messagesURL.path),
                  let data = try? Data(contentsOf: messagesURL),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  // Chrome matches message names without regard to case.
                  let entry = json.first(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame })?.value as? [String: Any],
                  let message = entry["message"] as? String,
                  !message.trimmingCharacters(in: .whitespaces).isEmpty else {
                continue
            }
            return message.trimmingCharacters(in: .whitespaces)
        }

        return raw
    }
}
