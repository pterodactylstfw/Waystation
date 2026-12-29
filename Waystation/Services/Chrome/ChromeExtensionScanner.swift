import Foundation

/// An extension installed in Chrome or another Chromium browser on this Mac, identified by its store ID.
nonisolated public struct ChromeInstalledExtension: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let version: String
    /// Where it is installed: browser and profile folder, such as "Chrome (Default)" or "Arc (Profile 1)".
    public let profiles: [String]
    public let incompatibleAPIs: [String]
    /// Installed from Microsoft's own store, where IDs differ, so the Chrome Web Store has no download for it.
    public let isEdgeOnly: Bool
}

/// Lists extensions from the on-disk layout all Chromium browsers share: `<Browser>/<Profile>/Extensions/<id>/<version>_N/manifest.json`.
/// Only Web Store / external installs live there; unpacked developer extensions don't, and have no Store ID anyway.
nonisolated public enum ChromeExtensionScanner {
    /// Folders under ~/Library/Application Support that hold each browser's profiles.
    static let browsers = [
        (name: "Chrome", folder: "Google/Chrome"),
        (name: "Brave", folder: "BraveSoftware/Brave-Browser"),
        (name: "Edge", folder: "Microsoft Edge"),
        (name: "Arc", folder: "Arc/User Data"),
    ]

    /// Returns one entry per extension ID across all browsers and profiles, sorted by name.
    public static func scan(
        applicationSupport: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
    ) -> [ChromeInstalledExtension] {
        let fm = FileManager.default
        let isStoreID = { (s: String) in s.count == 32 && s.allSatisfy { $0 >= "a" && $0 <= "p" } }
        var byID: [String: ChromeInstalledExtension] = [:]

        let profiles = browsers.flatMap { browser in
            let root = applicationSupport.appendingPathComponent(browser.folder, isDirectory: true)
            return ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
                .map { (label: "\(browser.name) (\($0))", url: root.appendingPathComponent($0)) }
        }
        for profile in profiles {
            let extDir = profile.url.appendingPathComponent("Extensions")
            for id in (try? fm.contentsOfDirectory(atPath: extDir.path)) ?? [] where isStoreID(id) {
                if let existing = byID[id] {
                    byID[id] = ChromeInstalledExtension(id: id, name: existing.name, version: existing.version,
                                                        profiles: existing.profiles + [profile.label],
                                                        incompatibleAPIs: existing.incompatibleAPIs,
                                                        isEdgeOnly: existing.isEdgeOnly)
                    continue
                }
                // The browser keeps the old version folder until restart; the newest one wins.
                let idDir = extDir.appendingPathComponent(id)
                guard let newest = ((try? fm.contentsOfDirectory(atPath: idDir.path)) ?? [])
                        .max(by: { $0.compare($1, options: .numeric) == .orderedAscending }),
                      case let manifestURL = idDir.appendingPathComponent(newest).appendingPathComponent("manifest.json"),
                      let result = try? ManifestParser.shared.parseAndValidate(manifestURL: manifestURL)
                else { continue }
                byID[id] = ChromeInstalledExtension(id: id, name: result.metadata.name, version: result.metadata.version,
                                                    profiles: [profile.label], incompatibleAPIs: result.incompatibleAPIs,
                                                    isEdgeOnly: isFromEdgeStore(manifestURL))
            }
        }
        return byID.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Browsers write the store's update address into the manifest when they install an extension.
    private static func isFromEdgeStore(_ manifestURL: URL) -> Bool {
        guard let data = try? Data(contentsOf: manifestURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let updateURL = json["update_url"] as? String else { return false }
        return URL(string: updateURL)?.host == "edge.microsoft.com"
    }
}
