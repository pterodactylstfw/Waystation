import XCTest
@testable import Waystation

/// End-to-end through `ArchiveExtractor.extract`, which shells out to /usr/bin/ditto (macOS only).
@MainActor
final class ArchiveExtractorTests: XCTestCase {
    private let manifest = #"{"name": "Test Ext", "version": "1.2.3", "manifest_version": 3}"#

    /// A folder named "ext" holding manifest.json and a script.
    private func makeExtensionFolder() throws -> URL {
        let dir = try makeTempDir(self).appendingPathComponent("ext", isDirectory: true)
        try writeFiles(["manifest.json": manifest, "js/background.js": "// bg"], in: dir)
        return dir
    }

    private func extract(_ url: URL) async throws -> IngestedPackage {
        let package = try await ArchiveExtractor().extract(sourceURL: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: package.stagedDirectoryURL) }
        return package
    }

    private func assertStaged(_ package: IngestedPackage, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(package.name, "Test Ext", file: file, line: line)
        XCTAssertEqual(package.version, "1.2.3", file: file, line: line)
        XCTAssertEqual(package.manifestURL.deletingLastPathComponent().standardizedFileURL,
                       package.stagedDirectoryURL.standardizedFileURL, file: file, line: line)
        let bg = package.stagedDirectoryURL.appendingPathComponent("js/background.js")
        XCTAssertTrue(FileManager.default.fileExists(atPath: bg.path), file: file, line: line)
    }

    func testUnpackedFolder() async throws {
        assertStaged(try await extract(try makeExtensionFolder()))
    }

    func testZipWithManifestAtRoot() async throws {
        let folder = try makeExtensionFolder()
        let zipURL = folder.deletingLastPathComponent().appendingPathComponent("ext.zip")
        try zip(folder, to: zipURL)
        assertStaged(try await extract(zipURL))
    }

    func testZipWithManifestInSubfolder() async throws {
        let folder = try makeExtensionFolder()
        let zipURL = folder.deletingLastPathComponent().appendingPathComponent("ext.zip")
        try zip(folder, to: zipURL, keepParent: true)
        let package = try await extract(zipURL)
        assertStaged(package)
        XCTAssertEqual(package.stagedDirectoryURL.lastPathComponent, "ext")
    }

    func testCRX3() async throws {
        let folder = try makeExtensionFolder()
        let zipURL = folder.deletingLastPathComponent().appendingPathComponent("ext.zip")
        try zip(folder, to: zipURL)
        let header = Data(repeating: 0xAB, count: 37) // protobuf header contents are skipped, not parsed
        let crx = crxMagic + le32(3) + le32(UInt32(header.count)) + header + (try Data(contentsOf: zipURL))
        let crxURL = folder.deletingLastPathComponent().appendingPathComponent("ext.crx")
        try crx.write(to: crxURL)
        assertStaged(try await extract(crxURL))
    }

    func testCRX2() async throws {
        let folder = try makeExtensionFolder()
        let zipURL = folder.deletingLastPathComponent().appendingPathComponent("ext.zip")
        try zip(folder, to: zipURL)
        let key = Data(repeating: 1, count: 20), sig = Data(repeating: 2, count: 11)
        let crx = crxMagic + le32(2) + le32(UInt32(key.count)) + le32(UInt32(sig.count)) + key + sig
            + (try Data(contentsOf: zipURL))
        let crxURL = folder.deletingLastPathComponent().appendingPathComponent("ext.crx")
        try crx.write(to: crxURL)
        assertStaged(try await extract(crxURL))
    }

    func testCRXWithUnsupportedVersionFails() async throws {
        let url = try makeTempDir(self).appendingPathComponent("bad.crx")
        try (crxMagic + le32(9) + Data(repeating: 0, count: 16)).write(to: url)
        await assertThrows(try await extract(url))
    }

    func testCRXWithoutZipPayloadFails() async throws {
        let url = try makeTempDir(self).appendingPathComponent("bad.crx")
        try (crxMagic + le32(3) + le32(4) + Data([0, 0, 0, 0]) + Data("not a zip".utf8)).write(to: url)
        await assertThrows(try await extract(url))
    }

    func testArchiveWithoutManifestFails() async throws {
        let dir = try makeTempDir(self).appendingPathComponent("empty", isDirectory: true)
        try writeFiles(["readme.txt": "hi"], in: dir)
        await assertThrows(try await extract(dir))
    }

    func testMissingSourceFails() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID()).zip")
        await assertThrows(try await extract(url))
    }

    private func assertThrows<T>(_ body: @autoclosure () async throws -> T,
                                 file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await body()
            XCTFail("expected an error", file: file, line: line)
        } catch {}
    }

    func testFailedDropForgetsThePreviousPackage() async throws {
        let model = DropZoneViewModel(extractor: ArchiveExtractor(), logDrawerViewModel: LogDrawerViewModel())
        await model.handleDroppedURLs([try makeExtensionFolder()])
        let staged = try XCTUnwrap(model.ingestedPackage).stagedDirectoryURL
        addTeardownBlock { try? FileManager.default.removeItem(at: staged) }
        XCTAssertTrue(model.isBusy)

        await model.handleDroppedURLs([FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID()).zip")])
        XCTAssertNil(model.ingestedPackage)
        XCTAssertNotNil(model.errorMessage)
    }
}
