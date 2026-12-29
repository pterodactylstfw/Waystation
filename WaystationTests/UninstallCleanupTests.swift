import XCTest
@testable import Waystation

final class UninstallCleanupTests: XCTestCase {
    func testPurgeRemovesOldLeftoversButKeepsReferencedAndFreshItems() throws {
        let root = try makeTempDir(self)
        try writeFiles([
            "staged/old/manifest.json": "{}",
            "converted/old/App.xcodeproj/project.pbxproj": "",
            "converted/kept/App.xcodeproj/project.pbxproj": "",
            "downloads/abc.crx": "",
            "staged/fresh/manifest.json": "{}",
        ], in: root)

        let past = Date().addingTimeInterval(-7200)
        for path in ["staged/old", "converted/old", "converted/kept", "downloads/abc.crx"] {
            try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: root.appendingPathComponent(path).path)
        }

        let keptProject = root.appendingPathComponent("converted/kept/App.xcodeproj").path
        LibraryViewModel.purgeStagingCaches(keeping: [keptProject], root: root, olderThan: Date().addingTimeInterval(-3600))

        let exists: (String) -> Bool = { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
        XCTAssertFalse(exists("staged/old"))
        XCTAssertFalse(exists("converted/old"))
        XCTAssertFalse(exists("downloads/abc.crx"))
        XCTAssertTrue(exists("converted/kept"), "still referenced by an installed extension")
        XCTAssertTrue(exists("staged/fresh"), "may belong to a conversion in progress")
    }

    func testDiskUsageCountsNestedFilesAndIgnoresMissingFolders() throws {
        let root = try makeTempDir(self)
        XCTAssertEqual(LibraryViewModel.diskUsage(of: LibraryViewModel.stagingFolders(in: root)), 0)

        try writeFiles(["staged/a/big.js": String(repeating: "x", count: 100_000), "other/big.js": "not counted"], in: root)
        let size = LibraryViewModel.diskUsage(of: LibraryViewModel.stagingFolders(in: root))
        XCTAssertGreaterThanOrEqual(size, 100_000)
        XCTAssertEqual(size, LibraryViewModel.diskUsage(of: [root.appendingPathComponent("staged")]))
    }
}
