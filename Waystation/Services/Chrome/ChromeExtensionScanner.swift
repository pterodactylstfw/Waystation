import Foundation

/// An extension installed in a local Google Chrome profile, identified by its Web Store ID.
nonisolated public struct ChromeInstalledExtension: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let version: String
    /// Profile folder names ("Default", "Profile 1", ...) the extension is installed in.
    public let profiles: [String]
    public let incompatibleAPIs: [String]
}

/// Lists extensions from Chrome's on-disk layout: `<Chrome>/<Profile>/Extensions/<id>/<version>_N/manifest.json`.
/// Only Web Store / external installs live there; unpacked developer extensions don't, and have no Store ID anyway.
nonisolated public enum ChromeExtensionScanner {
    public static var defaultChromeRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Google/Chrome", isDirectory: true)
    }

    /// Returns one entry per extension ID across all profiles, sorted by name. Empty when Chrome isn't installed.
    public static func scan(chromeRoot: URL = defaultChromeRoot) -> [ChromeInstalledExtension] {
        let fm = FileManager.default
        let isStoreID = { (s: String) in s.count == 32 && s.allSatisfy { $0 >= "a" && $0 <= "p" } }
        var byID: [String: ChromeInstalledExtension] = [:]

        let profiles = ((try? fm.contentsOfDirectory(atPath: chromeRoot.path)) ?? []).sorted()
        for profile in profiles {
            let extDir = chromeRoot.appendingPathComponent(profile).appendingPathComponent("Extensions")
            for id in (try? fm.contentsOfDirectory(atPath: extDir.path)) ?? [] where isStoreID(id) {
                if let existing = byID[id] {
                    byID[id] = ChromeInstalledExtension(id: id, name: existing.name, version: existing.version,
                                                        profiles: existing.profiles + [profile],
                                                        incompatibleAPIs: existing.incompatibleAPIs)
                    continue
                }
                // Chrome keeps the old version folder until restart; the newest one wins.
                let idDir = extDir.appendingPathComponent(id)
                guard let newest = ((try? fm.contentsOfDirectory(atPath: idDir.path)) ?? [])
                        .max(by: { $0.compare($1, options: .numeric) == .orderedAscending }),
                      let result = try? ManifestParser.shared.parseAndValidate(
                        manifestURL: idDir.appendingPathComponent(newest).appendingPathComponent("manifest.json"))
                else { continue }
                byID[id] = ChromeInstalledExtension(id: id, name: result.metadata.name, version: result.metadata.version,
                                                    profiles: [profile], incompatibleAPIs: result.incompatibleAPIs)
            }
        }
        return byID.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
