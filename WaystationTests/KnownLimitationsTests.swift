import XCTest
@testable import Waystation

@MainActor
final class KnownLimitationsTests: XCTestCase {
    private let violentmonkey = "jinjaccalgkegednnccohejagnlnfdag"

    private func drop(_ permissions: String, id: String?, inLibrary: Bool = false) async throws -> DropZoneViewModel {
        let dir = try makeTempDir(self)
        try writeFiles(["ext/manifest.json": "{\"name\": \"A\", \"version\": \"1\", \"manifest_version\": 3, \"permissions\": [\(permissions)]}"], in: dir)
        let registry = ExtensionRegistry(baseDirectory: dir.appendingPathComponent("library"))
        if inLibrary, let id {
            try await registry.register(InstalledExtension(
                id: id, name: "A", version: "1", bundleIdentifier: "org.waystation.ext.a", containerAppPath: "/tmp/a.app",
                installedDate: Date(), lastSignedDate: Date(), iconData: nil))
        }
        let viewModel = DropZoneViewModel(registry: registry, logDrawerViewModel: LogDrawerViewModel())
        await viewModel.handleDroppedURLs([dir.appendingPathComponent("ext")], chromeExtensionID: id)
        if let staged = (viewModel.pendingIncompatiblePackage ?? viewModel.ingestedPackage)?.stagedDirectoryURL {
            addTeardownBlock { try? FileManager.default.removeItem(at: staged) }
        }
        return viewModel
    }

    func testKnownExtensionWarnsBeforeInstallAndKeepsItsID() async throws {
        let viewModel = try await drop(#""userScripts""#, id: violentmonkey)
        XCTAssertTrue(viewModel.showIncompatibilitySheet)
        XCTAssertNotNil(viewModel.pendingLimitation)
        XCTAssertNil(viewModel.ingestedPackage)
        viewModel.proceedWithIncompatible()
        XCTAssertNotNil(viewModel.ingestedPackage)
        XCTAssertEqual(viewModel.packageExtensionID, violentmonkey) // or the Library could not update it
    }

    func testUpdatingAnInstalledExtensionDoesNotWarnAgain() async throws {
        let viewModel = try await drop(#""userScripts""#, id: violentmonkey, inLibrary: true)
        XCTAssertFalse(viewModel.showIncompatibilitySheet)
        XCTAssertNotNil(viewModel.ingestedPackage)
    }

    func testOtherExtensionsAreUnaffected() async throws {
        let sameAPI = try await drop(#""userScripts""#, id: "ddkjiahejlhfcafbddmgiahcphecmpfh") // uBlock Origin Lite
        XCTAssertFalse(sameAPI.showIncompatibilitySheet)
        let badAPI = try await drop(#""tts""#, id: nil)
        XCTAssertTrue(badAPI.showIncompatibilitySheet)
        XCTAssertNil(badAPI.pendingLimitation)
    }
}
