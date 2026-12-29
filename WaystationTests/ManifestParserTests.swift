import XCTest
@testable import Waystation

@MainActor
final class ManifestParserTests: XCTestCase {
    private func parse(_ manifest: String, extra: [String: String] = [:]) throws -> ManifestValidationResult {
        let dir = try makeTempDir(self)
        try writeFiles(extra.merging(["manifest.json": manifest]) { $1 }, in: dir)
        return try ManifestParser().parseAndValidate(manifestURL: dir.appendingPathComponent("manifest.json"))
    }

    func testValidManifestV3() throws {
        let result = try parse("""
        {"name": "Dark Reader", "version": "4.9.1", "manifest_version": 3,
         "description": "Dark mode", "permissions": ["storage", "tabs"],
         "host_permissions": ["<all_urls>"], "icons": {"128": "icon.png"}}
        """)
        guard case .valid(let meta) = result else { return XCTFail("expected .valid, got \(result)") }
        XCTAssertEqual(meta.name, "Dark Reader")
        XCTAssertEqual(meta.version, "4.9.1")
        XCTAssertEqual(meta.manifestVersion, 3)
        XCTAssertEqual(meta.descriptionText, "Dark mode")
        XCTAssertEqual(meta.hostPermissions, ["<all_urls>"])
        XCTAssertEqual(meta.icons, ["128": "icon.png"])
    }

    func testMissingManifestVersionDefaultsTo2() throws {
        let result = try parse(#"{"name": "A", "version": "1"}"#)
        XCTAssertEqual(result.metadata.manifestVersion, 2)
        XCTAssertTrue(result.isFullyCompatible)
    }

    func testIncompatibleAPIsAreDetectedAndSorted() throws {
        let result = try parse("""
        {"name": "A", "version": "1", "permissions": ["tts", "storage"],
         "optional_permissions": ["chrome.debugger"]}
        """)
        XCTAssertEqual(result.incompatibleAPIs, ["chrome.debugger", "tts"])
    }

    func testUnusualManifestVersionIsAWarning() throws {
        let result = try parse(#"{"name": "A", "version": "1", "manifest_version": 1}"#)
        XCTAssertEqual(result.warnings.count, 1)
    }

    func testI18nNameUsesDefaultLocale() throws {
        let result = try parse(
            #"{"name": "__MSG_appName__", "description": "__MSG_desc__", "version": "1", "default_locale": "ro"}"#,
            extra: [
                "_locales/ro/messages.json": #"{"appName": {"message": "Nume"}, "desc": {"message": " Descriere "}}"#,
                "_locales/en/messages.json": #"{"appName": {"message": "Name"}}"#,
            ])
        XCTAssertEqual(result.metadata.name, "Nume")
        XCTAssertEqual(result.metadata.descriptionText, "Descriere")
    }

    func testI18nFallsBackToEnglishThenRawToken() throws {
        let result = try parse(
            #"{"name": "__MSG_appName__", "description": "__MSG_missing__", "version": "1", "default_locale": "ro"}"#,
            extra: ["_locales/en/messages.json": #"{"appName": {"message": "Name"}}"#])
        XCTAssertEqual(result.metadata.name, "Name")
        XCTAssertEqual(result.metadata.descriptionText, "__MSG_missing__")
    }

    func testRejectsBrokenManifests() throws {
        for bad in ["not json", #"{"version": "1"}"#, #"{"name": "  ", "version": "1"}"#, #"{"name": "A"}"#] {
            XCTAssertThrowsError(try parse(bad), "should reject: \(bad)")
        }
    }

    func testSafariKeyWarnings() throws {
        let result = try parse("""
        {"name": "A", "version": "1", "manifest_version": 3,
         "background": {"service_worker": "bg.js", "type": "module"},
         "content_scripts": [{"matches": ["<all_urls>"], "js": ["a.js"], "world": "MAIN"}]}
        """)
        XCTAssertTrue(result.isFullyCompatible) // Safari runs module workers and MAIN-world scripts
        XCTAssertEqual(try parse(#"{"name": "A", "version": "1", "manifest_version": 3, "oauth2": {}}"#).warnings.count, 1)
    }

    func testUpdateCheckParsing() {
        let ok = #"<gupdate><app appid="x" status="ok"><updatecheck codebase="https://x/y.crx" status="ok" version="2.1.0" prodversionmin="100"/></app></gupdate>"#
        XCTAssertEqual(CRXDownloader.parseUpdateCheck(ok, installedVersion: "2.0.0"), "2.1.0")
        XCTAssertNil(CRXDownloader.parseUpdateCheck(ok, installedVersion: "2.1.0"))
        XCTAssertNil(CRXDownloader.parseUpdateCheck(#"<app status="ok"><updatecheck status="noupdate"/></app>"#, installedVersion: "1"))
        XCTAssertNil(CRXDownloader.parseUpdateCheck("<html>error</html>", installedVersion: "1"))
    }

    func testExtensionsWithUpdatesKeepsOnlyUpdatable() {
        func ext(_ id: String) -> InstalledExtension {
            InstalledExtension(id: id, name: id, version: "1.0", bundleIdentifier: "org.waystation.ext.\(id)",
                               containerAppPath: "/tmp/\(id).app", installedDate: Date(), lastSignedDate: Date(), iconData: nil)
        }
        let picked = LibraryViewModel.extensionsWithUpdates([ext("a"), ext("b"), ext("c")], ["c": "2.0", "a": "1.1", "zzz": "9"])
        XCTAssertEqual(picked.map(\.id), ["a", "c"])
    }

    func testRejectsMissingFile() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID())/manifest.json")
        XCTAssertThrowsError(try ManifestParser().parseAndValidate(manifestURL: url))
    }

    func testObjectsInPermissionsDoNotHideTheOthers() throws {
        let result = try parse(#"{"name": "A", "version": "1", "permissions": ["proxy", {"fileSystem": ["write"]}]}"#)
        XCTAssertEqual(result.incompatibleAPIs, ["proxy"])
    }

    func testMessageNamesIgnoreCase() throws {
        let result = try parse(#"{"name": "__MSG_appName__", "version": "1", "default_locale": "en"}"#,
                               extra: ["_locales/en/messages.json": #"{"appname": {"message": "Real Name"}}"#])
        XCTAssertEqual(result.metadata.name, "Real Name")
    }
}
