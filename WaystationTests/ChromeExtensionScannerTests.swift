import XCTest
@testable import Waystation

final class ChromeExtensionScannerTests: XCTestCase {
    func testScanMergesProfilesPicksNewestVersionAndResolvesLocaleName() throws {
        let root = try makeTempDir(self)
        let a = String(repeating: "a", count: 32)
        let b = String(repeating: "b", count: 32)
        try writeFiles([
            "Google/Chrome/Default/Extensions/\(a)/1.9.0_0/manifest.json": #"{"name":"Old","version":"1.9.0","manifest_version":3}"#,
            "Google/Chrome/Default/Extensions/\(a)/1.10.0_0/manifest.json": #"{"name":"__MSG_appName__","version":"1.10.0","manifest_version":3,"default_locale":"en"}"#,
            "Google/Chrome/Default/Extensions/\(a)/1.10.0_0/_locales/en/messages.json": #"{"appName":{"message":"Zeta Blocker"}}"#,
            "Google/Chrome/Profile 1/Extensions/\(a)/1.10.0_0/manifest.json": #"{"name":"Zeta Blocker","version":"1.10.0","manifest_version":3}"#,
            "Google/Chrome/Profile 1/Extensions/\(b)/2.0_0/manifest.json": #"{"name":"Alpha","version":"2.0","manifest_version":3,"permissions":["tts"]}"#,
            "Google/Chrome/Profile 1/Extensions/Temp/x/manifest.json": #"{"name":"Ignored","version":"1"}"#,
            "Google/Chrome/Profile 1/Extensions/\(String(repeating: "c", count: 32))/1.0_0/manifest.json": "not json",
        ], in: root)

        let found = ChromeExtensionScanner.scan(applicationSupport: root)

        XCTAssertEqual(found.map(\.id), [b, a]) // sorted by name: Alpha, Zeta Blocker
        XCTAssertEqual(found[1].name, "Zeta Blocker")
        XCTAssertEqual(found[1].version, "1.10.0")
        XCTAssertEqual(found[1].profiles, ["Chrome (Default)", "Chrome (Profile 1)"])
        XCTAssertEqual(found[0].incompatibleAPIs, ["tts"])
    }

    func testScanReturnsEmptyWhenNoBrowserIsInstalled() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertTrue(ChromeExtensionScanner.scan(applicationSupport: missing).isEmpty)
    }

    func testScanCoversAllBrowsersAndMarksEdgeStoreExtensions() throws {
        let root = try makeTempDir(self)
        let a = String(repeating: "a", count: 32), b = String(repeating: "b", count: 32), c = String(repeating: "c", count: 32)
        let manifest = { (name: String, store: String) in #"{"name":"\#(name)","version":"1","manifest_version":3,"update_url":"\#(store)"}"# }
        let google = "https://clients2.google.com/service/update2/crx"
        try writeFiles([
            "Google/Chrome/Default/Extensions/\(a)/1_0/manifest.json": manifest("A", google),
            "BraveSoftware/Brave-Browser/Default/Extensions/\(a)/1_0/manifest.json": manifest("A", google),
            "Arc/User Data/Profile 2/Extensions/\(b)/1_0/manifest.json": manifest("B", google),
            "Microsoft Edge/Default/Extensions/\(c)/1_0/manifest.json": manifest("C", "https://edge.microsoft.com/extensionwebstorebase/v1/crx"),
        ], in: root)

        let found = ChromeExtensionScanner.scan(applicationSupport: root)

        XCTAssertEqual(found.map(\.id), [a, b, c])
        XCTAssertEqual(found.map(\.profiles), [["Chrome (Default)", "Brave (Default)"], ["Arc (Profile 2)"], ["Edge (Default)"]])
        XCTAssertEqual(found.map(\.isEdgeOnly), [false, false, true])
    }
}
