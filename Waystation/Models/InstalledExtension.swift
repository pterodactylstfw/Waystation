import Foundation

/// Persistent record of an installed Safari Web Extension container app.
/// Conforms to AD-5 and Story 3.1 acceptance criteria.
public struct InstalledExtension: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var version: String
    public var bundleIdentifier: String
    public var containerAppPath: String
    public var installedDate: Date
    public var lastSignedDate: Date
    public var iconData: Data?

    public init(
        id: String,
        name: String,
        version: String,
        bundleIdentifier: String,
        containerAppPath: String,
        installedDate: Date = Date(),
        lastSignedDate: Date = Date(),
        iconData: Data? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.bundleIdentifier = bundleIdentifier
        self.containerAppPath = containerAppPath
        self.installedDate = installedDate
        self.lastSignedDate = lastSignedDate
        self.iconData = iconData
    }

    /// URL to the container `.app` on disk.
    public nonisolated var containerAppURL: URL {
        URL(fileURLWithPath: containerAppPath)
    }

    /// Whether the `.app` bundle actually exists on disk.
    public nonisolated var existsOnDisk: Bool {
        FileManager.default.fileExists(atPath: containerAppPath)
    }
}
