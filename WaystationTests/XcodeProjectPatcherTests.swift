import XCTest
@testable import Waystation

@MainActor
final class XcodeProjectPatcherTests: XCTestCase {
    // Trimmed-down excerpt in the shape safari-web-extension-converter generates.
    // GUESS: real converter output may differ (e.g. a deployment target other than 10.14).
    private let pbxproj = """
    \t\tA1 /* Debug */ = {
    \t\t\tbuildSettings = {
    \t\t\t\tMACOSX_DEPLOYMENT_TARGET = 10.14;
    \t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "org.waystation.ext.Control-Panel-for-YouTube";
    \t\t\t};
    \t\t};
    \t\tA2 /* Debug */ = {
    \t\t\tbuildSettings = {
    \t\t\t\tMACOSX_DEPLOYMENT_TARGET = 10.14;
    \t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = org.waystation.ext.controlpanelforyoutube.Extension;
    \t\t\t};
    \t\t};
    """

    private let bundleID = "org.waystation.ext.controlpanelforyoutube"

    func testRaisesDeploymentTarget() {
        let out = ConverterService.patchedPBXProj(pbxproj, bundleID: bundleID)
        XCTAssertFalse(out.contains("10.14"))
        XCTAssertEqual(out.components(separatedBy: "MACOSX_DEPLOYMENT_TARGET = 14.0;").count - 1, 2)
    }

    func testAlignsAppAndExtensionBundleIDs() {
        let out = ConverterService.patchedPBXProj(pbxproj, bundleID: bundleID)
        XCTAssertTrue(out.contains("PRODUCT_BUNDLE_IDENTIFIER = \(bundleID);"))
        XCTAssertTrue(out.contains("PRODUCT_BUNDLE_IDENTIFIER = \(bundleID).Extension;"))
        XCTAssertFalse(out.contains("Control-Panel-for-YouTube"))
    }

    func testIsIdempotent() {
        let once = ConverterService.patchedPBXProj(pbxproj, bundleID: bundleID)
        XCTAssertEqual(ConverterService.patchedPBXProj(once, bundleID: bundleID), once)
    }

    func testLeavesOtherLinesAlone() {
        let input = "\t\t\t\tSWIFT_VERSION = 5.0;\n\t\t\t\tINFOPLIST_FILE = Info.plist;"
        XCTAssertEqual(ConverterService.patchedPBXProj(input, bundleID: bundleID), input)
    }

    func testPatchesNewXcprojFormat() {
        let xcproj = """
            "MACOSX_DEPLOYMENT_TARGET": "27.2",
            "PRODUCT_BUNDLE_IDENTIFIER": "org.waystation.ext.ControlPanelforYouTube",
            "PRODUCT_BUNDLE_IDENTIFIER": "org.waystation.ext.controlpanelforyoutube.Extension",
        """
        let out = ConverterService.patchedPBXProj(xcproj, bundleID: bundleID)
        XCTAssertTrue(out.contains("\"MACOSX_DEPLOYMENT_TARGET\": \"14.0\","))
        XCTAssertTrue(out.contains("\"PRODUCT_BUNDLE_IDENTIFIER\": \"\(bundleID)\","))
        XCTAssertTrue(out.contains("\"PRODUCT_BUNDLE_IDENTIFIER\": \"\(bundleID).Extension\","))
        XCTAssertFalse(out.contains("ControlPanelforYouTube\""))
    }

    func testAppNamedExtensionSomethingIsNotTakenForTheAppex() {
        let id = "org.waystation.ext.extensionmanager"
        let input = """
        PRODUCT_BUNDLE_IDENTIFIER = org.waystation.ext.ExtensionManager;
        PRODUCT_BUNDLE_IDENTIFIER = org.waystation.ext.extensionmanager.Extension;
        """
        XCTAssertEqual(ConverterService.patchedPBXProj(input, bundleID: id), """
        PRODUCT_BUNDLE_IDENTIFIER = \(id);
        PRODUCT_BUNDLE_IDENTIFIER = \(id).Extension;
        """)
    }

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
