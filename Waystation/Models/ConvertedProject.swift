import Foundation

/// An extension converted into a container app that Safari can load.
public struct ConvertedProject: Identifiable, Sendable, Equatable {
    public nonisolated let id: UUID
    public let appName: String
    public let bundleIdentifier: String
    public let containerAppURL: URL
    public let sourcePackage: IngestedPackage

    public nonisolated init(
        id: UUID = UUID(),
        appName: String,
        bundleIdentifier: String,
        containerAppURL: URL,
        sourcePackage: IngestedPackage
    ) {
        self.id = id
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.containerAppURL = containerAppURL
        self.sourcePackage = sourcePackage
    }
}
