import Foundation

public struct IngestedPackage: Sendable, Identifiable, Equatable {
    public nonisolated let id = UUID()
    public let name: String
    public let version: String
    public let stagedDirectoryURL: URL
    public let manifestURL: URL
    public let metadata: ManifestMetadata
    public let validationResult: ManifestValidationResult

    public nonisolated init(
        name: String,
        version: String,
        stagedDirectoryURL: URL,
        manifestURL: URL,
        metadata: ManifestMetadata,
        validationResult: ManifestValidationResult
    ) {
        self.name = name
        self.version = version
        self.stagedDirectoryURL = stagedDirectoryURL
        self.manifestURL = manifestURL
        self.metadata = metadata
        self.validationResult = validationResult
    }
}

public actor ArchiveExtractor {
    public static let shared = ArchiveExtractor()

    private let fileManager = FileManager.default
    private let processRunner: ProcessRunner
    private let manifestParser: ManifestParser

    public init(
        processRunner: ProcessRunner = .shared,
        manifestParser: ManifestParser = .shared
    ) {
        self.processRunner = processRunner
        self.manifestParser = manifestParser
    }

    /// Extrage sau copiază pachetul primit într-un folder de staging din Caches.
    /// Suportă foldere despachetate, arhive .zip și pachete .crx (CRX2/CRX3).
    public func extract(sourceURL: URL) async throws -> IngestedPackage {
        let cachesDir = fileManager.urls(
            for: .cachesDirectory,
            in: .userDomainMask
        ).first!

        let targetDir = cachesDir
            .appendingPathComponent("org.waystation.app")
            .appendingPathComponent("staged")
            .appendingPathComponent(UUID().uuidString)

        try fileManager.createDirectory(at: targetDir, withIntermediateDirectories: true)
        var succeeded = false
        defer { if !succeeded { try? fileManager.removeItem(at: targetDir) } }

        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
            throw WaystationError.unarchiveFailed(reason: "The source does not exist on disk.")
        }

        if isDir.boolValue {
            let items = try fileManager.contentsOfDirectory(
                at: sourceURL,
                includingPropertiesForKeys: nil
            )
            for item in items {
                let destURL = targetDir.appendingPathComponent(item.lastPathComponent)
                try fileManager.copyItem(at: item, to: destURL)
            }
        } else {
            let (archiveURL, isTemp) = try await prepareExtractionArchive(from: sourceURL)
            defer {
                if isTemp {
                    try? fileManager.removeItem(at: archiveURL)
                }
            }

            let result = try await processRunner.run(
                command: "/usr/bin/ditto",
                arguments: ["-x", "-k", archiveURL.path, targetDir.path]
            )
            guard result.isSuccess else {
                throw WaystationError.unarchiveFailed(reason: "Unarchiving failed: \(result.standardError)")
            }
        }

        // Verifică existența manifest.json și extrage metadata
        guard let manifestURL = locateManifest(in: targetDir) else {
            throw WaystationError.invalidManifest(reason: "No manifest.json was found.")
        }

        let validationResult = try manifestParser.parseAndValidate(manifestURL: manifestURL)
        let metadata = validationResult.metadata
        succeeded = true

        return IngestedPackage(
            name: metadata.name,
            version: metadata.version,
            stagedDirectoryURL: manifestURL.deletingLastPathComponent(),
            manifestURL: manifestURL,
            metadata: metadata,
            validationResult: validationResult
        )
    }

    /// Caută manifest.json în rădăcină, apoi într-un singur nivel de subfolder
    /// (arhivele create cu Finder > Compress împachetează totul într-un folder).
    private func locateManifest(in dir: URL) -> URL? {
        let rootManifest = dir.appendingPathComponent("manifest.json")
        if fileManager.fileExists(atPath: rootManifest.path) {
            return rootManifest
        }
        let subdirs = (try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return subdirs
            .filter { $0.lastPathComponent != "__MACOSX" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { $0.appendingPathComponent("manifest.json") }
            .first { fileManager.fileExists(atPath: $0.path) }
    }

    /// Verifică dacă fișierul este un pachet CRX2/CRX3. Dacă da, elimină antetul binar
    /// și creează un fișier temporar .zip ce poate fi extras curat cu ditto.
    /// Rulează I/O-ul într-un thread pool separat pentru a preveni thread starvation pe actor.
    private func prepareExtractionArchive(from fileURL: URL) async throws -> (archiveURL: URL, isTemporary: Bool) {
        let tempDir = fileManager.temporaryDirectory
        return try await Task.detached {
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }

            guard let magicData = try handle.read(upToCount: 4), magicData.count == 4 else {
                return (fileURL, false)
            }

            let magic = [UInt8](magicData)
            // "Cr24" = [0x43, 0x72, 0x32, 0x34]
            if magic == [0x43, 0x72, 0x32, 0x34] {
                guard let versionData = try handle.read(upToCount: 4), versionData.count == 4 else {
                    throw WaystationError.unarchiveFailed(reason: "Invalid CRX header (cannot read the version).")
                }
                let version = versionData.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }

                var zipOffset: UInt64 = 0
                if version == 2 {
                    guard let lengthsData = try handle.read(upToCount: 8), lengthsData.count == 8 else {
                        throw WaystationError.unarchiveFailed(reason: "Invalid CRX2 header.")
                    }
                    let pubKeyLen = lengthsData.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
                    let sigLen = lengthsData.suffix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
                    zipOffset = 16 + UInt64(pubKeyLen) + UInt64(sigLen)
                } else if version == 3 {
                    guard let headerLenData = try handle.read(upToCount: 4), headerLenData.count == 4 else {
                        throw WaystationError.unarchiveFailed(reason: "Invalid CRX3 header.")
                    }
                    let headerLen = headerLenData.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
                    zipOffset = 12 + UInt64(headerLen)
                } else {
                    throw WaystationError.unarchiveFailed(reason: "Unsupported CRX version: \(version).")
                }

                try handle.seek(toOffset: zipOffset)
                guard let remainingData = try handle.readToEnd(), !remainingData.isEmpty else {
                    throw WaystationError.unarchiveFailed(reason: "The CRX package does not contain a valid ZIP archive.")
                }

                // Verifică semnătura standard PK\x03\x04
                guard remainingData.count >= 4,
                      remainingData.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04]) else {
                    throw WaystationError.unarchiveFailed(reason: "The ZIP archive inside the CRX is invalid.")
                }

                let tempZipURL = tempDir.appendingPathComponent(UUID().uuidString + ".zip")
                try remainingData.write(to: tempZipURL)
                return (tempZipURL, true)
            }

            return (fileURL, false)
        }.value
    }
}
