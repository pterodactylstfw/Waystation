import XCTest
@testable import Waystation

final class ChromeExtensionScannerTests: XCTestCase {
    func testScanMergesProfilesPicksNewestVersionAndResolvesLocaleName() throws {
        let root = try makeTempDir(self)
        let a = String(repeating: "a", count: 32)
        let b = String(repeating: "b", count: 32)
        try writeFiles([
            "Default/Extensions/\(a)/1.9.0_0/manifest.json": #"{"name":"Old","version":"1.9.0","manifest_version":3}"#,
            "Default/Extensions/\(a)/1.10.0_0/manifest.json": #"{"name":"__MSG_appName__","version":"1.10.0","manifest_version":3,"default_locale":"en"}"#,
            "Default/Extensions/\(a)/1.10.0_0/_locales/en/messages.json": #"{"appName":{"message":"Zeta Blocker"}}"#,
            "Profile 1/Extensions/\(a)/1.10.0_0/manifest.json": #"{"name":"Zeta Blocker","version":"1.10.0","manifest_version":3}"#,
            "Profile 1/Extensions/\(b)/2.0_0/manifest.json": #"{"name":"Alpha","version":"2.0","manifest_version":3,"permissions":["tts"]}"#,
            "Profile 1/Extensions/Temp/x/manifest.json": #"{"name":"Ignored","version":"1"}"#,
            "Profile 1/Extensions/\(String(repeating: "c", count: 32))/1.0_0/manifest.json": "not json",
        ], in: root)

        let found = ChromeExtensionScanner.scan(chromeRoot: root)

        XCTAssertEqual(found.map(\.id), [b, a]) // sorted by name: Alpha, Zeta Blocker
        XCTAssertEqual(found[1].name, "Zeta Blocker")
        XCTAssertEqual(found[1].version, "1.10.0")
        XCTAssertEqual(found[1].profiles, ["Default", "Profile 1"])
        XCTAssertEqual(found[0].incompatibleAPIs, ["tts"])
    }

    func testScanReturnsEmptyWhenChromeIsMissing() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertTrue(ChromeExtensionScanner.scan(chromeRoot: missing).isEmpty)
    }
}
