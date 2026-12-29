import XCTest
@testable import Waystation

@MainActor
final class BackgroundUpdaterTests: XCTestCase {
    private lazy var dir: URL = try! makeTempDir(self)
    private lazy var registry = ExtensionRegistry(baseDirectory: dir)

    private func register(_ ids: String..., onDisk: Bool = true) async throws {
        for id in ids {
            let app = dir.appendingPathComponent("\(id).app")
            if onDisk { try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true) }
            try await registry.register(InstalledExtension(
                id: id, name: id, version: "1", bundleIdentifier: "org.waystation.ext.\(id)", containerAppPath: app.path))
        }
    }

    func testUpdatesOnlyNewerVersionsAndContinuesAfterAFailure() async throws {
        try await register("broken", "current", "old")
        var updated: [String] = []
        let ok = try await BackgroundUpdater.run(
            registry: registry, isAppOpen: { false },
            latestVersion: { $0.id == "current" ? nil : "2" },
            update: { ext, _ in
                if ext.id == "broken" { throw WaystationError.downloadFailed(reason: "test") }
                updated.append(ext.id)
                return true
            },
            log: { _ in })
        XCTAssertEqual(updated, ["old"])
        XCTAssertFalse(ok)
    }

    func testDoesNothingWhileTheAppIsOpen() async throws {
        try await register("old")
        let ok = try await BackgroundUpdater.run(
            registry: registry, isAppOpen: { true }, latestVersion: { _ in "2" },
            update: { _, _ in XCTFail("the open app does its own updates"); return true }, log: { _ in })
        XCTAssertTrue(ok)
    }

    func testDoesNotReinstallAnExtensionRemovedDuringTheCheck() async throws {
        try await register("gone")
        _ = try await BackgroundUpdater.run(
            registry: registry, isAppOpen: { false },
            latestVersion: { [registry] in try await registry.remove(id: $0.id); return "2" },
            update: { _, _ in XCTFail("it was uninstalled"); return true }, log: { _ in })
    }

    func testDoesNotReinstallAnAppMovedToTheTrash() async throws {
        try await register("trashed", onDisk: false)
        _ = try await BackgroundUpdater.run(
            registry: registry, isAppOpen: { false }, latestVersion: { _ in "2" },
            update: { _, _ in XCTFail("its app is gone"); return true }, log: { _ in })
    }

    func testLockMakesTheSecondHolderWait() async throws {
        let first = try await ExtensionLock.acquire(in: dir)
        var secondHasIt = false
        let second = Task {
            let lock = try await ExtensionLock.acquire(in: dir)
            secondHasIt = true
            lock.release()
        }
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(secondHasIt)
        first.release()
        try await second.value
        XCTAssertTrue(secondHasIt)
    }

    func testUpdateAgentPlistIsValid() throws {
        let xml = LaunchdManager.plist(
            label: LaunchdManager.updateAgentLabel, bundleID: "b", executablePath: "/App", argument: "--headless-update",
            schedule: LaunchdManager.updateSchedule, stdoutLog: "/o", stderrLog: "/e")
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil) as? [String: Any])
        XCTAssertEqual(plist["ProgramArguments"] as? [String], ["/App", "--headless-update"])
        XCTAssertEqual((plist["StartCalendarInterval"] as? [[String: Int]])?.compactMap { $0["Hour"] }, [3, 9, 15, 21])
    }
}
