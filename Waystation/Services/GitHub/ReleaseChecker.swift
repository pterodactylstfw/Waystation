import Foundation

/// Asks GitHub whether a newer Waystation release exists.
nonisolated public enum ReleaseChecker {
    public static let repositoryURL = URL(string: "https://github.com/pterodactylstfw/Waystation")!
    public static var downloadURL: URL { repositoryURL.appendingPathComponent("releases/latest") }
    public static var compatibilityURL: URL { repositoryURL.appendingPathComponent("blob/main/COMPATIBILITY.md") }

    private struct Release: Decodable { let tag_name: String }

    /// The latest published version (drafts and pre-releases excluded by GitHub), or nil when `current` is up to date.
    public static func newerVersion(than current: String) async throws -> String? {
        let url = URL(string: "https://api.github.com/repos/pterodactylstfw/Waystation/releases/latest")!
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw WaystationError.downloadFailed(reason: "GitHub returned HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0).")
        }
        return newerVersion(tag: try JSONDecoder().decode(Release.self, from: data).tag_name, than: current)
    }

    static func newerVersion(tag: String, than current: String) -> String? {
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard version.range(of: #"^\d+(\.\d+)*$"#, options: .regularExpression) != nil,
              current.compare(version, options: .numeric) == .orderedAscending else { return nil }
        return version
    }
}
