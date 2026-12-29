import XCTest
@testable import Waystation

@MainActor
final class ExtensionRegistryTests: XCTestCase {
    private lazy var baseDir: URL = try! makeTempDir(self)
    // Never touch the real ~/Library/Application Support/Waystation.
    private lazy var registry = ExtensionRegistry(baseDirectory: baseDir)

    // Whole seconds: the registry stores ISO 8601 dates, which drop fractional seconds.
    private func ext(_ id: String, name: String = "Ext") -> InstalledExtension {
        InstalledExtension(
            id: id, name: name, version: "1.0", bundleIdentifier: "org.waystation.ext.\(id)",
            containerAppPath: "/tmp/\(id).app",
            installedDate: Date(timeIntervalSince1970: 1_700_000_000),
            lastSignedDate: Date(timeIntervalSince1970: 1_700_086_400))
    }

    func testEmptyRegistryLoadsNothing() async throws {
        let all = try await registry.loadAll()
        XCTAssertTrue(all.isEmpty)
    }

    func testRegisterPersistsToDiskAndRoundTrips() async throws {
        try await registry.register(ext("a"))
        let registryFile = baseDir.appendingPathComponent("registry.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: registryFile.path))

        let reloaded = try await ExtensionRegistry(baseDirectory: baseDir).loadAll()
        XCTAssertEqual(reloaded, [ext("a")])
    }

    func testRegisterSameIdReplaces() async throws {
        try await registry.register(ext("a", name: "Old"))
        try await registry.register(ext("a", name: "New"))
        let all = try await registry.loadAll()
        XCTAssertEqual(all.map(\.name), ["New"])
    }

    func testUpdateAndFind() async throws {
        try await registry.register(ext("a"))
        try await registry.update(ext("a", name: "Renamed"))
        let found = try await registry.find(id: "a")
        XCTAssertEqual(found?.name, "Renamed")
        let missing = try await registry.find(id: "zzz")
        XCTAssertNil(missing)
    }

    func testUpdateUnknownIdThrows() async throws {
        do {
            try await registry.update(ext("ghost"))
            XCTFail("expected registryError")
        } catch {}
    }

    func testRemove() async throws {
        try await registry.register(ext("a"))
        try await registry.register(ext("b"))
        try await registry.remove(id: "a")
        let all = try await registry.loadAll()
        XCTAssertEqual(all.map(\.id), ["b"])
    }

    func testLeavesNoTempFilesBehind() async throws {
        try await registry.register(ext("a"))
        try await registry.register(ext("b"))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: baseDir.path)
            .filter { $0.hasSuffix(".tmp") }
        XCTAssertEqual(leftovers, [])
    }

    func testConcurrentRegistersAreAllKept() async throws {
        let registry = registry
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<30 {
                let item = ext("e\(i)")
                group.addTask { try? await registry.register(item) }
            }
        }
        let all = try await registry.loadAll()
        XCTAssertEqual(all.count, 30)
    }

    func testMarkSignedKeepsOtherFields() async throws {
        try await registry.register(ext("a", name: "Updated Meanwhile"))
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        _ = try await registry.markSigned(id: "a", containerAppPath: "/tmp/new.app", at: date)
        let found = try await registry.find(id: "a")
        XCTAssertEqual(found?.name, "Updated Meanwhile")
        XCTAssertEqual(found?.containerAppPath, "/tmp/new.app")
        XCTAssertEqual(found?.lastSignedDate, date)
    }
}
