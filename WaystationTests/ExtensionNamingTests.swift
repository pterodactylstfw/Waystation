import XCTest
@testable import Waystation

final class ExtensionNamingTests: XCTestCase {
    func testBundleIDsAreASCIIAndDistinct() {
        XCTAssertEqual(ConverterService.defaultBundleID(forName: "Dark Reader"), "org.waystation.ext.darkreader")
        let a = ConverterService.defaultBundleID(forName: "Переводчик")
        let b = ConverterService.defaultBundleID(forName: "广告拦截")
        XCTAssertTrue((a + b).allSatisfy(\.isASCII))
        XCTAssertNotEqual(a, b)
    }

    func testSecondExtensionWithTheSameNameGetsASuffix() {
        let first = String(repeating: "a", count: 32), second = String(repeating: "b", count: 32)
        func installed(_ id: String, _ bundleID: String) -> InstalledExtension {
            InstalledExtension(id: id, name: "Dark Mode", version: "1", bundleIdentifier: bundleID, containerAppPath: "/tmp/x.app")
        }
        let plain = installed(first, "org.waystation.ext.darkmode")
        let suffixed = installed(second, "org.waystation.ext.darkmodebbbbbb")
        let suffix = { ConverterService.nameSuffix(for: $0, name: "Dark Mode", installed: $1) }
        XCTAssertEqual(suffix(first, []), "")
        XCTAssertEqual(suffix(second, [plain]), "bbbbbb")
        XCTAssertEqual(suffix(first, [plain, suffixed]), "", "updating the first one keeps its name")
        XCTAssertEqual(suffix(second, [suffixed]), "bbbbbb", "still suffixed after the first one is uninstalled")
        XCTAssertEqual(suffix(second, [installed("darkmode", "org.waystation.ext.darkmode")]), "", "old name-based entry is replaced")
    }
}
